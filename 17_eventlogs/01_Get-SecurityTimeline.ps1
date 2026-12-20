<#
.SYNOPSIS
    Временная шкала событий безопасности: входы, неудачные входы, блокировки, создание/удаление учёток,
    сброс паролей, изменения групп, новые службы и задачи, очистка журналов — всё в одной ленте с цветом.

.DESCRIPTION
    ЗАЧЕМ ВРЕМЕННАЯ ШКАЛА
      Одно событие мало что говорит. Цепочка — говорит всё:
        много 4625 → 4624 с того же IP → 4720 (создал учётку) → 4732 (в админы) → 7045 (служба) → 1102 (очистил журнал)
      Это классическая атака. В отдельных журналах её не видно, на шкале — сразу.

    ОТКУДА ДАННЫЕ
      Security (нужен админ) + System (службы, очистка). Коды — 17_eventlogs\ЖУРНАЛЫ_ШПАРГАЛКА.md.
      Обычные входы самой системы (SYSTEM, служебные, компьютерные учётки с $) скрываются.

.PARAMETER Hours
    За сколько часов (по умолчанию 24).

.PARAMETER User
    Только события про этого пользователя.

.PARAMETER IncludeLogons
    Показывать и обычные успешные входы (по умолчанию — только RDP и сетевые с чужих IP, чтобы не было шума).

.EXAMPLE
    .\17_eventlogs\01_Get-SecurityTimeline.ps1 -Hours 72
.EXAMPLE
    .\17_eventlogs\01_Get-SecurityTimeline.ps1 -Hours 168 -User ivanov -IncludeLogons

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\01_Get-SecurityTimeline.ps1
        .\17_eventlogs\01_Get-SecurityTimeline.ps1 -Hours 168 -IncludeLogons
        .\17_eventlogs\01_Get-SecurityTimeline.ps1 -User ivanov -Hours 720

    Права админа: НУЖНЫ (журнал Security).
    На контроллере домена события учёток/групп — для ВСЕГО домена. Запусти там: Enter-PSSession dc01
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   Серым   — обычное (входы, выходы)
#   Жёлтым  — стоит глянуть: неудачные входы, сброс пароля, изменение группы, новая задача
#   Красным — важно: блокировка, создание/удаление учётки, ДОБАВЛЕНИЕ В АДМИНЫ, новая служба, очистка журнала
#   Норма за сутки на обычном ПК: несколько входов, 0–5 неудачных, ноль созданий учёток/служб.
#   Если видишь создание учётки или добавление в админы, а ты этого не делал — это инцидент.
# ═══════════════════════════════════════════════════════════════════════════════
param(
    [int]$Hours = 24,
    [string]$User,
    [switch]$IncludeLogons
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'SECURITY TIMELINE' "Последние $Hours ч$(if ($User) { " · $User" })"
Assert-Admin -Require | Out-Null

$start = (Get-Date).AddHours(-$Hours)
$secIds = 4624, 4625, 4648, 4720, 4722, 4724, 4725, 4726, 4728, 4732, 4756, 4729, 4733, 4757, 4740, 4697, 4698, 1102, 4719
$events = @(Get-WinEventSafe -Filter @{ LogName = 'Security'; Id = $secIds; StartTime = $start })
$events += @(Get-WinEventSafe -Filter @{ LogName = 'System'; Id = 7045, 104; StartTime = $start })
Write-Host "  Событий найдено: $($events.Count)" -ForegroundColor DarkGray

$logonTypes = @{ '2' = 'локально'; '3' = 'по сети'; '4' = 'задача'; '5' = 'служба'; '7' = 'разблокировка'; '8' = 'открытым текстом!'; '9' = 'runas /netonly'; '10' = 'RDP'; '11' = 'кэш' }
$noise = '\$$|^(SYSTEM|СИСТЕМА|LOCAL SERVICE|NETWORK SERVICE|ANONYMOUS LOGON|DWM-\d+|UMFD-\d+|-)$'

$rows = foreach ($e in $events) {
    $d = Get-EventData $e
    $actor = $d.SubjectUserName; $target = $d.TargetUserName
    $color = 'Gray'; $text = ''; $skip = $false
    # ВАЖНО: continue внутри switch действует на сам switch, а не на цикл, поэтому используем флаг $skip
    switch ($e.Id) {
        4624 {
            if ($target -match $noise) { $skip = $true; break }
            $lt = $d.LogonType
            $ip = if ($d.IpAddress -and $d.IpAddress -notin '-', '127.0.0.1', '::1') { $d.IpAddress } else { '' }
            if (-not $IncludeLogons -and $lt -ne '10' -and -not ($lt -eq '3' -and $ip)) { $skip = $true; break }
            $text = "ВХОД $($logonTypes[$lt]): $($d.TargetDomainName)\$target$(if ($ip) { " с $ip" })"
            $color = if ($lt -eq '10') { 'Magenta' } elseif ($lt -eq '8') { 'Red' } else { 'Gray' }
        }
        4625 { $text = "НЕУДАЧНЫЙ вход: $target$(if ($d.IpAddress -and $d.IpAddress -ne '-') { " с $($d.IpAddress)" }) (код $($d.SubStatus))"; $color = 'Yellow' }
        4648 { if ($actor -match $noise) { $skip = $true; break }; $text = "Явные учётные данные: $actor → $target на $($d.TargetServerName)"; $color = 'Yellow' }
        4720 { $text = "СОЗДАН пользователь $target (кем: $actor)"; $color = 'Red' }
        4722 { $text = "Включён пользователь $target (кем: $actor)"; $color = 'Yellow' }
        4725 { $text = "Отключён пользователь $target (кем: $actor)"; $color = 'Yellow' }
        4724 { $text = "СБРОШЕН пароль $target (кем: $actor)"; $color = 'Yellow' }
        4726 { $text = "УДАЛЁН пользователь $target (кем: $actor)"; $color = 'Red' }
        { $_ -in 4728, 4732, 4756 } {
            $member = if ($d.MemberName -and $d.MemberName -ne '-') { $d.MemberName -replace '^CN=([^,]+).*', '$1' } else { $d.MemberSid }
            $isAdm = $target -match 'Admin|Администр'
            $text = "ДОБАВЛЕН в группу «$target»: $member (кем: $actor)"; $color = if ($isAdm) { 'Red' } else { 'Yellow' }
        }
        { $_ -in 4729, 4733, 4757 } {
            $member = if ($d.MemberName -and $d.MemberName -ne '-') { $d.MemberName -replace '^CN=([^,]+).*', '$1' } else { $d.MemberSid }
            $text = "Убран из группы «$target»: $member (кем: $actor)"; $color = 'Yellow'
        }
        4740 { $text = "ЗАБЛОКИРОВАН $target (источник: $($d.TargetDomainName))"; $color = 'Red' }
        4697 { $text = "Установлена служба: $($d.ServiceName) → $($d.ServiceFileName)"; $color = 'Red' }
        4698 { $text = "Создана задача планировщика: $($d.TaskName) (кем: $actor)"; $color = 'Yellow' }
        4719 { $text = "Изменена политика аудита (кем: $actor)"; $color = 'Red' }
        1102 { $text = "ЖУРНАЛ SECURITY ОЧИЩЕН (кем: $($d.SubjectUserName))"; $color = 'Red' }
        104  { $text = "Журнал System очищен"; $color = 'Red' }
        7045 { $text = "Новая служба: $($d.ServiceName) → $($d.ImagePath) (от: $($d.AccountName))"; $color = 'Red' }
    }
    if ($skip -or -not $text) { continue }
    if ($User -and "$actor $target $text" -notmatch [regex]::Escape($User)) { continue }
    [pscustomobject]@{ Time = $e.TimeCreated; Id = $e.Id; Text = $text; Color = $color }
}

$rows = @($rows | Sort-Object Time)
Write-Host ''
$lastDay = $null
foreach ($r in $rows) {
    $day = $r.Time.ToString('dd.MM.yyyy, dddd')
    if ($day -ne $lastDay) { Write-Host "  ── $day" -ForegroundColor DarkCyan; $lastDay = $day }
    Write-Host ('  {0:HH:mm:ss}  ' -f $r.Time) -ForegroundColor DarkGray -NoNewline
    Write-Host ('{0,5}  ' -f $r.Id) -ForegroundColor DarkGray -NoNewline
    Write-Host $r.Text -ForegroundColor $r.Color
}
if (-not $rows) { Write-Status OK 'Значимых событий нет' }

# ── Итог ────────────────────────────────────────────────────────────────────
Write-Host ''
$red = @($rows | Where-Object Color -eq 'Red').Count
$fails = @($rows | Where-Object Id -eq 4625).Count
Write-Status $(if ($red) { 'WARN' } else { 'OK' }) "Важных (красных) событий: $red"
Write-Status $(if ($fails -gt 20) { 'WARN' } else { 'INFO' }) "Неудачных входов: $fails"
Write-Host '  Коды событий: 17_eventlogs\ЖУРНАЛЫ_ШПАРГАЛКА.md' -ForegroundColor DarkGray
