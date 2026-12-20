<#
.SYNOPSIS
    Неудачные входы за 7 дней: сколько, кто и откуда.

.DESCRIPTION
    Важно: без прав админа журнал Security не читается — раньше это ошибочно показывалось как «0».

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\03_security\05_logins.ps1

    Права админа: НУЖНЫ (журнал Security).
    Справка:  Get-Help .\03_security\05_logins.ps1 -Full
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАК ПОНЯТЬ РЕЗУЛЬТАТ
#   0–10 неудачных входов за неделю — норма (люди ошибаются в пароле).
#   10–50 — проверь, кто: обычно старый сохранённый пароль (телефон, подключённый диск, задача).
#   50+ с одного IP или много разных имён (admin, administrator, test, user) — ПЕРЕБОР ПАРОЛЯ.
#      Особенно опасно, если RDP открыт в интернет. → закрыть 3389 на MikroTik, проверить .\07_logs\02_logins.ps1,
#      был ли после этого УСПЕШНЫЙ вход с того же IP.
#   Коды ошибки (Status в событии): 0xC000006A — неверный пароль, 0xC0000064 — нет такого пользователя,
#      0xC0000234 — учётка заблокирована, 0xC0000072 — учётка отключена.
# ═══════════════════════════════════════════════════════════════════════════
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Section 'Неудачные входы за 7 дней'

$week = (Get-Date).AddDays(-7)
try {
    $failed = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4625; StartTime = $week } -ErrorAction Stop)
} catch {
    if ($_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { $failed = @() }
    elseif ($_.Exception -is [UnauthorizedAccessException] -or $_.FullyQualifiedErrorId -match 'UnauthorizedAccess') {
        Write-Status SKIP 'Нет доступа к журналу Security — запусти PowerShell от администратора'; return
    } else { Write-Status FAIL $_.Exception.Message; return }
}

if (-not $failed.Count) { Write-Status OK 'Неудачных входов нет'; return }

$st = if ($failed.Count -gt 50) { 'FAIL' } elseif ($failed.Count -gt 10) { 'WARN' } else { 'INFO' }
Write-Status $st "Всего: $($failed.Count)"

$rows = foreach ($e in $failed) {
    $d = @{}; foreach ($n in ([xml]$e.ToXml()).Event.EventData.Data) { $d[$n.Name] = $n.'#text' }
    [pscustomobject]@{ User = $d.TargetUserName; From = $(if ($d.IpAddress -and $d.IpAddress -ne '-') { $d.IpAddress } else { $d.WorkstationName }) }
}
Write-Host ''
$rows | Group-Object User, From | Sort-Object Count -Descending | Select-Object -First 15 | ForEach-Object {
    Write-Host ('  {0,5}×  ' -f $_.Count) -ForegroundColor Yellow -NoNewline; Write-Host $_.Name
}
Write-Host "`n  Много попыток с одного IP = перебор пароля. Много с одного имени = старый сохранённый пароль." -ForegroundColor DarkGray
