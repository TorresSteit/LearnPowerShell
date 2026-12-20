<#
.SYNOPSIS
    Успешные входы за 7 дней: кто, как (локально/RDP/сеть) и откуда.

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\07_logs\02_logins.ps1

    Права админа: НУЖНЫ (журнал Security).
    Справка:  Get-Help .\07_logs\02_logins.ps1 -Full
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАК ПОНЯТЬ РЕЗУЛЬТАТ
#   Локально / Разблокировка — человек за клавиатурой. Норма.
#   Сеть (шара)              — кто-то открыл общую папку этого ПК. Норма для файловых ПК/сервера.
#   RDP                      — удалённый вход. Проверь, что это ты или известный человек!
#   Кэш (офлайн)             — ноутбук вне офиса вошёл без связи с доменом. Норма.
#   ТРЕВОЖНО
#     ✖ RDP-вход ночью / в выходные / с незнакомого IP
#     ✖ Вход учёткой уволенного сотрудника
#     ✖ Успешный вход сразу после серии неудачных (.\03_security\05_logins.ps1) — пароль подобрали
# ═══════════════════════════════════════════════════════════════════════════
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Section 'Входы за 7 дней'

$types = @{ '2' = 'Локально'; '3' = 'Сеть (шара)'; '4' = 'Пакетный'; '5' = 'Служба'; '7' = 'Разблокировка'; '10' = 'RDP'; '11' = 'Кэш (офлайн)' }
try {
    $ev = Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4624; StartTime = (Get-Date).AddDays(-7) } -MaxEvents 3000 -ErrorAction Stop
} catch {
    if ($_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { Write-Status OK 'Входов нет'; return }
    Write-Status SKIP 'Нет доступа к журналу Security — запусти от администратора'; return
}

$rows = foreach ($e in $ev) {
    $d = @{}; foreach ($n in ([xml]$e.ToXml()).Event.EventData.Data) { $d[$n.Name] = $n.'#text' }
    if ($d.TargetUserName -match '\$$|^(SYSTEM|LOCAL SERVICE|NETWORK SERVICE|DWM-\d+|UMFD-\d+|ANONYMOUS LOGON)$') { continue }
    if ($d.LogonType -notin '2', '3', '7', '10', '11') { continue }
    [pscustomobject]@{
        Time = $e.TimeCreated
        User = "$($d.TargetDomainName)\$($d.TargetUserName)"
        Type = $types[$d.LogonType]
        From = $(if ($d.IpAddress -and $d.IpAddress -notin '-', '127.0.0.1', '::1') { $d.IpAddress } else { 'этот ПК' })
    }
}

$rows | Select-Object -First 25 | ForEach-Object {
    $c = if ($_.Type -eq 'RDP') { 'Magenta' } elseif ($_.From -ne 'этот ПК') { 'Cyan' } else { 'Gray' }
    Write-Host ('  {0:dd.MM HH:mm}  ' -f $_.Time) -ForegroundColor DarkGray -NoNewline
    Write-Host $_.Type.PadRight(14) -ForegroundColor $c -NoNewline
    Write-Host $_.User.PadRight(30) -NoNewline
    Write-Host $_.From -ForegroundColor DarkGray
}
Write-Host "`n  Итого по пользователям:" -ForegroundColor White
$rows | Group-Object User | Sort-Object Count -Descending | ForEach-Object { Write-Host ('  {0,5}×  {1}' -f $_.Count, $_.Name) }
