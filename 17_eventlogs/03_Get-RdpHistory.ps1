<#
.SYNOPSIS
    История удалённого рабочего стола (RDP): кто подключался К этому ПК, откуда (IP), когда вошёл/вышел,
    и куда подключались С этого ПК.

.DESCRIPTION
    ОТКУДА ДАННЫЕ (работают даже без включения аудита)
      Входящие:
        TerminalServices-RemoteConnectionManager/Operational  1149 — успешная проверка логина/пароля + IP
        TerminalServices-LocalSessionManager/Operational      21 вход · 23 выход · 24 отключение · 25 переподключение
      Исходящие (куда ТЫ подключался с этого ПК):
        TerminalServices-RDPClient/Operational                1024 — подключение к серверу
      Плюс список сохранённых RDP-подключений из реестра (HKCU\…\Terminal Server Client\Servers).

.PARAMETER Days
    За сколько дней (по умолчанию 30).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\03_Get-RdpHistory.ps1
        .\17_eventlogs\03_Get-RdpHistory.ps1 -Days 90

    Права админа: желательно.
    Кто сейчас подключён:   quser       Выкинуть сеанс:  logoff <ID>
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   НОРМАЛЬНО: подключения с IP вашей сети (10.10.10.x / VPN-подсети) от известных людей в рабочее время.
#   ПОДОЗРИТЕЛЬНО:
#     ✖ IP НЕ из вашей сети (внешний) — значит RDP открыт в интернет! Срочно закрыть порт 3389 на MikroTik,
#       пользоваться только через VPN.
#     ✖ Вход ночью / в выходные
#     ✖ Учётка, которой не положено RDP (бухгалтер на сервер)
#     ✖ Много подключений подряд с разных IP — перебор
#   Если RDP на этом ПК вообще не используется — его лучше выключить (10_security\Invoke-SecurityBaseline.ps1 покажет).
# ═══════════════════════════════════════════════════════════════════════════════
param([int]$Days = 30)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'RDP HISTORY' "Удалённый рабочий стол · $Days дн."
Assert-Admin | Out-Null
$start = (Get-Date).AddDays(-$Days)

function Test-PrivateIp([string]$ip) { $ip -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|127\.|::1|fe80|LOCAL|$)' }

# ── Входящие ────────────────────────────────────────────────────────────────
Write-Section 'Входящие подключения К этому ПК'
$auth = @(Get-WinEventSafe -Filter @{ LogName = 'Microsoft-Windows-TerminalServices-RemoteConnectionManager/Operational'; Id = 1149; StartTime = $start })
$sess = @(Get-WinEventSafe -Filter @{ LogName = 'Microsoft-Windows-TerminalServices-LocalSessionManager/Operational'; Id = 21, 23, 24, 25; StartTime = $start })

$rows = @()
foreach ($e in $auth) {
    $d = Get-EventData $e                                   # Param1 = пользователь, Param2 = домен, Param3 = IP
    $rows += [pscustomobject]@{ Time = $e.TimeCreated; What = 'аутентификация'; User = "$($d.Param2)\$($d.Param1)"; IP = $d.Param3 }
}
$what = @{ 21 = 'вход'; 23 = 'выход'; 24 = 'отключение'; 25 = 'переподключение' }
foreach ($e in $sess) {
    $d = Get-EventData $e                                   # User, Address, SessionID
    if ($d.Address -eq 'LOCAL') { continue }                # вход с консоли — не RDP
    $rows += [pscustomobject]@{ Time = $e.TimeCreated; What = $what[$e.Id]; User = $d.User; IP = $d.Address }
}
$rows = $rows | Sort-Object Time
foreach ($r in $rows) {
    $external = -not (Test-PrivateIp $r.IP)
    $night = $r.Time.Hour -lt 7 -or $r.Time.Hour -ge 21 -or $r.Time.DayOfWeek -in 'Saturday', 'Sunday'
    $color = if ($external) { 'Red' } elseif ($night) { 'Yellow' } elseif ($r.What -eq 'аутентификация') { 'White' } else { 'Gray' }
    Write-Host ('  {0:dd.MM.yyyy ddd HH:mm}  ' -f $r.Time) -ForegroundColor DarkGray -NoNewline
    Write-Host ('{0,-16}' -f $r.What) -ForegroundColor Cyan -NoNewline
    Write-Host ('{0,-30}' -f $r.User) -ForegroundColor $color -NoNewline
    Write-Host $(if ($r.IP) { $r.IP } else { '' }) -ForegroundColor $color -NoNewline
    Write-Host $(if ($external) { '  ← ВНЕШНИЙ IP!' } elseif ($night) { '  ← нерабочее время' } else { '' }) -ForegroundColor $color
}
if (-not $rows) { Write-Status OK 'Входящих RDP-подключений не было' }
else {
    Write-Section 'Сводка: кто и откуда'
    $rows | Where-Object What -eq 'аутентификация' | Group-Object User, IP | Sort-Object Count -Descending | ForEach-Object {
        Write-Host ('  {0,4}×  {1}' -f $_.Count, $_.Name)
    }
    $ext = @($rows | Where-Object { -not (Test-PrivateIp $_.IP) })
    if ($ext) { Write-Status FAIL "Подключения с ВНЕШНИХ IP: $($ext.Count). RDP открыт в интернет — закрой 3389 на роутере, используй VPN!" }
}

# ── Исходящие ───────────────────────────────────────────────────────────────
Write-Section 'Исходящие: куда подключались С этого ПК'
$out = @(Get-WinEventSafe -Filter @{ LogName = 'Microsoft-Windows-TerminalServices-RDPClient/Operational'; Id = 1024; StartTime = $start })
$out | ForEach-Object { $d = Get-EventData $_; [pscustomobject]@{ Time = $_.TimeCreated; Server = $d.Value } } |
    Group-Object Server | Sort-Object Count -Descending | ForEach-Object {
        $last = ($_.Group | Sort-Object Time -Descending | Select-Object -First 1).Time
        Write-Host ('  {0,4}×  {1,-30} последний раз {2:dd.MM.yyyy HH:mm}' -f $_.Count, $_.Name, $last)
    }
if (-not $out) { Write-Host '  (нет)' -ForegroundColor DarkGray }

Write-Section 'Сохранённые RDP-серверы (у текущего пользователя)'
$saved = Get-ChildItem 'HKCU:\Software\Microsoft\Terminal Server Client\Servers' -ErrorAction SilentlyContinue
foreach ($s in $saved) {
    $hint = (Get-ItemProperty $s.PSPath -ErrorAction SilentlyContinue).UsernameHint
    Write-Host ('  {0,-30} логин: {1}' -f $s.PSChildName, $hint)
}
if (-not $saved) { Write-Host '  (нет)' -ForegroundColor DarkGray }
