<#
.SYNOPSIS
    Ошибки журнала Windows за последние N часов — сгруппированы (сколько раз, когда последний),
    критичные подсвечены, первая строка сообщения и ссылка-подсказка для поиска.

.DESCRIPTION
    Level: 1 = Critical, 2 = Error, 3 = Warning.
    Группировка по «источник + код события» превращает 200 строк в 10 понятных проблем.
    Id + ProviderName удобно гуглить: например «Event ID 7031 Service Control Manager».

.PARAMETER Hours
    За сколько часов смотреть (по умолчанию 24).

.PARAMETER Log
    Какой журнал: System (система, драйверы, службы) или Application (программы).

.PARAMETER IncludeWarnings
    Добавить предупреждения (Level 3).

.EXAMPLE
    .\07_logs\01_errors.ps1 -Hours 72 -Log Application

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\07_logs\01_errors.ps1
        .\07_logs\01_errors.ps1 -Hours 168                      # за неделю
        .\07_logs\01_errors.ps1 -Log Application -IncludeWarnings

    Права админа: не нужны для System и Application.
    Графический просмотр:  eventvwr.msc
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# СКОЛЬКО ОШИБОК — НОРМА
#   0–10 ошибок в сутки в журнале System — норма для любого Windows.
#   Сотни одинаковых — что-то сломано (служба падает в цикле, диск, драйвер).
#
# ЧАСТЫЕ СОБЫТИЯ: ОПАСНО ИЛИ НЕТ
#   10016 DistributedCOM         — ИГНОРИРОВАТЬ, ошибка самой Windows, Microsoft так и пишет
#   7031 / 7034 Service Control  — служба аварийно завершилась. Если повторяется — разбираться
#   7000 / 7009                  — служба не запустилась / таймаут. Часто при загрузке — терпимо
#   41 Kernel-Power              — ПК выключился без завершения работы (свет, кнопка, зависание) → UPS!
#   6008 EventLog                — предыдущее выключение было неожиданным (пара к 41)
#   1001 BugCheck                — синий экран
#   153 / 129 disk / storahci    — диск или контроллер не отвечает вовремя → проверить диск (12_hardware)
#   7 / 11 / 51 Disk             — ПЛОХИЕ СЕКТОРА / ошибки диска → бэкап и замена!
#   55 Ntfs                      — повреждение файловой системы → chkdsk C: /scan
#   10 / 36887 Schannel          — ошибки TLS, обычно безвредно
#   1014 DNS Client              — не разрешилось имя, разово — нормально
#   5719 NETLOGON                — нет связи с контроллером домена (сеть/VPN)
# ═══════════════════════════════════════════════════════════════════════════
param(
    [int]$Hours = 24,
    [ValidateSet('System', 'Application')][string]$Log = 'System',
    [switch]$IncludeWarnings
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'EVENT LOG ERRORS' "Журнал $Log · последние $Hours ч"

$levels = @(1, 2); if ($IncludeWarnings) { $levels += 3 }
try {
    # FilterHashtable фильтрует прямо в журнале — гораздо быстрее, чем Where-Object после
    $events = @(Get-WinEvent -FilterHashtable @{ LogName = $Log; Level = $levels; StartTime = (Get-Date).AddHours(-$Hours) } -ErrorAction Stop)
} catch {
    if ($_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { Write-Status OK "За $Hours ч ошибок нет"; return }
    throw
}

$groups = $events | Group-Object ProviderName, Id | Sort-Object Count -Descending
Write-Host ''
foreach ($g in $groups) {
    $e = $g.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1    # самое свежее событие группы
    $color, $tag = switch ($e.Level) { 1 { 'Red', 'CRIT' } 2 { 'Red', 'ERR ' } default { 'Yellow', 'WARN' } }
    $msg = if ($e.Message) { ($e.Message -split "`r?`n")[0] } else { '(без текста)' }
    if ($msg.Length -gt 110) { $msg = $msg.Substring(0, 109) + '…' }

    Write-Host "  [$tag] " -ForegroundColor $color -NoNewline
    Write-Host ('{0,4}×  ' -f $g.Count) -ForegroundColor White -NoNewline
    Write-Host ('{0} · ID {1}' -f $e.ProviderName, $e.Id) -ForegroundColor Cyan -NoNewline
    Write-Host ('   последнее {0:dd.MM HH:mm}' -f $e.TimeCreated) -ForegroundColor DarkGray
    Write-Host "          $msg" -ForegroundColor Gray
}

Write-Host ''
Write-Status INFO ("Событий: {0}, уникальных проблем: {1}" -f $events.Count, @($groups).Count)
Write-Host '  Совет: гугли «Event ID <код> <источник>». Частые: 7031/7034 — упала служба, 41 — пропало питание,' -ForegroundColor DarkGray
Write-Host '         153/129 — проблемы диска/контроллера, 10016 — DCOM (почти всегда можно игнорировать).' -ForegroundColor DarkGray
