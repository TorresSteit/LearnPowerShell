<#
.SYNOPSIS
    Отчёт по реестру: что работает от 220 В без UPS, суммы ватт по группам UPS,
    минимальная мощность (Вт/VA) и ёмкость батареи — та же логика, что на листе «Расчёт UPS».

.DESCRIPTION
    Читает output\inventory_master.csv, ничего не меняет в нём.
    Сохраняет output\ups_report_<дата>.csv (по группам) и печатает списки «что дозаполнить».

.PARAMETER Reserve
    Запас по мощности (по умолчанию 1.3).
.PARAMETER PowerFactor
    cos φ для пересчёта Вт → VA (по умолчанию 0.6).
.PARAMETER NetMinutes
    Сколько минут должна держать сетевая группа (NET*), по умолчанию 30.
.PARAMETER DefaultMinutes
    Сколько минут для остальных групп (успеть сохранить и выключить), по умолчанию 7.

.EXAMPLE
    .\07_Show-UpsReport.ps1
#>
[CmdletBinding()]
param(
    [double]$Reserve = 1.3,
    [double]$PowerFactor = 0.6,
    [int]$NetMinutes = 30,
    [int]$DefaultMinutes = 7
)

. "$PSScriptRoot\_Common.ps1"

$masterPath = Get-InvMasterPath
if (-not (Test-Path $masterPath)) { throw "Нет $masterPath — сначала запустите 05_Merge-Inventory.ps1" }
$rows = @(Import-InvCsv $masterPath | ForEach-Object { ConvertTo-InvRow $_ })
foreach ($r in $rows) { $r.'Нужен UPS?' = Get-UpsNeed $r }

function Get-UpsClass {
    param([double]$Va, [double]$W, [string]$Group)
    if ($Group -like 'NET*' -and $W -le 30) { return 'мини-DC UPS для модема/роутера (типа EATON 3S Mini 36 W) или 650 VA' }
    if ($Va -le 650)  { return '650 VA line-interactive (типа CyberPower UT650EG-FR)' }
    if ($Va -le 900)  { return '900 VA line-interactive (типа EATON 5E 900 FR)' }
    if ($Va -le 1000) { return '1000 VA с AVR/LCD (типа CyberPower VP1000ELCD-FR)' }
    if ($Va -le 1500) { return '1500 VA, желательно чистый синус' }
    'больше 1500 VA — разбить на несколько групп или on-line UPS'
}

Write-Host "`n=== Сводка ===" -ForegroundColor Cyan
$rows | Group-Object { $_.'Нужен UPS?' } | Sort-Object Name |
    Format-Table @{ n = 'Статус'; e = { if ($_.Name) { $_.Name } else { '(пусто)' } } }, @{ n = 'Устройств'; e = { $_.Count } } -AutoSize

$need = @($rows | Where-Object { $_.'Нужен UPS?' -eq 'ДА' })
Write-Host "=== На 220 В без UPS, а UPS нужен: $($need.Count) ===" -ForegroundColor Yellow
$need | Sort-Object 'Критичность (1-3)', 'Помещение' |
    Format-Table '№', 'Помещение', 'Место / стол', 'Устройство', 'Тип', 'IP', 'Мощность, Вт', 'Питание сейчас', 'Критичность (1-3)', 'Группа UPS' -AutoSize |
    Out-String -Width 220 | Write-Host

# --- по группам ---
$report = @()
$groups = $need | Group-Object { if ($_.'Группа UPS') { $_.'Группа UPS' } else { '(без группы)' } }
foreach ($g in $groups) {
    $w = 0.0; $unknown = 0
    foreach ($d in $g.Group) { $n = ConvertTo-Number $d.'Мощность, Вт'; if ($null -ne $n -and $n -gt 0) { $w += $n } else { $unknown++ } }
    $minW  = [math]::Ceiling($w * $Reserve / 10) * 10
    $minVa = [math]::Ceiling($minW / $PowerFactor / 10) * 10
    $min   = if ($g.Name -like 'NET*') { $NetMinutes } else { $DefaultMinutes }
    $wh    = [math]::Ceiling($w * $min / 60 / 0.7)
    $report += [pscustomobject][ordered]@{
        'Группа UPS'              = $g.Name
        'Устройств'               = $g.Count
        'Что в группе'            = ($g.Group | ForEach-Object { $_.'Устройство' }) -join ', '
        'Сумма, Вт'               = $w
        'Без мощности'            = $unknown
        'Мин. мощность UPS, Вт'   = $minW
        'Мин. VA'                 = $minVa
        'Время, мин'              = $min
        'Ёмкость батареи, Вт·ч'   = $wh
        'Класс UPS (подсказка)'   = if ($g.Name -eq '(без группы)') { 'сначала раздайте устройствам группы UPS' } else { Get-UpsClass -Va $minVa -W $w -Group $g.Name }
    }
}
Write-Host '=== Расчёт по группам UPS ===' -ForegroundColor Cyan
$report | Sort-Object 'Группа UPS' | Format-Table -AutoSize -Wrap | Out-String -Width 220 | Write-Host

# --- что дозаполнить ---
$noPower = @($rows | Where-Object { $_.'Устройство' -and -not $_.'Питание сейчас' })
$noRoom  = @($rows | Where-Object { $_.'Устройство' -and -not $_.'Помещение' })
$typical = @($need | Where-Object { $_.'Откуда Вт' -eq 'Типовая (из таблицы)' -and $_.'Тип' -notin @('ПК', 'Ноутбук', 'Монитор') })
$lasers  = @($rows | Where-Object { $_.'Тип' -eq 'МФУ' -and $_.'Примечания' -match 'уточнить' })
$oldUps  = @($rows | Where-Object { $_.'Питание сейчас' -eq 'UPS' -and -not $_.'Если UPS — какой (модель, возраст батареи)' })

Write-Host '=== Дозаполнить при обходе ===' -ForegroundColor Yellow
Write-Host " Не указано, чем запитано:          $($noPower.Count)"
Write-Host " Не указано помещение:              $($noRoom.Count)"
Write-Host " Сетевые устройства с типовой Вт:   $($typical.Count)  (посмотреть табличку на БП)"
Write-Host " МФУ — уточнить лазерный/струйный:  $($lasers.Count)  (лазерные НЕ подключать к UPS)"
Write-Host " На UPS, но не записана модель/батарея: $($oldUps.Count)  (батареи старше 3–4 лет — под замену)"

$path = Join-Path (Get-InvOutputDir) "ups_report_$(Get-InvStamp).csv"
if ($report.Count) { Export-InvCsv -Rows $report -Path $path; Write-Host "`nОтчёт по группам: $path" -ForegroundColor Green }
