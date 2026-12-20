<#
.SYNOPSIS
    Что находил Microsoft Defender и что с этим сделал; отключали ли защиту; меняли ли настройки
    (исключения — любимый приём вредоносов). Плюс текущее состояние Defender.

.DESCRIPTION
    СОБЫТИЯ (журнал Microsoft-Windows-Windows Defender/Operational)
      1116 — обнаружена угроза          1117 — выполнено действие (удалено/в карантин)
      1118/1119 — действие не удалось   1006/1007 — найдено вредоносное ПО (старый формат)
      5001 — защита в реальном времени ОТКЛЮЧЕНА
      5007 — изменена настройка (в т.ч. добавлено ИСКЛЮЧЕНИЕ)
      5010/5012 — отключено сканирование шпионских программ/вирусов
      1000/1001 — сканирование началось/закончилось     2001 — ошибка обновления баз

.PARAMETER Days
    За сколько дней (по умолчанию 30).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\06_Get-DefenderEvents.ps1
        .\17_eventlogs\06_Get-DefenderEvents.ps1 -Days 90

    Права админа: желательно (исключения видно только админу).
    Быстрая проверка:  Start-MpScan -ScanType QuickScan      Полная:  Start-MpScan -ScanType FullScan
    Обновить базы:     Update-MpSignature                    Карантин: Get-MpThreat
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   Обнаружения:
#     Действие «Удалено/Карантин» успешно  — Defender справился. Но выясни ОТКУДА пришло (почта? флешка? сайт?).
#     Действие НЕ удалось / повторяется    — угроза активна. Полная проверка, при необходимости — переустановка.
#     PUA (потенциально нежелательное ПО)  — «кряки», тулбары, майнеры, иногда легальные утилиты (NirSoft, PsExec).
#     HackTool                             — инструменты взлома (Mimikatz). На ПК сотрудника — ИНЦИДЕНТ.
#   5001 (отключена защита)  — если не ты отключал — ✖ серьёзно: вредонос пытается работать без помех.
#   5007 с ExclusionPath     — кто-то добавил папку в исключения. Проверь путь: исключение Temp/AppData = ✖ почти всегда вредонос.
#   Исключения от админов для баз данных, Docker, IntelliJ-проектов — нормально.
# ═══════════════════════════════════════════════════════════════════════════════
param([int]$Days = 30)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'DEFENDER EVENTS' "Microsoft Defender · $Days дн."
$isAdmin = Assert-Admin
$start = (Get-Date).AddDays(-$Days)

# ── Текущее состояние ───────────────────────────────────────────────────────
Write-Section 'Состояние сейчас'
try {
    $mp = Get-MpComputerStatus -ErrorAction Stop
    Write-Status $(if ($mp.RealTimeProtectionEnabled) { 'OK' } else { 'FAIL' }) "Защита в реальном времени: $(if ($mp.RealTimeProtectionEnabled) { 'включена' } else { 'ВЫКЛЮЧЕНА' })"
    Write-Status $(if ($mp.AntivirusSignatureAge -le 3) { 'OK' } else { 'WARN' }) "Базы: $($mp.AntivirusSignatureAge) дн. (версия $($mp.AntivirusSignatureVersion))"
    Write-Status INFO "Последняя быстрая проверка: $($mp.QuickScanEndTime) · полная: $($mp.FullScanEndTime)"
} catch { Write-Status WARN 'Defender не отвечает — возможно, стоит сторонний антивирус' }

if ($isAdmin) {
    $pref = Get-MpPreference -ErrorAction SilentlyContinue
    $ex = @($pref.ExclusionPath) + @($pref.ExclusionProcess) + @($pref.ExclusionExtension) | Where-Object { $_ -and $_ -notmatch 'N/A' }
    Write-Section 'Исключения (что Defender НЕ проверяет)'
    if ($ex) {
        foreach ($x in $ex) {
            $bad = $x -match '(?i)\\Temp|\\AppData|\\Users\\Public|\\Downloads|^[A-Z]:\\?$|\.exe$|^\.?(exe|dll|ps1)$'
            Write-Host "  $(if ($bad) { '✖' } else { '•' }) $x" -ForegroundColor $(if ($bad) { 'Red' } else { 'Gray' })
        }
    } else { Write-Status OK 'Исключений нет' }
}

# ── Обнаружения ─────────────────────────────────────────────────────────────
Write-Section 'Найденные угрозы'
$det = @(Get-WinEventSafe -Filter @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 1116, 1117, 1118, 1119, 1006, 1007; StartTime = $start })
foreach ($e in ($det | Sort-Object TimeCreated)) {
    $d = Get-EventData $e
    $name = $d.'Threat Name'; $path = $d.Path; $act = $d.'Action Name'; $sev = $d.'Severity Name'; $user = $d.'Detection User'
    $color = switch ($e.Id) { 1117 { 'Green' } 1116 { 'Yellow' } default { 'Red' } }
    $label = switch ($e.Id) { 1116 { 'ОБНАРУЖЕНО' } 1117 { 'ОБЕЗВРЕЖЕНО' } 1118 { 'ОШИБКА действия' } 1119 { 'КРИТИЧ. ОШИБКА' } default { 'ОБНАРУЖЕНО' } }
    Write-Host ''
    Write-Host ('  {0:dd.MM.yyyy HH:mm}  ' -f $e.TimeCreated) -ForegroundColor DarkGray -NoNewline
    Write-Host ('{0,-16}' -f $label) -ForegroundColor $color -NoNewline
    Write-Host "$name" -ForegroundColor White -NoNewline
    Write-Host "  [$sev]" -ForegroundColor DarkGray
    if ($path) { Write-Host "      файл: $($path -replace '^file:_', '')" -ForegroundColor Gray }
    if ($act)  { Write-Host "      действие: $act · пользователь: $user" -ForegroundColor DarkGray }
}
if (-not $det) { Write-Status OK "За $Days дн. угроз не найдено" }

# ── Отключения и изменения настроек ─────────────────────────────────────────
Write-Section 'Отключение защиты и изменение настроек'
$cfg = @(Get-WinEventSafe -Filter @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 5001, 5007, 5010, 5012, 2001; StartTime = $start })
$shown = 0
foreach ($e in ($cfg | Sort-Object TimeCreated)) {
    $d = Get-EventData $e
    $txt = switch ($e.Id) {
        5001 { 'ЗАЩИТА В РЕАЛЬНОМ ВРЕМЕНИ ОТКЛЮЧЕНА' }
        5010 { 'Отключено сканирование шпионских программ' }
        5012 { 'Отключено антивирусное сканирование' }
        2001 { "Ошибка обновления баз: $($d.'Error Description')" }
        5007 { "Настройка: $($d.'New Value')" }
    }
    # 5007 бывает очень много (служебные изменения) — показываем только исключения и отключения
    if ($e.Id -eq 5007 -and $txt -notmatch '(?i)Exclusion|Disable') { continue }
    $shown++
    $color = if ($e.Id -in 5001, 5010, 5012 -or $txt -match '(?i)\\Temp|\\AppData') { 'Red' } else { 'Yellow' }
    Write-Host ('  {0:dd.MM.yyyy HH:mm}  ' -f $e.TimeCreated) -ForegroundColor DarkGray -NoNewline
    Write-Host $txt -ForegroundColor $color
}
if (-not $shown) { Write-Status OK 'Защиту не отключали, исключений не добавляли' }
