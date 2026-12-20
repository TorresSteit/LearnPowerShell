<#
.SYNOPSIS
    Полный цикл одной командой: этот ПК → скан сети → удалённые ПК (если есть computers.txt) → сведение → отчёт → Excel.

.EXAMPLE
    .\00_Run-Audit.ps1
.EXAMPLE
    .\00_Run-Audit.ps1 -Credential (Get-Credential) -SkipExcel
#>
[CmdletBinding()]
param(
    [pscredential]$Credential,
    [string]$Subnet,
    [switch]$SkipRemote,
    [switch]$SkipExcel
)

$ErrorActionPreference = 'Continue'
. "$PSScriptRoot\_Common.ps1"
$sw = [Diagnostics.Stopwatch]::StartNew()

Write-Host "`n### 1/5 Этот ПК" -ForegroundColor Magenta
& "$PSScriptRoot\01_Get-LocalPCInventory.ps1" | Out-Null

Write-Host "`n### 2/5 Скан сети" -ForegroundColor Magenta
$scanArgs = @{}
if ($Subnet) { $scanArgs.Subnet = $Subnet }
if (-not (Test-Path (Join-Path (Get-InvDataDir) 'oui.csv'))) { $scanArgs.UpdateOui = $true }
& "$PSScriptRoot\03_Scan-Network.ps1" @scanArgs

Write-Host "`n### 3/5 Удалённые ПК" -ForegroundColor Magenta
if (-not $SkipRemote -and (Test-Path (Join-Path $PSScriptRoot 'computers.txt'))) {
    $rArgs = @{}
    if ($Credential) { $rArgs.Credential = $Credential }
    & "$PSScriptRoot\02_Get-RemotePCInventory.ps1" @rArgs
} else { Write-Host 'пропущено (нет computers.txt или -SkipRemote)' }

Write-Host "`n### 4/5 Сведение в реестр" -ForegroundColor Magenta
& "$PSScriptRoot\05_Merge-Inventory.ps1"

Write-Host "`n### 5/5 Отчёт по UPS" -ForegroundColor Magenta
& "$PSScriptRoot\07_Show-UpsReport.ps1"

if (-not $SkipExcel) {
    try { & "$PSScriptRoot\06_Export-ToExcel.ps1" } catch { Write-Warning $_.Exception.Message }
}
Write-Host "`nВсё за $([math]::Round($sw.Elapsed.TotalSeconds)) c. Результаты: $(Get-InvOutputDir)" -ForegroundColor Green
