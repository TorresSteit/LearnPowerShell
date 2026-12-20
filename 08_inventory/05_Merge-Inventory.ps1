<#
.SYNOPSIS
    Сводит все результаты в один реестр output\inventory_master.csv:
    скан сети + карточки ПК (локальные/удалённые/с флешки) + ручные записи.

.DESCRIPTION
    Одно устройство = одна строка. Совпадения ищутся по ID, MAC, S/N, имени ПК, IP.
    Приоритеты:
      - ручные данные (04_Add-Device.ps1 и правки в самом master-файле) не перетираются автосбором;
      - данные с самого ПК (01/02) точнее скана сети и обновляют модель, S/N, IP, MAC;
      - скан сети только дополняет пустые поля и обновляет IP/имя.
    Мощность «Табличка»/«Замер ваттметром» никогда не заменяется типовой.
    Перед перезаписью старый master копируется в output\backup\.

.PARAMETER ExtraPath
    Дополнительные папки с CSV (например флешка, куда собирали 01_Get-LocalPCInventory.ps1 -OutDir E:\audit).
.PARAMETER AllScans
    Брать все сканы сети, а не только последний.
.PARAMETER IncludeRandomMac
    Не отбрасывать устройства со случайным MAC (телефоны/ноутбуки по Wi-Fi).

.EXAMPLE
    .\05_Merge-Inventory.ps1
.EXAMPLE
    .\05_Merge-Inventory.ps1 -ExtraPath E:\audit
#>
[CmdletBinding()]
param(
    [string[]]$ExtraPath,
    [switch]$AllScans,
    [switch]$IncludeRandomMac
)

. "$PSScriptRoot\_Common.ps1"

$out = Get-InvOutputDir
$masterPath = Get-InvMasterPath

# ---------- источники ----------
$dirs = @($out) + @($ExtraPath | Where-Object { $_ -and (Test-Path $_) })
$files = foreach ($d in $dirs) { Get-ChildItem -Path $d -Filter *.csv -File -ErrorAction SilentlyContinue }

$scanFiles = @($files | Where-Object { $_.Name -like 'network_scan_*' } | Sort-Object LastWriteTime)
if (-not $AllScans -and $scanFiles.Count -gt 1) { $scanFiles = @($scanFiles[-1]) }
$pcFiles = @($files | Where-Object {
    ($_.Name -like 'pc_*' -and $_.Name -notlike 'pc_details_*') -or
    ($_.Name -like 'remote_*' -and $_.Name -notlike 'remote_details_*' -and $_.Name -notlike 'remote_errors_*')
} | Sort-Object LastWriteTime)

# ---------- база ----------
$list = New-Object System.Collections.Generic.List[object]
foreach ($r in (Import-InvCsv $masterPath)) {
    $row = ConvertTo-InvRow $r
    if (-not $row.ID) { $row.ID = New-InvId }
    $list.Add($row)
}
$startCount = $list.Count

function Get-ShortName([string]$n) { if ($n) { ($n -split '\.')[0].ToUpper() } else { '' } }

function Find-Row {
    param($r)
    $isMon = ($r.'Тип' -eq 'Монитор')
    if ($r.ID) { $x = $list | Where-Object { $_.ID -eq $r.ID } | Select-Object -First 1; if ($x) { return $x } }
    if ($r.MAC) { $x = $list | Where-Object { $_.MAC -eq $r.MAC } | Select-Object -First 1; if ($x) { return $x } }
    if ($r.'Инв. № / S/N') {
        $x = $list | Where-Object { $_.'Инв. № / S/N' -eq $r.'Инв. № / S/N' -and (($_.'Тип' -eq 'Монитор') -eq $isMon) } | Select-Object -First 1
        if ($x) { return $x }
    }
    if ($isMon) { return $null }
    $sn = Get-ShortName $r.Hostname
    if ($sn) {
        $x = $list | Where-Object { $_.'Тип' -ne 'Монитор' -and (Get-ShortName $_.Hostname) -eq $sn } | Select-Object -First 1
        if ($x) { return $x }
    }
    if ($r.IP) {
        $x = $list | Where-Object { $_.'Тип' -ne 'Монитор' -and $_.IP -eq $r.IP -and (-not $_.MAC -or -not $r.MAC) } | Select-Object -First 1
        if ($x) { return $x }
    }
    $null
}

$alwaysUpdate = @('IP', 'Hostname', 'Дата сбора')
$pcOverwrite  = @('Тип', 'Производитель / модель', 'Инв. № / S/N', 'MAC')

function Merge-Row {
    param($Target, $Src, [ValidateSet('scan', 'pc', 'manual')] [string]$Kind)
    foreach ($c in $script:InvColumns) {
        if ($c -in @('№', 'Нужен UPS?', 'ID')) { continue }
        $v = [string]$Src.$c
        if ($v -eq '') { continue }
        $cur = [string]$Target.$c

        if ($c -eq 'Источник') {
            $parts = @($cur -split '; ' | Where-Object { $_ })
            if ($parts -notcontains $v) { $Target.$c = (@($parts) + $v) -join '; ' }
            continue
        }
        if ($Kind -eq 'manual') { $Target.$c = $v; continue }

        if ($c -in @('Мощность, Вт', 'Откуда Вт')) {
            $measured = $Target.'Откуда Вт' -in @('Табличка', 'Замер ваттметром')
            if (-not $measured -and ($Kind -eq 'pc' -or $cur -eq '' -or $Target.'Откуда Вт' -eq '')) { $Target.$c = $v }
            continue
        }
        if ($c -in $alwaysUpdate) { $Target.$c = $v; continue }
        if ($Kind -eq 'pc' -and $c -in $pcOverwrite) { $Target.$c = $v; continue }
        if ($Kind -eq 'pc' -and $c -eq 'Устройство' -and $cur -in $script:DeviceTypes) { $Target.$c = $v; continue }
        if ($cur -eq '') { $Target.$c = $v }
    }
}

function Add-Source {
    param($Rows, [string]$Kind)
    $added = 0; $merged = 0
    foreach ($r in $Rows) {
        $r = ConvertTo-InvRow $r
        if ($r.MAC) { $r.MAC = Format-Mac $r.MAC }
        if ($Kind -eq 'scan' -and -not $IncludeRandomMac -and $r.MAC -and (Test-RandomMac $r.MAC) -and $r.IP -ne '') {
            if (-not (Find-Row $r)) { continue }   # телефоны со случайным MAC пропускаем, если их ещё нет в реестре
        }
        $t = Find-Row $r
        if ($t) { Merge-Row -Target $t -Src $r -Kind $Kind; $merged++ }
        else {
            if (-not $r.ID) { $r.ID = New-InvId }
            $list.Add($r); $added++
        }
    }
    [pscustomobject]@{ Added = $added; Merged = $merged }
}

foreach ($f in $scanFiles) {
    $s = Add-Source -Rows (Import-InvCsv $f.FullName) -Kind scan
    Write-Host ("скан сети  {0,-45} +{1} новых, {2} обновлено" -f $f.Name, $s.Added, $s.Merged)
}
foreach ($f in $pcFiles) {
    $s = Add-Source -Rows (Import-InvCsv $f.FullName) -Kind pc
    Write-Host ("ПК         {0,-45} +{1} новых, {2} обновлено" -f $f.Name, $s.Added, $s.Merged)
}
$manualPath = Get-InvManualPath
if (Test-Path $manualPath) {
    $s = Add-Source -Rows (Import-InvCsv $manualPath) -Kind manual
    Write-Host ("вручную    {0,-45} +{1} новых, {2} обновлено" -f (Split-Path $manualPath -Leaf), $s.Added, $s.Merged)
}

# ---------- итог ----------
$sorted = @($list | Sort-Object @{ e = { if ($_.'Помещение') { 0 } else { 1 } } }, 'Помещение', 'Место / стол',
    @{ e = { [array]::IndexOf($script:DeviceTypes, $_.'Тип') } }, 'IP')
$n = 0
foreach ($r in $sorted) { $n++; $r.'№' = $n; $r.'Нужен UPS?' = Get-UpsNeed $r }

if (Test-Path $masterPath) {
    $bk = Join-Path $out 'backup'
    if (-not (Test-Path $bk)) { New-Item -ItemType Directory -Path $bk | Out-Null }
    Copy-Item $masterPath (Join-Path $bk "inventory_master_$(Get-InvStamp).csv")
}
Export-InvCsv -Rows $sorted -Path $masterPath

$noRoom  = @($sorted | Where-Object { -not $_.'Помещение' }).Count
$noPower = @($sorted | Where-Object { -not $_.'Питание сейчас' }).Count
Write-Host "`nРеестр: $masterPath" -ForegroundColor Green
Write-Host "Устройств: $($sorted.Count) (было $startCount)"
Write-Host "Без помещения: $noRoom; не указано, чем запитано: $noPower — дозаполните при обходе (04_Add-Device.ps1 или прямо в CSV)." -ForegroundColor DarkYellow
$sorted | Group-Object { $_.'Нужен UPS?' } | Sort-Object Name | Format-Table @{ n = 'Нужен UPS?'; e = { if ($_.Name) { $_.Name } else { '(пусто)' } } }, Count -AutoSize
