<#
.SYNOPSIS
    Сертификаты в хранилищах Windows (компьютер + пользователь), которые скоро истекут или уже истекли.

.DESCRIPTION
    Полезно для RDP, VPN, Wi-Fi 802.1X/RADIUS, подписи кода, клиентских сертификатов.
    Корневые (Root/CA) не проверяются — их тысячи и они живут десятилетиями.

.EXAMPLE
    .\Get-ExpiringCertificates.ps1
.EXAMPLE
    .\Get-ExpiringCertificates.ps1 -Days 60 -IncludeExpired -ListPath ..\computers.txt

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\13_certificates\Get-ExpiringCertificates.ps1
        .\13_certificates\Get-ExpiringCertificates.ps1 -Days 60 -IncludeExpired

    Права админа: желательно (хранилище компьютера).
    Справка:  Get-Help .\13_certificates\Get-ExpiringCertificates.ps1 -Full
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName,
    [string]$ListPath,
    [pscredential]$Credential,
    [int]$Days = 30,
    [switch]$IncludeExpired,
    [switch]$Open,
    [switch]$NoReport,
    [switch]$Quiet,
    [switch]$PassThru
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
$targets = Get-TargetComputers -ComputerName $ComputerName -ListPath $ListPath
if (-not $Quiet) { Write-Banner 'CERTIFICATE STORE' "Сертификаты Windows, истекающие в ближайшие $Days дн." }

$collector = {
    param($Days, $IncludeExpired)
    $stores = 'Cert:\LocalMachine\My', 'Cert:\LocalMachine\WebHosting', 'Cert:\LocalMachine\Remote Desktop', 'Cert:\CurrentUser\My'
    foreach ($s in $stores) {
        if (-not (Test-Path $s)) { continue }
        Get-ChildItem $s -ErrorAction SilentlyContinue | Where-Object {
            $_.NotAfter -lt (Get-Date).AddDays($Days) -and ($IncludeExpired -or $_.NotAfter -gt (Get-Date).AddDays(-30))
        } | ForEach-Object {
            [pscustomobject]@{
                Store      = $s -replace '^Cert:\\', ''
                Subject    = $_.Subject
                Friendly   = $_.FriendlyName
                NotAfter   = $_.NotAfter
                Thumbprint = $_.Thumbprint
                Issuer     = ($_.Issuer -replace '^.*?CN=([^,]+).*$', '$1')
                HasKey     = $_.HasPrivateKey
                Purpose    = ($_.EnhancedKeyUsageList.FriendlyName -join ', ')
            }
        }
    }
}

$results = New-Object System.Collections.Generic.List[object]
$found = 0
foreach ($c in (Invoke-Remote -ScriptBlock $collector -ComputerName $targets -Credential $Credential -ArgumentList @($Days, [bool]$IncludeExpired))) {
    if ($c.PSObject.Properties['Status']) { $results.Add($c); continue }
    $found++
    $left = [int][Math]::Floor(([datetime]$c.NotAfter - (Get-Date)).TotalDays)
    $st = if ($left -lt 0) { 'FAIL' } elseif ($left -lt 7) { 'FAIL' } else { 'WARN' }
    $name = if ($c.Friendly) { $c.Friendly } else { $c.Subject -replace '^CN=([^,]+).*$', '$1' }
    $val = if ($left -lt 0) { 'истёк {0:dd.MM.yyyy}' -f [datetime]$c.NotAfter } else { '{0} дн. (до {1:dd.MM.yyyy})' -f $left, [datetime]$c.NotAfter }
    $results.Add((New-CheckResult -Computer $c.Computer -Category "Хранилище $($c.Store)" -Check $name -Status $st -Value $val `
        -Details "Выдал: $($c.Issuer) · $($c.Purpose) · $($c.Thumbprint)" -Fix 'Перевыпустить (certlm.msc → Все задачи → Запросить с тем же ключом) или удалить ненужный'))
}
foreach ($pc in $targets) {
    if (-not ($results | Where-Object { $_.Computer -eq $pc -or ($pc -in 'localhost', '.' -and $_.Computer -eq $env:COMPUTERNAME) })) {
        $results.Add((New-CheckResult -Computer $(if ($pc -in 'localhost', '.') { $env:COMPUTERNAME } else { $pc }) -Category 'Сертификаты' -Check "Истекающие в $Days дн." -Status OK -Value 'нет'))
    }
}

if (-not $Quiet) { $results | Write-CheckResult -GroupByComputer:(@($targets).Count -gt 1); Write-CheckSummary $results }
if (-not $NoReport) { Export-CheckReport -Results $results -Name 'certstore' -Title 'Сертификаты Windows' -Subtitle "Истекают в $Days дн." -Open:$Open | Out-Null }
if ($PassThru) { $results }
