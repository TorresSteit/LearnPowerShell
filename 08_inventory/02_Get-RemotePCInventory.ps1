<#
.SYNOPSIS
    Собирает характеристики удалённых ПК по сети (WinRM, при неудаче — DCOM/WMI). Только чтение.

.DESCRIPTION
    Нужны: права администратора на целевых ПК (доменная учётка админа или локальный админ через -Credential),
    включённый WinRM (Enable-PSRemoting на цели) ИЛИ открытый WMI/DCOM в брандмауэре.
    На целевых ПК ничего не устанавливается и не меняется.

    Результат в output\:
      remote_<дата>.csv          — строки инвентаря (ПК + мониторы) по всем ответившим ПК
      remote_details_<дата>.csv  — подробные карточки
      remote_errors_<дата>.csv   — к каким ПК не удалось подключиться и почему

.PARAMETER ComputerName
    Список имён/IP. Если не указан — берётся из computers.txt (по одному имени в строке, # — комментарий).
.PARAMETER ListPath
    Путь к списку ПК (по умолчанию .\computers.txt).
.PARAMETER Credential
    Учётка администратора. Пример: -Credential (Get-Credential)
.PARAMETER TestOnly
    Только проверить, к каким ПК есть доступ (WinRM/DCOM), без сбора.

.EXAMPLE
    .\02_Get-RemotePCInventory.ps1 -ComputerName PC-01,PC-02,192.168.1.25
.EXAMPLE
    .\02_Get-RemotePCInventory.ps1 -Credential (Get-Credential) -TestOnly
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName,
    [string]$ListPath = (Join-Path $PSScriptRoot 'computers.txt'),
    [pscredential]$Credential,
    [switch]$TestOnly
)

. "$PSScriptRoot\_Common.ps1"

if (-not $ComputerName) {
    if (-not (Test-Path $ListPath)) {
        Write-Warning "Не указан -ComputerName и нет файла $ListPath. Создайте его: по одному имени или IP в строке."
        return
    }
    $ComputerName = Get-Content $ListPath -Encoding UTF8 |
        ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ }
}

function New-InvCimSession {
    param([string]$Computer)
    $base = @{ ComputerName = $Computer; ErrorAction = 'Stop'; OperationTimeoutSec = 20 }
    if ($Credential) { $base.Credential = $Credential }
    try {
        $s = New-CimSession @base
        return @{ Session = $s; Protocol = 'WinRM' }
    } catch {
        $wsmanErr = $_.Exception.Message
        try {
            $s = New-CimSession @base -SessionOption (New-CimSessionOption -Protocol Dcom)
            return @{ Session = $s; Protocol = 'DCOM' }
        } catch {
            throw "WinRM: $wsmanErr | DCOM: $($_.Exception.Message)"
        }
    }
}

$rows = @(); $details = @(); $errors = @()
$i = 0
foreach ($c in $ComputerName) {
    $i++
    Write-Progress -Activity 'Опрос ПК' -Status $c -PercentComplete ($i / $ComputerName.Count * 100)

    $alive = Test-Connection -ComputerName $c -Count 1 -Quiet -ErrorAction SilentlyContinue
    try {
        $conn = New-InvCimSession -Computer $c
    } catch {
        $msg = $_.Exception.Message
        Write-Host ("[X] {0,-20} ping={1}  {2}" -f $c, $alive, $msg) -ForegroundColor Red
        $errors += [pscustomobject]@{ Computer = $c; Ping = $alive; Error = $msg }
        continue
    }

    if ($TestOnly) {
        Write-Host ("[OK] {0,-20} доступ по {1}" -f $c, $conn.Protocol) -ForegroundColor Green
        Remove-CimSession $conn.Session
        continue
    }

    try {
        $inv = Get-PCInventory -CimSession $conn.Session -Source "удалённо ($($conn.Protocol))"
        $rows += $inv.Rows
        $details += $inv.Details
        Write-Host ("[OK] {0,-20} {1}  {2}  S/N {3}" -f $c, $conn.Protocol, $inv.Details.'Производитель / модель', $inv.Details.'S/N') -ForegroundColor Green
    } catch {
        $errors += [pscustomobject]@{ Computer = $c; Ping = $alive; Error = $_.Exception.Message }
        Write-Host "[X] $c  $($_.Exception.Message)" -ForegroundColor Red
    } finally {
        Remove-CimSession $conn.Session -ErrorAction SilentlyContinue
    }
}
Write-Progress -Activity 'Опрос ПК' -Completed

$out = Get-InvOutputDir; $stamp = Get-InvStamp
if ($rows.Count)    { Export-InvCsv -Rows $rows    -Path (Join-Path $out "remote_$stamp.csv") }
if ($details.Count) { Export-InvCsv -Rows $details -Path (Join-Path $out "remote_details_$stamp.csv") }
if ($errors.Count)  {
    Export-InvCsv -Rows $errors -Path (Join-Path $out "remote_errors_$stamp.csv")
    Write-Host "`nНе удалось опросить: $($errors.Count). Подсказки:" -ForegroundColor Yellow
    Write-Host '  - ПК выключен или брандмауэр режет ping/WinRM/WMI'
    Write-Host '  - нет прав администратора на цели (используйте -Credential)'
    Write-Host '  - рабочая группа без домена: на ЭТОМ ПК нужен TrustedHosts (см. README)'
    Write-Host '  - такие ПК можно обойти вручную с флешкой: 01_Get-LocalPCInventory.ps1 -OutDir E:\audit'
}
Write-Host "`nГотово: ПК опрошено $($details.Count), ошибок $($errors.Count). Файлы в $out" -ForegroundColor Cyan
