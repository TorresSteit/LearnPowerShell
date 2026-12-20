<#
.SYNOPSIS
    Переносит реестр inventory_master.csv в копию шаблона «Ревизия_ПК_и_UPS.xlsx» (лист «Инвентаризация»),
    чтобы сразу заработали листы «Расчёт UPS» и «Сводка».

.DESCRIPTION
    Шаблон не меняется — создаётся новый файл output\Ревизия_ПК_и_UPS_<дата>.xlsx.
    Столбец P «Нужен UPS?» не трогается (там формула шаблона).
    Способ записи выбирается автоматически:
      1) модуль ImportExcel (Excel не нужен; ставится один раз: Install-Module ImportExcel -Scope CurrentUser)
         — дополнительно добавляет листы «Карточки ПК» и «Скан сети (сырые)»;
      2) установленный Microsoft Excel (COM) — только лист «Инвентаризация».

.PARAMETER Template
    Путь к шаблону (по умолчанию .\template\Ревизия_ПК_и_UPS.xlsx).
.PARAMETER Open
    Открыть получившийся файл.

.EXAMPLE
    .\06_Export-ToExcel.ps1 -Open
#>
[CmdletBinding()]
param(
    [string]$Template = (Join-Path $PSScriptRoot 'template\Ревизия_ПК_и_UPS.xlsx'),
    [switch]$Open
)

. "$PSScriptRoot\_Common.ps1"

$masterPath = Get-InvMasterPath
if (-not (Test-Path $masterPath)) { throw "Нет $masterPath — сначала запустите 05_Merge-Inventory.ps1" }
if (-not (Test-Path $Template))   { throw "Не найден шаблон: $Template" }

$rows = @(Import-InvCsv $masterPath | ForEach-Object { ConvertTo-InvRow $_ })
$out  = Get-InvOutputDir
$dest = Join-Path $out ("Ревизия_ПК_и_UPS_{0}.xlsx" -f (Get-InvStamp))
Copy-Item $Template $dest

$firstRow = 2; $templateLastRow = 201
$lastRow  = [math]::Max($templateLastRow, $firstRow + $rows.Count - 1)
if ($rows.Count -gt ($templateLastRow - 1)) {
    Write-Warning "Устройств $($rows.Count) — больше 200 строк шаблона. Строки допишутся, но формулы «Сводки» считают только до строки 201."
}
$numericCols = @(1, 11, 15)   # №, Мощность, Критичность — числом, чтобы работали СУММЕСЛИ
function Get-CellValue($row, [int]$col) {
    $v = [string]$row.($script:InvColumns[$col - 1])
    if ($v -eq '') { return $null }
    if ($col -in $numericCols) { $n = ConvertTo-Number $v; if ($null -ne $n) { return $n } }
    $v
}
function Get-UpsFormula([int]$r) {
    "IF(E$r=`"`",`"`",IF(M$r=`"UPS`",`"есть UPS`",IF(OR(F$r=`"Принтер лазерный`",F$r=`"Прочее (чайник, обогреватель)`"),`"НЕТ — только фильтр`",IF(O$r=3,`"не обязательно`",`"ДА`"))))"
}

$method = $null
if (Get-Module -ListAvailable -Name ImportExcel) {
    $method = 'ImportExcel'
    Import-Module ImportExcel
    $pkg = Open-ExcelPackage -Path $dest
    $ws  = $pkg.Workbook.Worksheets['Инвентаризация']
    for ($r = $firstRow; $r -le $lastRow; $r++) {
        $src = if ($r - $firstRow -lt $rows.Count) { $rows[$r - $firstRow] } else { $null }
        for ($c = 1; $c -le 18; $c++) {
            if ($c -eq 16) {
                if ($r -gt $templateLastRow) { $ws.Cells[$r, 16].Formula = Get-UpsFormula $r }
                continue
            }
            $ws.Cells[$r, $c].Value = if ($src) { Get-CellValue $src $c } else { $null }
        }
    }
    Close-ExcelPackage $pkg

    # доп. листы с подробностями
    $files = Get-ChildItem $out -Filter *.csv -File
    $det = @($files | Where-Object { $_.Name -like 'pc_details_*' -or $_.Name -like 'remote_details_*' } |
        Sort-Object LastWriteTime | ForEach-Object { Import-InvCsv $_.FullName })
    if ($det.Count) {
        # по одной (последней) карточке на ПК
        $det = @($det | Group-Object Hostname | ForEach-Object { $_.Group[-1] })
        $det | Export-Excel -Path $dest -WorksheetName 'Карточки ПК' -AutoSize -FreezeTopRow -BoldTopRow -AutoFilter -ClearSheet
    }
    $raw = $files | Where-Object { $_.Name -like 'network_raw_*' } | Sort-Object LastWriteTime | Select-Object -Last 1
    if ($raw) {
        Import-InvCsv $raw.FullName | Export-Excel -Path $dest -WorksheetName 'Скан сети (сырые)' -AutoSize -FreezeTopRow -BoldTopRow -AutoFilter -ClearSheet
    }
}
else {
    try { $xl = New-Object -ComObject Excel.Application -ErrorAction Stop } catch { $xl = $null }
    if (-not $xl) {
        Remove-Item $dest
        throw "Нет ни модуля ImportExcel, ни Microsoft Excel. Установите модуль: Install-Module ImportExcel -Scope CurrentUser  (или просто откройте $masterPath в Excel и скопируйте строки в шаблон)."
    }
    $method = 'Excel COM'
    try {
        $xl.Visible = $false; $xl.DisplayAlerts = $false
        $wb = $xl.Workbooks.Open($dest)
        $ws = $wb.Worksheets.Item('Инвентаризация')
        [void]$ws.Range("A${firstRow}:O$templateLastRow").ClearContents()
        [void]$ws.Range("Q${firstRow}:R$templateLastRow").ClearContents()
        if ($rows.Count) {
            $a1 = New-Object 'object[,]' $rows.Count, 15
            $a2 = New-Object 'object[,]' $rows.Count, 2
            for ($i = 0; $i -lt $rows.Count; $i++) {
                for ($c = 1; $c -le 15; $c++) { $a1[$i, ($c - 1)] = Get-CellValue $rows[$i] $c }
                $a2[$i, 0] = Get-CellValue $rows[$i] 17
                $a2[$i, 1] = Get-CellValue $rows[$i] 18
            }
            $ws.Range("A$firstRow").Resize($rows.Count, 15).Value2 = $a1
            $ws.Range("Q$firstRow").Resize($rows.Count, 2).Value2 = $a2
            for ($r = $templateLastRow + 1; $r -le $firstRow + $rows.Count - 1; $r++) { $ws.Cells.Item($r, 16).Formula = '=' + (Get-UpsFormula $r) }
        }
        $wb.Save(); $wb.Close($false)
    } finally {
        $xl.Quit()
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($xl)
    }
}

Write-Host "Готово ($method): $dest" -ForegroundColor Green
Write-Host 'Дальше: лист «Инвентаризация» — дозаполнить «Группа UPS»; лист «Расчёт UPS» — вписать группы и время работы.' -ForegroundColor DarkYellow
if ($Open) { Invoke-Item $dest }
