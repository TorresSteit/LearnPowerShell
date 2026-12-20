<#
.SYNOPSIS
    Собирает характеристики ЭТОГО компьютера: модель, S/N, CPU, RAM, диски, видео, мониторы, ОС, IP/MAC,
    признаки UPS по USB и оценку потребляемой мощности.

.DESCRIPTION
    Только чтение (CIM/WMI). Права администратора не обязательны.
    Результат в папке output\:
      pc_<ИМЯ>_<дата>.csv          — строки для инвентаря (ПК + внешние мониторы), колонки как в шаблоне Excel
      pc_details_<ИМЯ>_<дата>.csv  — подробная карточка ПК (одна строка, все характеристики)

.PARAMETER Room
    Помещение (необязательно) — сразу подставится в строки.
.PARAMETER Desk
    Место / стол (необязательно).
.PARAMETER OutDir
    Куда сохранить (по умолчанию .\output). Удобно указать флешку, если запускаете на чужих ПК.

.EXAMPLE
    .\01_Get-LocalPCInventory.ps1
.EXAMPLE
    .\01_Get-LocalPCInventory.ps1 -Room 'Офис 1' -Desk 'Стол 3' -OutDir E:\audit
#>
[CmdletBinding()]
param(
    [string]$Room,
    [string]$Desk,
    [string]$OutDir
)

. "$PSScriptRoot\_Common.ps1"

if (-not $OutDir) { $OutDir = Get-InvOutputDir }
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }

Write-Host "Собираю данные о $env:COMPUTERNAME ..." -ForegroundColor Cyan
$inv = Get-PCInventory -Source 'локальный сбор'

foreach ($r in $inv.Rows) {
    if ($Room) { $r.'Помещение' = $Room }
    if ($Desk) { $r.'Место / стол' = $Desk }
}

$name  = $inv.Details.Hostname
$stamp = Get-InvStamp
$rowsPath    = Join-Path $OutDir "pc_${name}_$stamp.csv"
$detailsPath = Join-Path $OutDir "pc_details_${name}_$stamp.csv"

Export-InvCsv -Rows $inv.Rows -Path $rowsPath
Export-InvCsv -Rows $inv.Details -Path $detailsPath

$inv.Details | Format-List
Write-Host "Строк инвентаря: $(@($inv.Rows).Count) (ПК + внешние мониторы)" -ForegroundColor Green
Write-Host "  $rowsPath"
Write-Host "  $detailsPath"
if ($inv.Details.'UPS (подсказка)') { Write-Host $inv.Details.'UPS (подсказка)' -ForegroundColor Yellow }
