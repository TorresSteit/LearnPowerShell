<#
.SYNOPSIS
    Какие USB-флешки и диски подключались к этому ПК: модель, серийный номер, когда первый/последний раз.
    Плюс сейчас подключённые USB-устройства.

.DESCRIPTION
    ОТКУДА ДАННЫЕ
      1. Реестр HKLM\SYSTEM\CurrentControlSet\Enum\USBSTOR — Windows запоминает КАЖДЫЙ накопитель,
         который хоть раз подключали (модель + серийный номер). Хранится годами.
      2. Свойства устройства (Get-PnpDeviceProperty): дата первой установки, последнего подключения и отключения.
      3. Журнал Kernel-PnP/Configuration (400/410) — установка драйвера для нового устройства.

    ЗАЧЕМ АДМИНУ
      • Утечка данных: «кто-то скопировал базу клиентов на флешку».
      • Заражение: вирус пришёл с флешки — когда она была вставлена.
      • Политика: запрещены ли флешки (GPO → Removable Storage Access).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\05_Get-UsbHistory.ps1

    Права админа: желательно.
    Запретить флешки на ПК (осторожно, проверь, что нет USB-ключей/лицензий!):
        GPO: Конфигурация компьютера → Адм. шаблоны → Система → Доступ к съёмным запоминающим устройствам
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   Обычно у офисного ПК: 0–5 флешек за всё время. У ПК админа/техника — десятки (нормально).
#   ⚠ Флешка подключалась в нерабочее время или в день увольнения сотрудника — повод выяснить.
#   ⚠ Серийный номер с & во втором символе (например 7&2a…) — у устройства НЕТ своего серийника,
#     Windows сгенерировал его сам; такие флешки нельзя надёжно отследить.
#   Серийный номер можно сравнить с флешкой на руках: Get-Disk | Select FriendlyName, SerialNumber
# ═══════════════════════════════════════════════════════════════════════════════
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'USB HISTORY' "Флешки и USB-диски · $env:COMPUTERNAME"
Assert-Admin | Out-Null

# Ключи свойств устройства (DEVPKEY) — даты хранятся в свойствах PnP
$keys = @{
    Install = 'DEVPKEY_Device_FirstInstallDate'
    Arrival = 'DEVPKEY_Device_LastArrivalDate'
    Removal = 'DEVPKEY_Device_LastRemovalDate'
}

Write-Section 'Все накопители, которые когда-либо подключались (USBSTOR)'
$root = 'HKLM:\SYSTEM\CurrentControlSet\Enum\USBSTOR'
$list = @()
foreach ($model in (Get-ChildItem $root -ErrorAction SilentlyContinue)) {
    foreach ($inst in (Get-ChildItem $model.PSPath -ErrorAction SilentlyContinue)) {
        $props = Get-ItemProperty $inst.PSPath -ErrorAction SilentlyContinue
        $serial = $inst.PSChildName -replace '&\d$', ''
        $instanceId = "USBSTOR\$($model.PSChildName)\$($inst.PSChildName)"
        $dates = @{}
        foreach ($k in $keys.GetEnumerator()) {
            try { $dates[$k.Key] = (Get-PnpDeviceProperty -InstanceId $instanceId -KeyName $k.Value -ErrorAction Stop).Data } catch { $dates[$k.Key] = $null }
        }
        $list += [pscustomobject]@{
            Name    = $(if ($props.FriendlyName) { $props.FriendlyName } else { $model.PSChildName })
            Serial  = $serial
            NoOwnSN = $serial -match '^.&'
            First   = $dates.Install
            Last    = $dates.Arrival
            Removed = $dates.Removal
        }
    }
}
foreach ($u in ($list | Sort-Object Last -Descending)) {
    $recent = $u.Last -and $u.Last -gt (Get-Date).AddDays(-7)
    $odd = $u.Last -and ($u.Last.Hour -lt 7 -or $u.Last.Hour -ge 21 -or $u.Last.DayOfWeek -in 'Saturday', 'Sunday')
    Write-Host ''
    Write-Host '  💾 ' -NoNewline
    Write-Host $u.Name -ForegroundColor $(if ($odd) { 'Yellow' } elseif ($recent) { 'Cyan' } else { 'White' })
    Write-Host ('      S/N {0}{1}' -f $u.Serial, $(if ($u.NoOwnSN) { '  (собственного серийника нет)' })) -ForegroundColor DarkGray
    Write-Host ('      впервые: {0}   последний раз: {1}   отключена: {2}' -f `
        $(if ($u.First) { '{0:dd.MM.yyyy HH:mm}' -f $u.First } else { '?' }),
        $(if ($u.Last) { '{0:dd.MM.yyyy HH:mm}' -f $u.Last } else { '?' }),
        $(if ($u.Removed) { '{0:dd.MM.yyyy HH:mm}' -f $u.Removed } else { '?' })) -ForegroundColor $(if ($odd) { 'Yellow' } else { 'Gray' })
}
if (-not $list) { Write-Status OK 'Ни одной USB-флешки не подключалось' }

Write-Section 'Сейчас подключено по USB'
Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
    Where-Object { $_.InstanceId -match '^USB(STOR)?\\' -and $_.Class -in 'DiskDrive', 'WPD', 'USB', 'HIDClass', 'Image', 'Camera', 'Keyboard', 'Mouse', 'Media', 'Bluetooth', 'Net' -and $_.FriendlyName -notmatch 'Root Hub|Hub|Корневой|Составное|Composite|Host Controller' } |
    Sort-Object Class | ForEach-Object {
        Write-Host ('  {0,-12} {1}' -f $_.Class, $_.FriendlyName) -ForegroundColor $(if ($_.Class -in 'DiskDrive', 'WPD') { 'Cyan' } else { 'Gray' })
    }

Write-Host ''
Write-Status INFO "Накопителей в истории: $($list.Count)"
Write-Host '  Жёлтым — подключения в нерабочее время. Голубым — за последние 7 дней / сейчас подключённые накопители.' -ForegroundColor DarkGray
