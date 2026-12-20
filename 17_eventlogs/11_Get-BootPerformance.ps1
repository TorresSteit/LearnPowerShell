<#
.SYNOPSIS
    Сколько грузится Windows (по журналу самой Windows) и что тормозит загрузку: программы, службы, драйверы.
    Ответ на «компьютер долго включается».

.DESCRIPTION
    ИСТОЧНИК: журнал Microsoft-Windows-Diagnostics-Performance/Operational
      100 — время загрузки: MainPath (до рабочего стола) + PostBoot (пока всё «устаканится»)
      101 — программа замедлила загрузку     102 — драйвер     103 — служба
      200 — время выключения                 203 — служба замедлила выключение
    Windows пишет эти события сама, включать ничего не нужно.

.PARAMETER Count
    Сколько последних загрузок показать (по умолчанию 10).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\11_Get-BootPerformance.ps1

    Права админа: НУЖНЫ (журнал диагностики).
    Отключить программы автозапуска:  Диспетчер задач → Автозагрузка
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   ВРЕМЯ ЗАГРУЗКИ (MainPath — до рабочего стола):
#     SSD:  15–40 с — норма · 40–90 с — медленно · 90+ с — что-то сильно мешает
#     HDD:  60–120 с — для HDD это, увы, норма. Лучшее ускорение — замена на SSD (в 3–5 раз быстрее)
#   PostBoot 30+ с — после появления рабочего стола ещё долго грузятся программы автозапуска.
#   «Замедлил загрузку» на 5+ секунд — кандидаты на отключение из автозапуска (Teams, OneDrive, апдейтеры).
#   Драйвер/служба замедляет каждый раз — обновить драйвер или сменить тип запуска службы на «Отложенный».
#   Примечание: «Быстрый запуск» Windows делает выключение похожим на гибернацию — такие старты быстрые и тут не видны.
# ═══════════════════════════════════════════════════════════════════════════════
param([int]$Count = 10)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'BOOT PERFORMANCE' "Время загрузки · $env:COMPUTERNAME"
Assert-Admin -Require | Out-Null

$log = 'Microsoft-Windows-Diagnostics-Performance/Operational'
$boots = @(Get-WinEventSafe -Filter @{ LogName = $log; Id = 100 } -MaxEvents $Count)
if (-not $boots) { Write-Status INFO 'Нет данных о загрузках (журнал пуст или выключен)'; return }

$media = (Get-PhysicalDisk | Where-Object { $_.DeviceId -eq ((Get-Partition -DriveLetter C | Get-Disk).Number) } | Select-Object -First 1).MediaType
Write-Status INFO "Системный диск: $media"

Write-Section 'Последние загрузки'
$max = ($boots | ForEach-Object { [int](Get-EventData $_).BootTime } | Measure-Object -Maximum).Maximum
foreach ($e in $boots) {
    $d = Get-EventData $e
    $main = [math]::Round([int]$d.MainPathBootTime / 1000); $post = [math]::Round([int]$d.BootPostBootTime / 1000); $all = [math]::Round([int]$d.BootTime / 1000)
    $limit = if ($media -eq 'HDD') { 120 } else { 40 }
    $color = if ($main -gt $limit * 2) { 'Red' } elseif ($main -gt $limit) { 'Yellow' } else { 'Green' }
    $bar1 = '█' * [math]::Max(1, [math]::Round([int]$d.MainPathBootTime / $max * 30))
    $bar2 = '░' * [math]::Round([int]$d.BootPostBootTime / $max * 30)
    Write-Host ('  {0:dd.MM.yyyy HH:mm}  ' -f $e.TimeCreated) -ForegroundColor DarkGray -NoNewline
    Write-Host $bar1 -ForegroundColor $color -NoNewline; Write-Host $bar2 -ForegroundColor DarkGray -NoNewline
    Write-Host ('  до рабочего стола {0} с + ещё {1} с = {2} с' -f $main, $post, $all) -ForegroundColor $color
}
Write-Host '  █ до рабочего стола   ░ догрузка программ после входа' -ForegroundColor DarkGray

Write-Section 'Что замедляло загрузку (последние 30 дней)'
$slow = @(Get-WinEventSafe -Filter @{ LogName = $log; Id = 101, 102, 103, 106, 109; StartTime = (Get-Date).AddDays(-30) })
$kinds = @{ 101 = 'программа'; 102 = 'драйвер'; 103 = 'служба'; 106 = 'фоновая операция'; 109 = 'устройство' }
$slow | ForEach-Object {
    $d = Get-EventData $_
    [pscustomobject]@{ Kind = $kinds[$_.Id]; Name = $(if ($d.FriendlyName) { $d.FriendlyName } else { $d.Name }); Degradation = [int]$d.DegradationTime }
} | Group-Object Kind, Name | ForEach-Object {
    [pscustomobject]@{ Name = $_.Name; Times = $_.Count; AvgSec = [math]::Round(($_.Group | Measure-Object Degradation -Average).Average / 1000, 1) }
} | Sort-Object AvgSec -Descending | Select-Object -First 15 | ForEach-Object {
    $color = if ($_.AvgSec -ge 5) { 'Red' } elseif ($_.AvgSec -ge 2) { 'Yellow' } else { 'Gray' }
    Write-Host ('  +{0,5} с  ×{1,-3} {2}' -f $_.AvgSec, $_.Times, $_.Name) -ForegroundColor $color
}
if (-not $slow) { Write-Status OK 'Замедлений не зафиксировано' }

Write-Section 'Выключение'
$sd = @(Get-WinEventSafe -Filter @{ LogName = $log; Id = 200 } -MaxEvents 5)
foreach ($e in $sd) {
    $s = [math]::Round([int](Get-EventData $e).ShutdownTime / 1000)
    Write-Host ('  {0:dd.MM.yyyy HH:mm}  {1} с' -f $e.TimeCreated, $s) -ForegroundColor $(if ($s -gt 60) { 'Yellow' } else { 'Gray' })
}
