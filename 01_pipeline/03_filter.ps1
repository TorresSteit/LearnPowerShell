<#
.SYNOPSIS
    Учебный: фильтрация Where-Object + своя функция с параметрами и проверкой значений.

.DESCRIPTION
    Часть 1 — процессы тяжелее -MinMB, с цветом по размеру.
    Часть 2 — разбор своей функции Format-Size: параметры, значения по умолчанию, ValidateSet,
              приём данных из конвейера (ValueFromPipeline).
    Часть 3 — разные операторы сравнения на живых примерах.

.EXAMPLE
    .\01_pipeline\03_filter.ps1 -MinMB 500

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\01_pipeline\03_filter.ps1
        .\01_pipeline\03_filter.ps1 -MinMB 500

    Права админа: не нужны.
    Шпаргалка операторов:  -eq -ne -gt -ge -lt -le   -like -notlike (шаблон *)   -match (regex)   -in -contains
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАКОЙ ПРОЦЕСС «ТЯЖЁЛЫЙ»
#   > 200 МБ — заметный (браузер, Teams, IDE — норма)
#   > 500 МБ — тяжёлый (IntelliJ, Docker, Chrome с вкладками — норма)
#   > 1 ГБ   — очень тяжёлый. Норма для IDE/виртуалок/браузера с 30+ вкладками, но не для «блокнота»
#   Незнакомый процесс > 500 МБ — проверь путь и подпись: .\03_security\01_processes.ps1
# ═══════════════════════════════════════════════════════════════════════════
param([int]$MinMB = 200)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'WHERE-OBJECT' "Фильтры и функции · порог $MinMB MB"

# ── Своя функция «по-взрослому» ─────────────────────────────────────────────
function Format-Size {
    [CmdletBinding()]
    param(
        # ValueFromPipeline — можно писать  12345 | Format-Size
        [Parameter(Mandatory, ValueFromPipeline)][double]$Bytes,
        # ValidateSet — разрешены только эти значения, иначе PowerShell сам выдаст ошибку
        [ValidateSet('Auto', 'KB', 'MB', 'GB')][string]$Unit = 'Auto',
        [int]$Decimals = 1
    )
    process {                                                   # process { } выполняется для КАЖДОГО объекта из конвейера
        if ($Unit -eq 'Auto') {
            $Unit = if ($Bytes -ge 1GB) { 'GB' } elseif ($Bytes -ge 1MB) { 'MB' } else { 'KB' }
        }
        $div = switch ($Unit) { 'KB' { 1KB } 'MB' { 1MB } 'GB' { 1GB } }
        "{0:N$Decimals} $Unit" -f ($Bytes / $div)               # "{0:N1}" — число с 1 знаком после запятой
    }
}

# ── Часть 1: фильтр ─────────────────────────────────────────────────────────
Write-Section "Процессы тяжелее $MinMB MB"
# $MinMB * 1MB: число мегабайт → байты. -gt = «больше чем»
$heavy = Get-Process | Where-Object { $_.WorkingSet64 -gt $MinMB * 1MB } | Sort-Object WorkingSet64 -Descending
foreach ($p in $heavy) {
    $color = if ($p.WorkingSet64 -gt 1GB) { 'Red' } elseif ($p.WorkingSet64 -gt 500MB) { 'Yellow' } else { 'Gray' }
    Write-Host ('  {0,-28} {1,10}   PID {2}' -f $p.ProcessName, ($p.WorkingSet64 | Format-Size), $p.Id) -ForegroundColor $color
}
if (-not $heavy) { Write-Status OK "Нет процессов тяжелее $MinMB MB" }

# ── Часть 2: функция в деле ─────────────────────────────────────────────────
Write-Section 'Format-Size: примеры'
Write-Host "  1536 | Format-Size                  → $(1536 | Format-Size)"
Write-Host "  5GB  | Format-Size -Unit MB         → $(5GB | Format-Size -Unit MB -Decimals 0)"
Write-Host "  123456789 | Format-Size -Decimals 3 → $(123456789 | Format-Size -Decimals 3)"

# ── Часть 3: операторы ──────────────────────────────────────────────────────
Write-Section 'Операторы сравнения на живых данных'
$svc = Get-Service
Write-Host ('  {0,-52} {1}' -f "-eq   Status -eq 'Running'",          @($svc | Where-Object Status -eq 'Running').Count)
Write-Host ('  {0,-52} {1}' -f "-like Name -like 'Win*'",              @($svc | Where-Object Name -like 'Win*').Count)
Write-Host ('  {0,-52} {1}' -f "-match DisplayName -match 'Update|Обновл'", @($svc | Where-Object DisplayName -match 'Update|Обновл').Count)
Write-Host ('  {0,-52} {1}' -f "-in   StartType -in 'Disabled','Manual'", @($svc | Where-Object { $_.StartType -in 'Disabled', 'Manual' }).Count)
Write-Host "`n  Цифра справа — сколько служб прошло фильтр." -ForegroundColor DarkGray
