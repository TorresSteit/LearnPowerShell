<#
.SYNOPSIS
    Диски: размер, свободное место, полоска заполнения с цветом, тип (SSD/HDD). Можно на другом ПК.

.DESCRIPTION
    Get-CimInstance читает данные из WMI (встроенная база сведений о системе Windows).
    DriveType=3 — только локальные жёсткие диски (без флешек, CD и сетевых дисков).
    Зелёный — больше 25% свободно, жёлтый — меньше 25%, красный — меньше 10%.

.PARAMETER ComputerName
    Проверить другой ПК (нужен WinRM и права админа на нём).

.EXAMPLE
    .\02_system\01_disk.ps1
.EXAMPLE
    .\02_system\01_disk.ps1 -ComputerName PC-01

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\02_system\01_disk.ps1
        .\02_system\01_disk.ps1 -ComputerName PC-01

    Права админа: не нужны (для другого ПК — нужны на нём).
    Полная проверка с порогами: .\09_healthcheck\Invoke-HealthCheck.ps1
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# СКОЛЬКО СВОБОДНОГО МЕСТА — НОРМА
#   25%+ свободно — отлично
#   10–25%        — пора чистить
#   < 10%         — Windows не сможет поставить обновления, тормоза
#   < 5 ГБ на C:  — критично: могут не запуститься программы, повредиться профиль
#   SSD желательно не заполнять больше чем на 80–85% — медленнее работает и быстрее изнашивается.
#   ГДЕ ОБЫЧНО МЕСТО: Загрузки, Рабочий стол, кэш Teams/Outlook (.ost), C:\Windows\SoftwareDistribution, старые точки восстановления.
# ═══════════════════════════════════════════════════════════════════════════
param([string]$ComputerName = $env:COMPUTERNAME)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'DISKS' "Место на дисках · $ComputerName"

$cim = @{}
if ($ComputerName -ne $env:COMPUTERNAME) { $cim.ComputerName = $ComputerName }

# Логические диски (C:, D:) — для места
$volumes = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" @cim

# Физические диски — чтобы узнать SSD или HDD (только локально, Get-PhysicalDisk не умеет -ComputerName)
$media = ''
if (-not $cim.ComputerName) {
    $media = (Get-PhysicalDisk | ForEach-Object { "$($_.FriendlyName) [$($_.MediaType)]" }) -join ', '
}

Write-Host ''
foreach ($v in $volumes) {
    $pctFree = [math]::Round($v.FreeSpace / $v.Size * 100)
    $pctUsed = 100 - $pctFree
    $color = if ($pctFree -lt 10) { 'Red' } elseif ($pctFree -lt 25) { 'Yellow' } else { 'Green' }
    $filled = [math]::Round($pctUsed / 100 * 30)                       # полоска из 30 символов
    $bar = ('█' * $filled) + ('░' * (30 - $filled))

    Write-Host ('  {0} ' -f $v.DeviceID) -ForegroundColor White -NoNewline
    Write-Host ('{0,-12}' -f $(if ($v.VolumeName) { $v.VolumeName } else { '' })) -ForegroundColor DarkGray -NoNewline
    Write-Host $bar -ForegroundColor $color -NoNewline
    Write-Host ('  {0,3}% свободно  ' -f $pctFree) -ForegroundColor $color -NoNewline
    Write-Host ('{0} из {1}' -f (Format-Bytes $v.FreeSpace), (Format-Bytes $v.Size)) -ForegroundColor Gray
}
if ($media) { Write-Host "`n  Физические диски: $media" -ForegroundColor DarkGray }

if ($volumes | Where-Object { $_.FreeSpace / $_.Size -lt 0.10 }) {
    Write-Host ''
    Write-Host '  ➜ Мало места. Что занимает: .\04_maintenance\01_bigfiles.ps1   Очистка: cleanmgr' -ForegroundColor DarkYellow
}
