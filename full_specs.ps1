<#
.SYNOPSIS
    Полная карточка ПК: модель и серийный номер, ОС, аптайм, CPU, память по слотам, диски (SSD/HDD,
    здоровье), видео, мониторы, сеть, батарея. Можно на другом ПК и сохранить в файл.

.DESCRIPTION
    Всё берётся из WMI (Get-CimInstance Win32_*). Через CimSession один и тот же код работает
    и для этого ПК, и для удалённого.
    Для учёта всех ПК в Excel используй 08_inventory.

.PARAMETER ComputerName
    Удалённый ПК (нужен WinRM и права админа на нём).

.PARAMETER SaveTo
    Сохранить карточку в текстовый файл (папка или полный путь).

.EXAMPLE
    .\full_specs.ps1
.EXAMPLE
    .\full_specs.ps1 -ComputerName PC-01 -SaveTo "$env:USERPROFILE\Desktop"

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\full_specs.ps1
        .\full_specs.ps1 -SaveTo "$env:USERPROFILE\Desktop"
        .\full_specs.ps1 -ComputerName PC-01

    Права админа: не нужны локально.
#>
param(
    [string]$ComputerName = $env:COMPUTERNAME,
    [string]$SaveTo
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

$session = if ($ComputerName -ne $env:COMPUTERNAME) { New-CimSession -ComputerName $ComputerName } else { New-CimSession }
function Q($class, $filter) { if ($filter) { Get-CimInstance -CimSession $session -ClassName $class -Filter $filter } else { Get-CimInstance -CimSession $session -ClassName $class } }

$lines = New-Object System.Collections.Generic.List[string]       # то же самое пишем и в файл
function Out-Section($t) { Write-Section $t; $lines.Add(''); $lines.Add("== $t ==") }
function Out-Field($name, $value, $color = 'White') {
    Write-Host ('  {0,-20}' -f $name) -ForegroundColor DarkGray -NoNewline; Write-Host $value -ForegroundColor $color
    $lines.Add(('{0,-20}{1}' -f $name, $value))
}

$cs = Q Win32_ComputerSystem; $os = Q Win32_OperatingSystem; $bios = Q Win32_BIOS
Write-Banner 'PC SPECS' "$($cs.Manufacturer) $($cs.Model) · $ComputerName"

Out-Section 'Компьютер'
Out-Field 'Имя' $cs.Name 'Cyan'
Out-Field 'Производитель' $cs.Manufacturer
Out-Field 'Модель' $cs.Model
Out-Field 'Серийный номер' $bios.SerialNumber 'Yellow'                 # у Dell это Service Tag
Out-Field 'Домен / группа' $(if ($cs.PartOfDomain) { $cs.Domain } else { "$($cs.Workgroup) (рабочая группа)" })
Out-Field 'Пользователь' $cs.UserName

Out-Section 'Система'
$up = (Get-Date) - $os.LastBootUpTime
Out-Field 'ОС' "$($os.Caption) ($($os.OSArchitecture))"
Out-Field 'Версия / сборка' "$($os.Version) / $($os.BuildNumber)"
Out-Field 'Установлена' ('{0:dd.MM.yyyy}' -f $os.InstallDate)
Out-Field 'Аптайм' ('{0} дн. {1} ч.' -f [int][math]::Floor($up.TotalDays), $up.Hours) $(if ($up.TotalDays -gt 30) { 'Yellow' } else { 'White' })
Out-Field 'BIOS' ("{0} {1} ({2:dd.MM.yyyy})" -f $bios.Manufacturer, $bios.SMBIOSBIOSVersion, $bios.ReleaseDate)

Out-Section 'Процессор'
foreach ($c in (Q Win32_Processor)) {
    Out-Field 'Модель' $c.Name.Trim()
    Out-Field 'Ядра / потоки' "$($c.NumberOfCores) / $($c.NumberOfLogicalProcessors)"
    Out-Field 'Частота' ('{0:N2} ГГц' -f ($c.MaxClockSpeed / 1000))       # МГц → ГГц
}

Out-Section 'Память'
$mods = @(Q Win32_PhysicalMemory)
$slots = (Q Win32_PhysicalMemoryArray | Measure-Object MemoryDevices -Sum).Sum
Out-Field 'Всего' ("{0} ({1} из {2} слотов занято)" -f (Format-Bytes $cs.TotalPhysicalMemory), $mods.Count, $slots) $(if ($cs.TotalPhysicalMemory -lt 8.5GB) { 'Yellow' } else { 'White' })
foreach ($m in $mods) {
    Out-Field "  $($m.DeviceLocator)" ("{0} · {1} МГц · {2} {3}" -f (Format-Bytes $m.Capacity), $m.Speed, "$($m.Manufacturer)".Trim(), "$($m.PartNumber)".Trim()) 'Gray'
}

Out-Section 'Диски'
try {
    $pd = Get-PhysicalDisk -CimSession $session -ErrorAction Stop
    foreach ($d in $pd) {
        $hc = if ($d.HealthStatus -eq 'Healthy') { 'Green' } else { 'Red' }
        Out-Field "$($d.MediaType) $($d.BusType)" ("{0} · {1} · {2}" -f $d.FriendlyName, (Format-Bytes $d.Size), $d.HealthStatus) $hc
    }
} catch {
    foreach ($d in (Q Win32_DiskDrive)) { Out-Field $d.InterfaceType ("{0} · {1}" -f $d.Model, (Format-Bytes $d.Size)) }
}
foreach ($v in (Q Win32_LogicalDisk 'DriveType=3')) {
    $pct = [math]::Round($v.FreeSpace / $v.Size * 100)
    Out-Field "  Том $($v.DeviceID)" ("{0} свободно из {1} ({2}%)" -f (Format-Bytes $v.FreeSpace), (Format-Bytes $v.Size), $pct) $(if ($pct -lt 15) { 'Yellow' } else { 'Gray' })
}

Out-Section 'Видео и мониторы'
foreach ($g in (Q Win32_VideoController)) { Out-Field 'Видеокарта' "$($g.Name) · драйвер $($g.DriverVersion)" }
try {
    # Мониторы: имя и серийник хранятся как массив кодов символов — превращаем в строку
    $dec = { param($a) -join ($a | Where-Object { $_ -ne 0 } | ForEach-Object { [char]$_ }) }
    foreach ($mon in (Get-CimInstance -CimSession $session -Namespace root/wmi -ClassName WmiMonitorID -ErrorAction Stop)) {
        Out-Field 'Монитор' ("{0} {1} · S/N {2}" -f (& $dec $mon.ManufacturerName), (& $dec $mon.UserFriendlyName), (& $dec $mon.SerialNumberID))
    }
} catch { }

Out-Section 'Сеть'
foreach ($n in (Q Win32_NetworkAdapterConfiguration 'IPEnabled=TRUE')) {
    $ips = ($n.IPAddress | Where-Object { $_ -match '\.' }) -join ', '          # только IPv4 (в них есть точка)
    $label = $n.Description.Substring(0, [math]::Min(19, $n.Description.Length))
    Out-Field $label ("{0} · MAC {1}" -f $ips, $n.MACAddress)
}

$bat = Q Win32_Battery
if ($bat) {
    Out-Section 'Батарея'
    Out-Field 'Заряд' "$($bat.EstimatedChargeRemaining)%"
    Out-Field 'Износ' 'подробно: .\12_hardware\Get-BatteryHealth.ps1'
}

Remove-CimSession $session

if ($SaveTo) {
    $file = if (Test-Path $SaveTo -PathType Container) { Join-Path $SaveTo "specs_$ComputerName.txt" } else { $SaveTo }
    $lines | Out-File $file -Encoding utf8
    Write-Host ''
    Write-Status OK "Сохранено: $file"
}
