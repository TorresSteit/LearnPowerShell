<#
.SYNOPSIS
    Что выполнялось в PowerShell: журнал Script Block Logging (4104) с подсветкой опасных приёмов
    (скачать-и-запустить, base64, обход защиты, Mimikatz) + история команд PSReadLine каждого пользователя.

.DESCRIPTION
    ПОЧЕМУ ЭТО ВАЖНО
      PowerShell — любимый инструмент атакующих: он есть везде, умеет скачивать и запускать код в памяти,
      не оставляя файлов. Единственный след — журналы.

    ИСТОЧНИКИ
      1. Microsoft-Windows-PowerShell/Operational, событие 4104 — ТЕКСТ выполненных блоков кода.
         Опасные блоки Windows логирует САМА (Warning), даже если Script Block Logging не включён.
         Полное логирование включает 17_eventlogs\07_Set-AuditPolicy.ps1 -Apply.
      2. Файл истории PSReadLine: %APPDATA%\Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt —
         всё, что пользователь печатал в консоли (стрелка вверх берёт отсюда).

.PARAMETER Days
    За сколько дней (по умолчанию 7).

.PARAMETER All
    Показать все блоки, а не только подозрительные.

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\04_Get-PowerShellActivity.ps1
        .\17_eventlogs\04_Get-PowerShellActivity.ps1 -Days 30 -All

    Права админа: желательно (историю других пользователей и журнал без них не видно).
    ⚠ В истории может оказаться пароль, если кто-то вводил его в команду открытым текстом — не пересылай вывод.
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   ОПАСНЫЕ ПРИЁМЫ (подсвечиваются красным):
#     IEX / Invoke-Expression + DownloadString / Invoke-WebRequest   — скачать код и выполнить в памяти
#     -EncodedCommand / -enc / FromBase64String                       — спрятать команду в base64
#     -WindowStyle Hidden / -w hidden, -NoProfile -NonInteractive     — запуск скрытно
#     Set-MpPreference -DisableRealtimeMonitoring, Add-MpPreference -ExclusionPath — отключение Defender
#     Invoke-Mimikatz, sekurlsa, lsass, comsvcs.dll MiniDump          — кража паролей из памяти
#     AmsiUtils, amsiInitFailed                                       — обход антивирусной проверки скриптов
#     New-Object Net.Sockets.TCPClient + StreamReader                 — обратная оболочка (reverse shell)
#   Если это делал ты (тестировал) — ок. Если нет — инцидент: отключи ПК от сети и разбирайся.
#   Обычные админские команды (Get-*, Set-Service, Restart-Computer) — норма.
# ═══════════════════════════════════════════════════════════════════════════════
param(
    [int]$Days = 7,
    [switch]$All
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'POWERSHELL ACTIVITY' "Что выполнялось за $Days дн."
Assert-Admin | Out-Null

$patterns = [ordered]@{
    'Скачать и выполнить'       = '(?i)(iex|invoke-expression).{0,80}(downloadstring|downloadfile|invoke-webrequest|iwr|net\.webclient|irm )|(downloadstring|net\.webclient).{0,80}(iex|invoke-expression)'
    'Base64 / скрытая команда'  = '(?i)frombase64string|-e(nc|ncodedcommand)?\s+[a-z0-9+/=]{40,}'
    'Скрытый запуск'            = '(?i)-w(indowstyle)?\s+hidden|-nop\b.*-w\b'
    'Отключение Defender'       = '(?i)set-mppreference.*-disable|add-mppreference.*-exclusion|disablerealtimemonitoring'
    'Кража паролей'             = '(?i)mimikatz|sekurlsa|lsass.*dump|comsvcs.*minidump|procdump.*lsass'
    'Обход AMSI'                = '(?i)amsiutils|amsiinitfailed|amsi\.dll'
    'Reverse shell'             = '(?i)net\.sockets\.tcpclient.*(getstream|streamreader)'
    'Очистка следов'            = '(?i)clear-eventlog|wevtutil\s+cl|remove-item.*consolehost_history'
}
function Get-Threat([string]$text) {
    foreach ($p in $patterns.GetEnumerator()) { if ($text -match $p.Value) { return $p.Key } }
    return $null
}

# ── 1. Журнал 4104 ──────────────────────────────────────────────────────────
Write-Section 'Журнал PowerShell (событие 4104)'
$events = @(Get-WinEventSafe -Filter @{ LogName = 'Microsoft-Windows-PowerShell/Operational'; Id = 4104; StartTime = (Get-Date).AddDays(-$Days) })
$shown = 0; $bad = 0
foreach ($e in ($events | Sort-Object TimeCreated)) {
    $d = Get-EventData $e
    $code = $d.ScriptBlockText
    if (-not $code) { continue }
    # Игнорируем собственные скрипты этого набора — иначе будет много шума
    if ($d.Path -like "*LearnPowerShell*") { continue }
    $threat = Get-Threat $code
    if (-not $All -and -not $threat -and $e.LevelDisplayName -notmatch 'Warn|Предупр') { continue }
    $shown++; if ($threat) { $bad++ }
    $first = (($code -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -First 3) -join ' ⏎ '
    if ($first.Length -gt 220) { $first = $first.Substring(0, 219) + '…' }
    $who = $e.UserId; try { $who = $e.UserId.Translate([Security.Principal.NTAccount]).Value } catch { }
    Write-Host ''
    Write-Host ('  {0:dd.MM.yyyy HH:mm}  ' -f $e.TimeCreated) -ForegroundColor DarkGray -NoNewline
    Write-Host "$who  " -ForegroundColor Cyan -NoNewline
    if ($threat) { Write-Host "⚠ $threat" -ForegroundColor Red } else { Write-Host $(if ($d.Path) { $d.Path } else { '(интерактивно)' }) -ForegroundColor DarkGray }
    Write-Host "      $first" -ForegroundColor $(if ($threat) { 'Red' } else { 'Gray' })
}
if (-not $events) { Write-Status INFO 'Журнал пуст. Включи полное логирование: .\17_eventlogs\07_Set-AuditPolicy.ps1 -Apply' }
elseif (-not $shown) { Write-Status OK "Блоков: $($events.Count), подозрительных нет (все — показать с -All)" }

# ── 2. История PSReadLine ───────────────────────────────────────────────────
Write-Section 'История консоли PSReadLine (по пользователям)'
foreach ($prof in (Get-ChildItem C:\Users -Directory -ErrorAction SilentlyContinue)) {
    $h = Join-Path $prof.FullName 'AppData\Roaming\Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt'
    if (-not (Test-Path $h)) { continue }
    $lines = @(Get-Content $h -ErrorAction SilentlyContinue)
    $hits = @($lines | Where-Object { Get-Threat $_ })
    $info = Get-Item $h
    Write-Host ('  {0,-20} {1,6} команд, последняя запись {2:dd.MM.yyyy HH:mm}' -f $prof.Name, $lines.Count, $info.LastWriteTime) -ForegroundColor $(if ($hits) { 'Red' } else { 'Gray' })
    foreach ($x in ($hits | Select-Object -Last 10)) {
        $t = if ($x.Length -gt 160) { $x.Substring(0, 159) + '…' } else { $x }
        Write-Host "      ⚠ [$(Get-Threat $x)] $t" -ForegroundColor Red
    }
}
Write-Host ''
if ($bad) { Write-Status WARN "Подозрительных блоков в журнале: $bad" }
Write-Host '  Посмотреть всю историю пользователя: notepad <путь к ConsoleHost_history.txt>' -ForegroundColor DarkGray
