# _Common.ps1 — общие функции для скриптов учёта (подключается через dot-source).
# Ничего не меняет на целевых машинах: только чтение (CIM/WMI, ping, ARP, TCP-connect).
# Совместим с Windows PowerShell 5.1 и PowerShell 7.

# ---------- Колонки (как на листе «Инвентаризация» в Ревизия_ПК_и_UPS.xlsx, A..R + служебные) ----------
$script:InvColumns = @(
    '№', 'Помещение', 'Место / стол', 'Сотрудник', 'Устройство', 'Тип',
    'Производитель / модель', 'Инв. № / S/N', 'IP', 'MAC', 'Мощность, Вт', 'Откуда Вт',
    'Питание сейчас', 'Если UPS — какой (модель, возраст батареи)', 'Критичность (1-3)',
    'Нужен UPS?', 'Группа UPS', 'Примечания',
    # служебные (в шаблон Excel не попадают)
    'Hostname', 'ID', 'Источник', 'Дата сбора'
)

# Поля, которые заполняет человек (автосбор их не перетирает)
$script:ManualFields = @(
    'Помещение', 'Место / стол', 'Сотрудник', 'Питание сейчас',
    'Если UPS — какой (модель, возраст батареи)', 'Критичность (1-3)', 'Группа UPS', 'Примечания'
)

# Допустимые значения (те же списки, что в выпадающих списках шаблона)
$script:DeviceTypes = @(
    'ПК', 'Ноутбук', 'Монитор', 'Модем ISP', 'Роутер / firewall', 'Switch', 'Wi-Fi точка',
    'NAS / сервер', 'IP-телефон / АТС', 'Камера / NVR', 'Принтер струйный', 'Принтер лазерный',
    'МФУ', 'Прочее (чайник, обогреватель)'
)
$script:PowerSources = @('Розетка напрямую', 'Удлинитель', 'Сетевой фильтр', 'UPS', 'PoE от свитча')
$script:WattSources  = @('Табличка', 'Замер ваттметром', 'Типовая (из таблицы)')

# Типовая мощность (Вт), «расчётное» значение для UPS — по листу «Типовая мощность»
$script:TypicalWatts = @{
    'ПК'                            = 90
    'Ноутбук'                       = 60
    'Монитор'                       = 25
    'Модем ISP'                     = 12
    'Роутер / firewall'             = 20
    'Switch'                        = 20
    'Wi-Fi точка'                   = 12
    'NAS / сервер'                  = 40
    'IP-телефон / АТС'              = 5
    'Камера / NVR'                  = 10
    'Принтер струйный'              = 25
    'Принтер лазерный'              = 600
    'МФУ'                           = 600
    'Прочее (чайник, обогреватель)' = 0
}

# ---------- Пути ----------
function Get-InvRoot { $PSScriptRoot }

function Get-InvOutputDir {
    $d = Join-Path $PSScriptRoot 'output'
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
    $d
}

function Get-InvDataDir {
    $d = Join-Path $PSScriptRoot 'data'
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
    $d
}

function Get-InvMasterPath { Join-Path (Get-InvOutputDir) 'inventory_master.csv' }
function Get-InvManualPath { Join-Path (Get-InvOutputDir) 'manual_devices.csv' }
function Get-InvStamp      { Get-Date -Format 'yyyy-MM-dd_HHmm' }
function Get-InvNow        { Get-Date -Format 'yyyy-MM-dd HH:mm' }

# ---------- Строки и CSV ----------
function New-InvRow {
    <# Создаёт строку инвентаря со всеми колонками. Пример: New-InvRow @{ 'Тип'='ПК'; 'IP'='192.168.1.10' } #>
    param([hashtable]$Values = @{})
    $o = [ordered]@{}
    foreach ($c in $script:InvColumns) {
        if ($Values.ContainsKey($c) -and $null -ne $Values[$c]) { $o[$c] = [string]$Values[$c] } else { $o[$c] = '' }
    }
    [pscustomobject]$o
}

function ConvertTo-InvRow {
    <# Приводит объект из Import-Csv к полному набору колонок #>
    param($Obj)
    $h = @{}
    foreach ($c in $script:InvColumns) {
        $p = $Obj.PSObject.Properties[$c]
        if ($p) { $h[$c] = $p.Value }
    }
    New-InvRow $h
}

function Export-InvCsv {
    <# CSV с разделителем «;» и UTF-8 с BOM — Excel с русской/словацкой локалью открывает двойным щелчком #>
    param([Parameter(Mandatory)] $Rows, [Parameter(Mandatory)] [string]$Path, [string[]]$Columns)
    $Rows = @($Rows)
    if ($Rows.Count -eq 0) { Write-Warning "Нет строк для записи в $Path"; return }
    if ($Columns) { $Rows = $Rows | Select-Object -Property $Columns }
    $lines = $Rows | ConvertTo-Csv -NoTypeInformation -Delimiter ';'
    [System.IO.File]::WriteAllLines($Path, [string[]]$lines, (New-Object System.Text.UTF8Encoding($true)))
}

function Import-InvCsv {
    param([Parameter(Mandatory)] [string]$Path)
    if (-not (Test-Path $Path)) { return @() }
    $first = Get-Content -Path $Path -TotalCount 1 -Encoding UTF8
    $delim = if ($first -match ';') { ';' } else { ',' }
    @(Import-Csv -Path $Path -Delimiter $delim -Encoding UTF8)
}

function New-InvId { 'M-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)) }

# ---------- MAC / производитель ----------
function Format-Mac {
    param([string]$Mac)
    if (-not $Mac) { return '' }
    $hex = ($Mac -replace '[^0-9A-Fa-f]', '').ToUpper()
    if ($hex.Length -ne 12) { return $Mac.ToUpper() }
    (($hex -split '(..)' | Where-Object { $_ }) -join '-')
}

function Test-RandomMac {
    <# «Локально администрируемый» MAC — обычно случайный MAC телефона/ноутбука по Wi-Fi #>
    param([string]$Mac)
    $m = Format-Mac $Mac
    if ($m.Length -lt 2) { return $false }
    $second = [Convert]::ToInt32($m.Substring(1, 1), 16)
    return [bool]($second -band 2)
}

$script:OuiTable = $null
function Get-MacVendor {
    <# Ищет производителя по первым 3 байтам MAC в data\oui.csv (скачивается 03_Scan-Network.ps1 -UpdateOui) #>
    param([string]$Mac)
    $m = Format-Mac $Mac
    if (-not $m -or $m.Length -lt 8) { return '' }
    if (Test-RandomMac $m) { return '(случайный MAC)' }
    if ($null -eq $script:OuiTable) {
        $script:OuiTable = @{}
        $f = Join-Path (Get-InvDataDir) 'oui.csv'
        if (Test-Path $f) {
            foreach ($r in (Import-Csv -Path $f -Encoding UTF8)) {
                $script:OuiTable[$r.Assignment.ToUpper()] = $r.'Organization Name'
            }
        }
    }
    $key = ($m.Substring(0, 8) -replace '-', '')
    if ($script:OuiTable.ContainsKey($key)) { return $script:OuiTable[$key] }
    ''
}

# ---------- Расчёты ----------
function Get-UpsNeed {
    <# Та же логика, что в формуле столбца «Нужен UPS?» шаблона #>
    param($Row)
    if (-not $Row.'Устройство') { return '' }
    if ($Row.'Питание сейчас' -eq 'UPS') { return 'есть UPS' }
    if ($Row.'Тип' -in @('Принтер лазерный', 'Прочее (чайник, обогреватель)')) { return 'НЕТ — только фильтр' }
    if ($Row.'Критичность (1-3)' -eq '3') { return 'не обязательно' }
    'ДА'
}

function ConvertTo-Number {
    param($Value)
    $d = 0.0
    $s = ([string]$Value) -replace ',', '.'
    if ([double]::TryParse($s, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
    $null
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ---------- Сбор данных о ПК (локально или по CimSession) ----------
$script:MonitorVendors = @{
    'DEL' = 'Dell'; 'SAM' = 'Samsung'; 'SEC' = 'Samsung'; 'LEN' = 'Lenovo'; 'ACR' = 'Acer'; 'AOC' = 'AOC'
    'PHL' = 'Philips'; 'HWP' = 'HP'; 'HPN' = 'HP'; 'BNQ' = 'BenQ'; 'GSM' = 'LG'; 'ACI' = 'ASUS'; 'AUS' = 'ASUS'
    'VSC' = 'ViewSonic'; 'EIZ' = 'EIZO'; 'IVM' = 'iiyama'; 'NEC' = 'NEC'; 'FUS' = 'Fujitsu'; 'MSI' = 'MSI'
    'GBT' = 'Gigabyte'; 'XMI' = 'Xiaomi'; 'HKC' = 'HKC'; 'SNY' = 'Sony'; 'APP' = 'Apple'
}

function ConvertFrom-WmiString {
    param($Arr)
    if (-not $Arr) { return '' }
    (-join ([char[]]($Arr | Where-Object { $_ -ne 0 }))).Trim()
}

function Get-PCInventory {
    <#
      Возвращает объект: .Details (одна «широкая» строка с характеристиками ПК)
                         .Rows    (строки инвентаря: сам ПК + внешние мониторы)
      -CimSession — для удалённого ПК; без него — локальный.
    #>
    param([Microsoft.Management.Infrastructure.CimSession]$CimSession, [string]$Source = 'локальный сбор')

    $p = @{ ErrorAction = 'SilentlyContinue' }
    if ($CimSession) { $p.CimSession = $CimSession }

    $cs   = Get-CimInstance -ClassName Win32_ComputerSystem @p
    $csp  = Get-CimInstance -ClassName Win32_ComputerSystemProduct @p
    $bios = Get-CimInstance -ClassName Win32_BIOS @p
    $os   = Get-CimInstance -ClassName Win32_OperatingSystem @p
    $cpu  = @(Get-CimInstance -ClassName Win32_Processor @p)
    $mem  = @(Get-CimInstance -ClassName Win32_PhysicalMemory @p)
    $arr  = @(Get-CimInstance -ClassName Win32_PhysicalMemoryArray @p)
    $gpu  = @(Get-CimInstance -ClassName Win32_VideoController @p)
    $enc  = Get-CimInstance -ClassName Win32_SystemEnclosure @p | Select-Object -First 1
    $bat  = @(Get-CimInstance -ClassName Win32_Battery @p)
    $nics = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = TRUE' @p)
    $pdsk = @(Get-CimInstance -Namespace 'root\Microsoft\Windows\Storage' -ClassName MSFT_PhysicalDisk @p)
    $ldsk = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType = 3' @p)
    $monI = @(Get-CimInstance -Namespace 'root\wmi' -ClassName WmiMonitorID @p)
    $monB = @(Get-CimInstance -Namespace 'root\wmi' -ClassName WmiMonitorBasicDisplayParams @p)
    $monC = @(Get-CimInstance -Namespace 'root\wmi' -ClassName WmiMonitorConnectionParams @p)
    $upsP = @(Get-CimInstance -ClassName Win32_PnPEntity -Filter "Name LIKE '% UPS%' OR Name LIKE 'UPS%' OR Name LIKE '%Uninterruptible%'" @p)

    $hostname = if ($cs) { $cs.Name } elseif ($CimSession) { $CimSession.ComputerName } else { $env:COMPUTERNAME }

    # --- Тип корпуса ---
    $laptopTypes = 8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32
    $smallTypes  = 13, 15, 16, 34, 35, 36       # AIO / SFF / mini
    $chassis     = @($enc.ChassisTypes) | Select-Object -First 1
    $isLaptop    = ($chassis -in $laptopTypes) -or ($cs.PCSystemType -eq 2)
    $chassisName = switch ($chassis) {
        3 { 'Desktop' } 4 { 'Low Profile Desktop' } 6 { 'Mini Tower' } 7 { 'Tower' } 13 { 'All-in-One' }
        15 { 'Space-saving' } 16 { 'Lunch Box' } 35 { 'Mini PC' } 36 { 'Stick PC' }
        { $_ -in $laptopTypes } { 'Laptop/Notebook' } default { "код $chassis" }
    }

    # --- Видеокарты ---
    $gpuNames = @($gpu | Where-Object { $_.Name -notmatch 'Basic Display|Remote|Mirror|Virtual|Hyper-V|DisplayLink|Parsec|Citrix' } | ForEach-Object { $_.Name })
    $dGpu = $gpuNames | Where-Object { $_ -match 'GeForce|RTX|GTX|Quadro|Radeon RX|Radeon Pro|Arc A' } | Select-Object -First 1

    # --- Оценка мощности ---
    $watts = if ($isLaptop) { 60 }
             elseif ($dGpu) { 350 }
             elseif ($chassis -eq 13) { 80 }
             elseif ($chassis -in $smallTypes) { 65 }
             else { 120 }

    # --- Батарея / UPS ---
    $upsHint = ''
    if (-not $isLaptop -and ($bat.Count -gt 0 -or $upsP.Count -gt 0)) {
        $upsNames = @(@($bat | ForEach-Object { $_.Name }) + @($upsP | ForEach-Object { $_.Name }) | Select-Object -Unique)
        $upsHint = 'Похоже, к ПК подключён UPS по USB: ' + ($upsNames -join ', ')
    }
    $batInfo = if ($bat.Count -gt 0) {
        ($bat | ForEach-Object { "$($_.Name) заряд $($_.EstimatedChargeRemaining)%" }) -join '; '
    } else { '' }

    # --- Сеть ---
    $mainNic = $nics | Where-Object { $_.DefaultIPGateway } | Select-Object -First 1
    if (-not $mainNic) { $mainNic = $nics | Select-Object -First 1 }
    $ipv4 = @($mainNic.IPAddress | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' }) | Select-Object -First 1
    $allNics = ($nics | ForEach-Object {
        $ip = @($_.IPAddress | Where-Object { $_ -match '^\d+\.' }) -join ','
        "$($_.Description) [$ip / $(Format-Mac $_.MACAddress)]"
    }) -join '; '

    # --- Память ---
    $ramGb = [math]::Round((($mem | Measure-Object -Property Capacity -Sum).Sum) / 1GB, 0)
    $slots = ($arr | Measure-Object -Property MemoryDevices -Sum).Sum
    $ramDetail = ($mem | ForEach-Object {
        "$([math]::Round($_.Capacity / 1GB))GB $($_.Speed)MHz $($_.Manufacturer)".Trim()
    }) -join '; '

    # --- Диски ---
    $diskText = if ($pdsk.Count -gt 0) {
        ($pdsk | ForEach-Object {
            $mt = switch ($_.MediaType) { 3 { 'HDD' } 4 { 'SSD' } 5 { 'SCM' } default { '?' } }
            $bt = switch ($_.BusType) { 7 { 'USB' } 11 { 'SATA' } 17 { 'NVMe' } 8 { 'RAID' } default { "bus$($_.BusType)" } }
            "$($_.FriendlyName) $([math]::Round($_.Size / 1GB))GB $mt/$bt"
        }) -join '; '
    } else {
        (@(Get-CimInstance -ClassName Win32_DiskDrive @p) | ForEach-Object { "$($_.Model) $([math]::Round($_.Size / 1GB))GB" }) -join '; '
    }
    $volText = ($ldsk | ForEach-Object { "$($_.DeviceID) свободно $([math]::Round($_.FreeSpace / 1GB))/$([math]::Round($_.Size / 1GB))GB" }) -join '; '

    # --- Мониторы ---
    $monitors = @()
    foreach ($m in $monI) {
        $conn = $monC | Where-Object { $_.InstanceName -eq $m.InstanceName } | Select-Object -First 1
        $tech = if ($conn) { [int64]$conn.VideoOutputTechnology } else { -1 }
        $internal = $tech -in @(2147483648, -2147483648, 6, 11, 13)
        $b = $monB | Where-Object { $_.InstanceName -eq $m.InstanceName } | Select-Object -First 1
        $diag = if ($b -and $b.MaxHorizontalImageSize -gt 0) {
            [math]::Round([math]::Sqrt([math]::Pow($b.MaxHorizontalImageSize, 2) + [math]::Pow($b.MaxVerticalImageSize, 2)) / 2.54, 1)
        } else { $null }
        $mfgCode = ConvertFrom-WmiString $m.ManufacturerName
        $vendor  = if ($script:MonitorVendors.ContainsKey($mfgCode)) { $script:MonitorVendors[$mfgCode] } else { $mfgCode }
        $monitors += [pscustomobject]@{
            Vendor   = $vendor
            Model    = ConvertFrom-WmiString $m.UserFriendlyName
            Serial   = ConvertFrom-WmiString $m.SerialNumberID
            Diag     = $diag
            Internal = $internal
            Year     = $m.YearOfManufacture
        }
    }
    $extMon = @($monitors | Where-Object { -not $_.Internal })
    $monText = ($monitors | ForEach-Object {
        $t = "$($_.Vendor) $($_.Model)"; if ($_.Diag) { $t += " ~$($_.Diag)`"" }; if ($_.Internal) { $t += ' (встроенный)' }; $t
    }) -join '; '

    $vendorModel = (("$($cs.Manufacturer) $($cs.Model)").Trim())
    if ($csp.Version -and $csp.Version -notmatch '^(None|To be filled|System Version)' -and $cs.Manufacturer -match 'LENOVO') {
        $vendorModel = "Lenovo $($csp.Version) ($($cs.Model))"
    }
    $serial = $bios.SerialNumber
    if ($serial -match '^(To be filled|Default|System Serial|0+$|None)') { $serial = $csp.IdentifyingNumber }

    $now = Get-InvNow
    $uptime = if ($os.LastBootUpTime) { [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours, 1) } else { $null }

    $details = [pscustomobject][ordered]@{
        'Hostname'                 = $hostname
        'Домен / рабочая группа'   = $cs.Domain
        'Пользователь (сейчас)'    = $cs.UserName
        'Производитель / модель'   = $vendorModel
        'S/N'                      = $serial
        'UUID'                     = $csp.UUID
        'Корпус'                   = $chassisName
        'BIOS'                     = "$($bios.Manufacturer) $($bios.SMBIOSBIOSVersion)"
        'CPU'                      = (($cpu | ForEach-Object { $_.Name.Trim() }) | Select-Object -Unique) -join '; '
        'Ядер / потоков'           = "$(($cpu | Measure-Object NumberOfCores -Sum).Sum) / $(($cpu | Measure-Object NumberOfLogicalProcessors -Sum).Sum)"
        'RAM, ГБ'                  = $ramGb
        'RAM слоты (занято/всего)' = "$($mem.Count)/$slots"
        'RAM модули'               = $ramDetail
        'Диски'                    = $diskText
        'Тома'                     = $volText
        'Видео'                    = $gpuNames -join '; '
        'Мониторы'                 = $monText
        'ОС'                       = "$($os.Caption) $($os.OSArchitecture)"
        'Сборка ОС'                = "$($os.Version) (build $($os.BuildNumber))"
        'Установлена'              = if ($os.InstallDate) { $os.InstallDate.ToString('yyyy-MM-dd') } else { '' }
        'Аптайм, ч'                = $uptime
        'IP'                       = $ipv4
        'MAC'                      = Format-Mac $mainNic.MACAddress
        'Шлюз'                     = @($mainNic.DefaultIPGateway) -join ','
        'DNS'                      = @($mainNic.DNSServerSearchOrder) -join ','
        'DHCP'                     = $mainNic.DHCPEnabled
        'Все сетевые адаптеры'     = $allNics
        'Батарея'                  = $batInfo
        'UPS (подсказка)'          = $upsHint
        'Оценка мощности, Вт'      = $watts
        'Блок питания'             = 'программно не читается — смотреть наклейку на БП'
        'Источник'                 = $Source
        'Дата сбора'               = $now
    }

    $notes = @()
    if ($dGpu) { $notes += "дискретная видеокарта ($dGpu) — нужен UPS с чистым синусом" }
    if ($isLaptop) { $notes += 'ноутбук: своя батарея' }
    if ($upsHint) { $notes += $upsHint }
    $notes += "RAM $ramGb ГБ; $($os.Caption)"

    $rows = @()
    $rows += New-InvRow @{
        'Устройство'             = if ($isLaptop) { 'Ноутбук' } else { 'ПК' }
        'Тип'                    = if ($isLaptop) { 'Ноутбук' } else { 'ПК' }
        'Сотрудник'              = ($cs.UserName -replace '^.*\\', '')
        'Производитель / модель' = $vendorModel
        'Инв. № / S/N'           = $serial
        'IP'                     = $ipv4
        'MAC'                    = Format-Mac $mainNic.MACAddress
        'Мощность, Вт'           = $watts
        'Откуда Вт'              = 'Типовая (из таблицы)'
        'Питание сейчас'         = if ($upsHint) { 'UPS' } else { '' }
        'Примечания'             = $notes -join '; '
        'Hostname'               = $hostname
        'Источник'               = $Source
        'Дата сбора'             = $now
    }
    foreach ($m in $extMon) {
        $mw = if ($m.Diag -and $m.Diag -gt 25) { 35 } else { 25 }
        $rows += New-InvRow @{
            'Устройство'             = "Монитор ($hostname)"
            'Тип'                    = 'Монитор'
            'Сотрудник'              = ($cs.UserName -replace '^.*\\', '')
            'Производитель / модель' = ("$($m.Vendor) $($m.Model)").Trim()
            'Инв. № / S/N'           = $m.Serial
            'Мощность, Вт'           = $mw
            'Откуда Вт'              = 'Типовая (из таблицы)'
            'Примечания'             = if ($m.Diag) { "~$($m.Diag)`", подключён к $hostname" } else { "подключён к $hostname" }
            'Hostname'               = $hostname
            'Источник'               = $Source
            'Дата сбора'             = $now
        }
    }

    [pscustomobject]@{ Details = $details; Rows = $rows }
}
