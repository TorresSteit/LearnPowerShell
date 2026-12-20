<#
.SYNOPSIS
    «Кто блокирует учётку?» — ищет события блокировки (4740) и неверных паролей (4771/4625)
    на PDC-эмуляторе и показывает, С КАКОГО ПК идут попытки.

.DESCRIPTION
    Типичная причина: старый пароль сохранён на телефоне (почта/Wi-Fi), в подключённом диске,
    в задаче планировщика или в RDP-сессии на другом ПК.
    Чтение журнала Security на DC требует прав (Domain Admins или Event Log Readers на DC).

.EXAMPLE
    .\Get-LockoutSource.ps1                       # все блокировки за 24 ч
.EXAMPLE
    .\Get-LockoutSource.ps1 -UserName ivanov -Hours 72 -IncludeBadPassword
.EXAMPLE
    .\Get-LockoutSource.ps1 -UserName ivanov -Unlock   # найти и разблокировать (спросит подтверждение)

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\11_ad\Get-LockoutSource.ps1
        .\11_ad\Get-LockoutSource.ps1 -UserName ivanov -Hours 72 -IncludeBadPassword
        .\11_ad\Get-LockoutSource.ps1 -UserName ivanov -Unlock

    Права админа: нужен доступ к журналу Security на DC (Domain Admins).
    Справка:  Get-Help .\11_ad\Get-LockoutSource.ps1 -Full
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [string]$UserName,
    [int]$Hours = 24,
    [switch]$IncludeBadPassword,
    [switch]$Unlock,
    [string]$Server
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'LOCKOUT SOURCE' "Блокировки учёток за $Hours ч$(if ($UserName) { " · $UserName" })"

if (-not (Get-Module -ListAvailable ActiveDirectory)) {
    Write-Status FAIL 'Нет модуля ActiveDirectory (RSAT): Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0'
    return
}
Import-Module ActiveDirectory
$ad = @{}; if ($Server) { $ad.Server = $Server }
$pdc = (Get-ADDomain @ad).PDCEmulator
Write-Status INFO "PDC-эмулятор: $pdc"

if ($UserName) {
    $u = Get-ADUser @ad -Identity $UserName -Properties LockedOut, BadLogonCount, LastBadPasswordAttempt, AccountLockoutTime, PasswordLastSet
    Write-Section 'Состояние учётки'
    Write-Status $(if ($u.LockedOut) { 'FAIL' } else { 'OK' }) ("{0}: {1}" -f $u.SamAccountName, $(if ($u.LockedOut) { "ЗАБЛОКИРОВАНА с $($u.AccountLockoutTime)" } else { 'не заблокирована' }))
    Write-Status INFO "Последний неверный пароль: $($u.LastBadPasswordAttempt)  ·  Пароль сменён: $($u.PasswordLastSet)"
}

$ids = @(4740)
if ($IncludeBadPassword) { $ids += 4771, 4625 }
$filter = @{ LogName = 'Security'; Id = $ids; StartTime = (Get-Date).AddHours(-$Hours) }

Write-Section 'События на DC'
try {
    $events = @(Get-WinEvent -ComputerName $pdc -FilterHashtable $filter -ErrorAction Stop)
} catch {
    if ($_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { Write-Status OK 'Событий не найдено.'; $events = @() }
    else { Write-Status FAIL "Не удалось прочитать журнал на $pdc : $($_.Exception.Message)"; Write-Host '  Нужны права Domain Admins или группа Event Log Readers на DC.' -ForegroundColor DarkGray; return }
}

$rows = foreach ($e in $events) {
    $x = [xml]$e.ToXml()
    $data = @{}; foreach ($n in $x.Event.EventData.Data) { $data[$n.Name] = $n.'#text' }
    $row = switch ($e.Id) {
        4740 { [pscustomobject]@{ Time = $e.TimeCreated; Event = 'БЛОКИРОВКА'; User = $data.TargetUserName; Source = $data.TargetDomainName } }
        4771 { [pscustomobject]@{ Time = $e.TimeCreated; Event = 'Неверный пароль (Kerberos)'; User = $data.TargetUserName; Source = ($data.IpAddress -replace '^::ffff:', '') } }
        4625 { [pscustomobject]@{ Time = $e.TimeCreated; Event = 'Неудачный вход'; User = $data.TargetUserName; Source = $(if ($data.WorkstationName -and $data.WorkstationName -ne '-') { $data.WorkstationName } else { $data.IpAddress }) } }
    }
    if (-not $UserName -or $row.User -eq $UserName) { $row }
}
$rows = @($rows | Sort-Object Time -Descending)

if ($rows.Count) {
    foreach ($r in $rows | Select-Object -First 40) {
        $color = if ($r.Event -eq 'БЛОКИРОВКА') { 'Red' } else { 'Yellow' }
        Write-Host ('  {0:dd.MM HH:mm:ss}  ' -f $r.Time) -ForegroundColor DarkGray -NoNewline
        Write-Host $r.Event.PadRight(28) -ForegroundColor $color -NoNewline
        Write-Host "$($r.User)".PadRight(20) -ForegroundColor White -NoNewline
        Write-Host "← $($r.Source)" -ForegroundColor Cyan
    }
    Write-Section 'Источники (с каких ПК/IP)'
    $rows | Group-Object User, Source | Sort-Object Count -Descending | ForEach-Object {
        Write-Host ('  {0,4}×  ' -f $_.Count) -ForegroundColor Yellow -NoNewline
        Write-Host $_.Name
    }
    Write-Host ''
    Write-Host '  ➜ Зайди на ПК-источник: сохранённые пароли (Диспетчер учётных данных), подключённые диски,' -ForegroundColor DarkYellow
    Write-Host '    задачи планировщика, службы под этой учёткой, телефон с корпоративной почтой/Wi-Fi.' -ForegroundColor DarkYellow
} elseif ($events.Count) {
    Write-Status OK 'Событий по этому пользователю нет.'
}

if ($Unlock -and $UserName) {
    if ($PSCmdlet.ShouldProcess($UserName, 'Разблокировать учётную запись')) {
        Unlock-ADAccount @ad -Identity $UserName
        Write-Status OK "$UserName разблокирован."
    }
}
