<#
.SYNOPSIS
    Сводка по службам: сколько работает/остановлено, по типу запуска — с полосками. Учебный пример подсчёта.

.DESCRIPTION
    Три способа посчитать объекты:
      1. (команда).Count                — самый простой
      2. Measure-Object                 — ещё Sum / Average / Maximum
      3. Group-Object                   — посчитать сразу по категориям

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\01_pipeline\04_count.ps1

    Права админа: не нужны.
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# СКОЛЬКО СЛУЖБ — НОРМА
#   На Windows 10/11 всего ~250–350 служб, из них работает ~80–150. Это нормально.
#   Автоматических, но остановленных: 0–10 обычно (часть стартует по событию и сама останавливается).
# ═══════════════════════════════════════════════════════════════════════════
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'COUNTING' 'Подсчёт объектов на примере служб'

$svc = Get-Service

# Способ 1 — .Count. @( ) гарантирует массив, даже если найден 1 объект или 0
$running = @($svc | Where-Object { $_.Status -eq 'Running' }).Count
Write-Section 'Способ 1: .Count'
Write-Host "  Всего служб: $($svc.Count),  работает: $running"

# Способ 2 — Measure-Object
Write-Section 'Способ 2: Measure-Object'
$m = $svc | Where-Object { $_.Status -eq 'Running' } | Measure-Object
Write-Host "  Measure-Object вернул объект, в нём .Count = $($m.Count)"

# Способ 3 — Group-Object: считает по каждому значению свойства
function Show-Groups($title, $data, $prop, $colors) {
    Write-Section $title
    $groups = $data | Group-Object $prop | Sort-Object Count -Descending
    $max = ($groups | Measure-Object Count -Maximum).Maximum
    foreach ($g in $groups) {
        $bar = '█' * [math]::Max(1, [math]::Round($g.Count / $max * 30))
        $c = if ($colors.ContainsKey("$($g.Name)")) { $colors["$($g.Name)"] } else { 'Gray' }
        Write-Host ('  {0,-12} {1,4}  ' -f $g.Name, $g.Count) -NoNewline
        Write-Host $bar -ForegroundColor $c
    }
}
Show-Groups 'Способ 3: Group-Object Status'    $svc Status    @{ Running = 'Green'; Stopped = 'DarkGray' }
Show-Groups 'Group-Object StartType'           $svc StartType @{ Automatic = 'Cyan'; Manual = 'Gray'; Disabled = 'DarkRed' }

# Бонус: проблемные — автозапуск, но не работают
$bad = @($svc | Where-Object { $_.StartType -eq 'Automatic' -and $_.Status -ne 'Running' })
Write-Host ''
$st = if ($bad.Count) { 'WARN' } else { 'OK' }
Write-Status $st "Автозапуск, но остановлены: $($bad.Count)   (подробно: .\02_system\02_services.ps1)"
