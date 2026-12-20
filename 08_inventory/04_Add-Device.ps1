<#
.SYNOPSIS
    Добавить устройство вручную или дописать данные к уже найденному (помещение, стол, сотрудник,
    чем запитано, какой UPS, мощность по табличке/ваттметру, группа UPS).

.DESCRIPTION
    Пишет в output\manual_devices.csv. При следующем 05_Merge-Inventory.ps1 ручные данные
    имеют приоритет над автосбором и не теряются при повторных сканах.
    Без параметров — интерактивный режим с вопросами.

.PARAMETER Match
    IP, MAC, Hostname, S/N или ID устройства, которое уже есть в inventory_master.csv —
    тогда данные допишутся к нему, а не создастся новая строка.

.EXAMPLE
    .\04_Add-Device.ps1
    (интерактивно)
.EXAMPLE
    .\04_Add-Device.ps1 -Match 192.168.1.1 -Room 'Серверная' -Desk 'Стойка' -Power 'Розетка напрямую' -Criticality 1 -UpsGroup NET -Watts 12 -WattSource 'Табличка'
.EXAMPLE
    .\04_Add-Device.ps1 -Room 'Офис 2' -Desk 'Стол 4' -Device 'Принтер Canon' -Type 'Принтер лазерный' -Power 'Сетевой фильтр' -Criticality 3
.EXAMPLE
    .\04_Add-Device.ps1 -Match PC-ACCOUNT01 -Power UPS -UpsInfo 'APC Back-UPS 650, батарея 2021'
#>
[CmdletBinding()]
param(
    [string]$Match,
    [string]$Room,
    [string]$Desk,
    [string]$Employee,
    [string]$Device,
    [ValidateSet('ПК', 'Ноутбук', 'Монитор', 'Модем ISP', 'Роутер / firewall', 'Switch', 'Wi-Fi точка',
        'NAS / сервер', 'IP-телефон / АТС', 'Камера / NVR', 'Принтер струйный', 'Принтер лазерный',
        'МФУ', 'Прочее (чайник, обогреватель)')]
    [string]$Type,
    [string]$Model,
    [string]$Serial,
    [string]$IP,
    [string]$MAC,
    [double]$Watts,
    [ValidateSet('Табличка', 'Замер ваттметром', 'Типовая (из таблицы)')]
    [string]$WattSource,
    [ValidateSet('Розетка напрямую', 'Удлинитель', 'Сетевой фильтр', 'UPS', 'PoE от свитча')]
    [string]$Power,
    [string]$UpsInfo,
    [ValidateRange(1, 3)]
    [int]$Criticality,
    [string]$UpsGroup,
    [string]$Notes
)

. "$PSScriptRoot\_Common.ps1"

function Read-Choice {
    param([string]$Prompt, [string[]]$Options, [switch]$AllowEmpty)
    Write-Host $Prompt -ForegroundColor Cyan
    for ($i = 0; $i -lt $Options.Count; $i++) { Write-Host ("  {0,2}) {1}" -f ($i + 1), $Options[$i]) }
    while ($true) {
        $a = Read-Host '  номер (Enter — пропустить)'
        if (-not $a) { if ($AllowEmpty) { return '' } else { continue } }
        $n = 0
        if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $Options.Count) { return $Options[$n - 1] }
        Write-Host '  нет такого номера' -ForegroundColor Red
    }
}

function Read-Text([string]$Prompt, [string]$Default) {
    $suffix = if ($Default) { " [$Default]" } else { '' }
    $a = Read-Host "$Prompt$suffix"
    if (-not $a) { return $Default } else { return $a.Trim() }
}

$interactive = ($PSBoundParameters.Count -eq 0)
$master = @(Import-InvCsv (Get-InvMasterPath))
$found = $null

if ($interactive) {
    Write-Host "=== Добавление / дополнение устройства ===`n" -ForegroundColor Green
    $Match = Read-Text 'Устройство уже есть в инвентаре? Введите IP / MAC / имя / S/N (или Enter — новое)'
}

if ($Match) {
    $m = $Match.Trim(); $mm = Format-Mac $m
    $found = @($master | Where-Object {
        $_.ID -eq $m -or $_.IP -eq $m -or $_.Hostname -eq $m -or $_.Hostname -like "$m.*" -or
        $_.'Инв. № / S/N' -eq $m -or ($mm.Length -eq 17 -and $_.MAC -eq $mm)
    })
    if ($found.Count -eq 0) {
        Write-Warning "В inventory_master.csv не найдено: $Match. Будет создана новая строка (сначала запустите 05_Merge-Inventory.ps1, если сканы ещё не сведены)."
        $found = $null
    } else {
        if ($found.Count -gt 1) {
            $found = @($found | Where-Object { $_.'Тип' -ne 'Монитор' })
            if ($found.Count -gt 1) { Write-Warning "Найдено несколько строк, беру первую: $($found[0].'Устройство') $($found[0].IP)" }
        }
        $found = $found[0]
        Write-Host ("Найдено: {0} | {1} | {2} | {3} | {4}" -f $found.'Устройство', $found.'Тип', $found.'Производитель / модель', $found.IP, $found.MAC) -ForegroundColor Green
    }
}

if ($interactive) {
    $d = if ($found) { $found } else { New-InvRow }
    $Room     = Read-Text 'Помещение' $d.'Помещение'
    $Desk     = Read-Text 'Место / стол' $d.'Место / стол'
    $Employee = Read-Text 'Сотрудник' $d.'Сотрудник'
    $Device   = Read-Text 'Устройство (как называть)' $d.'Устройство'
    if (-not $found -or -not $d.'Тип' -or (Read-Text 'Изменить тип? (y/N)' 'n') -eq 'y') {
        $x = Read-Choice 'Тип устройства:' $script:DeviceTypes -AllowEmpty:([bool]$found); if ($x) { $Type = $x }
    }
    $Model    = Read-Text 'Производитель / модель' $d.'Производитель / модель'
    $Serial   = Read-Text 'Инв. № / S/N' $d.'Инв. № / S/N'
    if (-not $found) { $IP = Read-Text 'IP (если есть)' ''; $MAC = Read-Text 'MAC (если есть)' '' }
    $w = Read-Text 'Мощность, Вт (по табличке/ваттметру; Enter — оставить)' $d.'Мощность, Вт'
    if ($w) { $Watts = ConvertTo-Number $w }
    if ($w -and $w -ne $d.'Мощность, Вт') { $x = Read-Choice 'Откуда ватты:' $script:WattSources -AllowEmpty; if ($x) { $WattSource = $x } }
    $x = Read-Choice 'Как запитано СЕЙЧАС:' $script:PowerSources -AllowEmpty; if ($x) { $Power = $x }
    if ($Power -eq 'UPS') { $UpsInfo = Read-Text 'Какой UPS (модель, возраст батареи)' $d.'Если UPS — какой (модель, возраст батареи)' }
    $c = Read-Choice 'Критичность (1 — без него офис стоит, 2 — рабочее место, 3 — можно выключить):' @('1', '2', '3') -AllowEmpty
    if ($c) { $Criticality = [int]$c }
    $UpsGroup = Read-Text 'Группа UPS (например NET, WS-01)' $d.'Группа UPS'
    $Notes    = Read-Text 'Примечания' ''
}

$vals = @{
    'Помещение' = $Room; 'Место / стол' = $Desk; 'Сотрудник' = $Employee; 'Устройство' = $Device; 'Тип' = $Type
    'Производитель / модель' = $Model; 'Инв. № / S/N' = $Serial; 'IP' = $IP; 'MAC' = (Format-Mac $MAC)
    'Откуда Вт' = $WattSource; 'Питание сейчас' = $Power; 'Если UPS — какой (модель, возраст батареи)' = $UpsInfo
    'Группа UPS' = $UpsGroup; 'Примечания' = $Notes; 'Источник' = 'вручную'; 'Дата сбора' = (Get-InvNow)
}
if ($Watts) { $vals['Мощность, Вт'] = $Watts; if (-not $WattSource) { $vals['Откуда Вт'] = 'Табличка' } }
if ($Criticality) { $vals['Критичность (1-3)'] = $Criticality }

if ($found) {
    $vals['ID'] = $found.ID
    if (-not $vals['IP'])  { $vals['IP'] = $found.IP }
    if (-not $vals['MAC']) { $vals['MAC'] = $found.MAC }
    $vals['Hostname'] = $found.Hostname
    if ($Notes -and $found.'Примечания') { $vals['Примечания'] = "$($found.'Примечания'); $Notes" }
} else {
    $vals['ID'] = New-InvId
    if (-not $vals['Устройство']) { $vals['Устройство'] = $Type }
    if (-not $Watts -and $Type -and $script:TypicalWatts.ContainsKey($Type)) {
        $vals['Мощность, Вт'] = $script:TypicalWatts[$Type]; $vals['Откуда Вт'] = 'Типовая (из таблицы)'
    }
    if (-not $vals['Устройство']) { Write-Warning 'Не указано ни устройство, ни тип — нечего добавлять.'; return }
}

$row = New-InvRow $vals
$path = Get-InvManualPath
$all = @(Import-InvCsv $path | ForEach-Object { ConvertTo-InvRow $_ }) + $row
Export-InvCsv -Rows $all -Path $path

Write-Host "`nЗаписано в $path (всего ручных записей: $($all.Count))." -ForegroundColor Green
Write-Host 'Чтобы попало в общий реестр — запустите .\05_Merge-Inventory.ps1' -ForegroundColor DarkYellow
