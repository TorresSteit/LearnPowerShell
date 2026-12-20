<#
.SYNOPSIS
    Сколько мусора на ПК: TEMP пользователя и Windows, кэш обновлений, корзина, дампы, кэш браузеров.
    С -Clean — чистит (временные файлы старше суток), с -WhatIf — только показывает, что удалит.

.DESCRIPTION
    По умолчанию НИЧЕГО не удаляет, только считает.
    -Clean удаляет только файлы старше 1 дня: свежие могут быть заняты работающими программами.
    Кэш браузеров не чистится (там сессии и логины) — только показывается.

.EXAMPLE
    .\04_maintenance\02_cleanup.ps1                 # только посчитать
.EXAMPLE
    .\04_maintenance\02_cleanup.ps1 -Clean -WhatIf  # показать, что будет удалено
.EXAMPLE
    .\04_maintenance\02_cleanup.ps1 -Clean          # почистить (спросит подтверждение)

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\04_maintenance\02_cleanup.ps1
        .\04_maintenance\02_cleanup.ps1 -Clean -WhatIf
        .\04_maintenance\02_cleanup.ps1 -Clean

    Права админа: для Windows\Temp и кэша обновлений — НУЖНЫ.
    Встроенная очистка Windows:  cleanmgr /sageset:1   затем   cleanmgr /sagerun:1
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [switch]$Clean,
    [int]$OlderThanDays = 1
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'CLEANUP' $(if ($Clean) { "Очистка · файлы старше $OlderThanDays дн." } else { 'Только подсчёт (ничего не удаляется)' })
$isAdmin = Assert-Admin

# Что считаем. CanClean — можно ли чистить этим скриптом
$targets = @(
    @{ Name = 'TEMP пользователя';        Path = $env:TEMP;                                              CanClean = $true }
    @{ Name = 'TEMP Windows';             Path = "$env:windir\Temp";                                     CanClean = $true }
    @{ Name = 'Кэш Windows Update';       Path = "$env:windir\SoftwareDistribution\Download";            CanClean = $true }
    @{ Name = 'Дампы памяти';             Path = "$env:LOCALAPPDATA\CrashDumps";                         CanClean = $true }
    @{ Name = 'Отчёты об ошибках (WER)';  Path = "$env:ProgramData\Microsoft\Windows\WER\ReportArchive"; CanClean = $true }
    @{ Name = 'Кэш Chrome';               Path = "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Cache"; CanClean = $false }
    @{ Name = 'Кэш Edge';                 Path = "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Cache"; CanClean = $false }
)

$cutoff = (Get-Date).AddDays(-$OlderThanDays)
$sumAll = 0; $sumFreed = 0
Write-Host ''
foreach ($t in $targets) {
    if (-not (Test-Path $t.Path)) { continue }
    $files = @(Get-ChildItem $t.Path -Recurse -File -Force -ErrorAction SilentlyContinue)
    $size = ($files | Measure-Object Length -Sum).Sum
    if (-not $size) { $size = 0 }
    $sumAll += $size
    $color = if ($size -ge 1GB) { 'Red' } elseif ($size -ge 200MB) { 'Yellow' } else { 'Green' }
    Write-Host ('  {0,-26}' -f $t.Name) -NoNewline
    Write-Host ('{0,10}' -f (Format-Bytes $size)) -ForegroundColor $color -NoNewline
    Write-Host ('  {0}' -f $t.Path) -ForegroundColor DarkGray

    if ($Clean -and $t.CanClean -and $PSCmdlet.ShouldProcess("$($t.Name): $($files.Count) файлов", 'Удалить файлы старше суток')) {
        foreach ($f in ($files | Where-Object LastWriteTime -lt $cutoff)) {
            try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop -WhatIf:$false -Confirm:$false; $sumFreed += $f.Length } catch { }   # занятые файлы просто пропускаем
        }
    }
}

# Корзина — через COM-объект оболочки Windows
try {
    $bin = (New-Object -ComObject Shell.Application).NameSpace(10)       # 10 = Корзина
    $binSize = ($bin.Items() | ForEach-Object { $_.Size } | Measure-Object -Sum).Sum
    if (-not $binSize) { $binSize = 0 }
    $sumAll += $binSize
    Write-Host ('  {0,-26}{1,10}  {2}' -f 'Корзина', (Format-Bytes $binSize), 'очистить: Clear-RecycleBin -Force') -ForegroundColor Gray
} catch { }

Write-Host ''
Write-Status INFO "Найдено мусора: $(Format-Bytes $sumAll)"
if ($Clean -and -not $WhatIfPreference) { Write-Status OK "Освобождено: $(Format-Bytes $sumFreed)" }
elseif (-not $Clean) { Write-Host '  Почистить: .\04_maintenance\02_cleanup.ps1 -Clean -WhatIf   (сначала посмотреть)' -ForegroundColor DarkGray }
if (-not $isAdmin) { Write-Host '  Без админа часть папок не читается — цифры занижены.' -ForegroundColor DarkGray }
