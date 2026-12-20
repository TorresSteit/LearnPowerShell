<#
.SYNOPSIS
    История включений и выключений ПК: нормальные (кто и почему), аварийные (пропало питание),
    синие экраны — на временной шкале, с итогом «сколько раз пропадало 220 В».

.DESCRIPTION
    Event 41   (Kernel-Power) — система перезагрузилась без чистого выключения.
    Event 6008 (EventLog)     — предыдущее выключение было неожиданным.
    Event 1001 (BugCheck)     — синий экран (BSOD).
    Event 1074 (User32)       — нормальное выключение/перезагрузка: кто и по какой причине.
    Event 6005 / 6006         — журнал запущен (включение) / остановлен (выключение).

    Много аварийных выключений на ПК без UPS = прямой аргумент для ревизии UPS.

.PARAMETER Days
    За сколько дней смотреть (по умолчанию 90).

.PARAMETER ComputerName
    Проверить другой ПК (нужен доступ к журналу по сети).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\07_logs\03_shutdowns.ps1
        .\07_logs\03_shutdowns.ps1 -Days 365
        .\07_logs\03_shutdowns.ps1 -ComputerName PC-01

    Права админа: не нужны локально.
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАК ПОНЯТЬ РЕЗУЛЬТАТ
#   0 аварийных за 3 месяца  — отлично
#   1–2                     — бывает (зависание, кто-то выдернул шнур)
#   3+                      — системная проблема: питание (нужен UPS!), перегрев, блок питания, драйвер
#   Синие экраны 2+ за месяц — драйвер, память (проверить: mdsched) или диск
#   Если аварийные выключения на нескольких ПК в ОДНО ВРЕМЯ — это пропадало 220 В в офисе.
# ═══════════════════════════════════════════════════════════════════════════
param(
    [int]$Days = 90,
    [string]$ComputerName = $env:COMPUTERNAME
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'POWER HISTORY' "Включения и выключения · $ComputerName · $Days дн."

$p = @{ FilterHashtable = @{ LogName = 'System'; Id = 41, 6008, 1001, 1074, 6005, 6006; StartTime = (Get-Date).AddDays(-$Days) }; ErrorAction = 'SilentlyContinue' }
if ($ComputerName -ne $env:COMPUTERNAME) { $p.ComputerName = $ComputerName }
$events = @(Get-WinEvent @p | Where-Object { $_.Id -ne 1001 -or $_.ProviderName -match 'BugCheck|WER-SystemErrorReporting' } | Sort-Object TimeCreated -Descending)

if (-not $events) { Write-Status INFO 'Событий не найдено (или журнал короче выбранного периода)'; return }

$count = @{ crash = 0; bsod = 0; planned = 0 }
Write-Host ''
foreach ($e in ($events | Select-Object -First 40)) {
    switch ($e.Id) {
        41   { $icon = '⚡'; $color = 'Red';      $text = 'АВАРИЙНО: перезагрузка без завершения работы (питание / зависание)'; $count.crash++ }
        6008 { $icon = '⚡'; $color = 'Red';      $text = 'Предыдущее выключение было неожиданным'; }
        1001 { $icon = '💀'; $color = 'Magenta';  $text = 'Синий экран (BSOD)'; $count.bsod++ }
        1074 {
            $icon = '⏻'; $color = 'Gray'; $count.planned++
            # Свойства 1074: [0] процесс, [4] тип (перезапуск/выключение), [5] комментарий, [6] пользователь
            $pr = $e.Properties
            $proc = Split-Path $pr[0].Value -Leaf
            $text = "{0}: {1} · {2}{3}" -f $pr[4].Value, $pr[6].Value, $proc, $(if ($pr[5].Value) { " · $($pr[5].Value)" })
        }
        6005 { $icon = '▲'; $color = 'Green';    $text = 'Включение' }
        6006 { $icon = '▼'; $color = 'DarkGray'; $text = 'Выключение (штатное)' }
    }
    Write-Host ('  {0:dd.MM.yyyy HH:mm}  ' -f $e.TimeCreated) -ForegroundColor DarkGray -NoNewline
    Write-Host "$icon  " -ForegroundColor $color -NoNewline
    Write-Host $text -ForegroundColor $color
}
if ($events.Count -gt 40) { Write-Host "  … ещё $($events.Count - 40) событий" -ForegroundColor DarkGray }

Write-Host ''
$st = if ($count.crash -ge 3) { 'FAIL' } elseif ($count.crash) { 'WARN' } else { 'OK' }
Write-Status $st "Аварийных перезагрузок (Kernel-Power 41) за $Days дн.: $($count.crash)"
if ($count.bsod) { Write-Status WARN "Синих экранов: $($count.bsod)  → дампы в C:\Windows\Minidump, анализ: WinDbg / BlueScreenView" }
Write-Status INFO "Штатных выключений/перезагрузок: $($count.planned)"
if ($count.crash) {
    Write-Host '           ➜ Если ПК без UPS — запиши в ревизию (08_inventory\04_Add-Device.ps1, Power = Розетка напрямую).' -ForegroundColor DarkYellow
}
