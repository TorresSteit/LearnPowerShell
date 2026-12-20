<#
.SYNOPSIS
    Сканирует локальную подсеть: ping, MAC из ARP, имя (DNS), производитель по MAC, открытые порты,
    и угадывает тип устройства (роутер, принтер, камера, NAS, ПК ...).

.DESCRIPTION
    Только чтение: ping, DNS-запрос, попытка TCP-подключения к нескольким портам (без логина и без отправки данных).
    Права администратора не нужны. Если в офисе строгий IDS — предупредите админа сети, что будет скан.

    Результат в output\:
      network_scan_<дата>.csv  — строки для инвентаря (колонки как в шаблоне Excel)
      network_raw_<дата>.csv   — подробности: TTL, порты, производитель, время ответа

.PARAMETER Subnet
    Подсеть в формате 192.168.1.0/24. По умолчанию — подсеть активного адаптера этого ПК.
.PARAMETER TimeoutMs
    Таймаут ping, мс (по умолчанию 800).
.PARAMETER Ports
    Какие TCP-порты проверять (по умолчанию типичный набор для определения типа устройства).
.PARAMETER NoPorts
    Не проверять порты (быстрее).
.PARAMETER UpdateOui
    Скачать свежую базу производителей MAC с сайта IEEE в data\oui.csv (~5 МБ, один раз).

.EXAMPLE
    .\03_Scan-Network.ps1 -UpdateOui
.EXAMPLE
    .\03_Scan-Network.ps1 -Subnet 192.168.10.0/24
#>
[CmdletBinding()]
param(
    [string]$Subnet,
    [int]$TimeoutMs = 800,
    [int[]]$Ports = @(22, 23, 53, 80, 139, 443, 445, 515, 554, 631, 3389, 5000, 5001, 8080, 8291, 9100),
    [switch]$NoPorts,
    [switch]$UpdateOui
)

. "$PSScriptRoot\_Common.ps1"

# ---------- база производителей ----------
$ouiPath = Join-Path (Get-InvDataDir) 'oui.csv'
if ($UpdateOui -or -not (Test-Path $ouiPath)) {
    if ($UpdateOui) {
        Write-Host 'Скачиваю базу производителей MAC (IEEE) ...' -ForegroundColor Cyan
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri 'https://standards-oui.ieee.org/oui/oui.csv' -OutFile $ouiPath -UseBasicParsing -UserAgent 'Mozilla/5.0'
            Write-Host "  сохранено: $ouiPath" -ForegroundColor Green
        } catch { Write-Warning "Не удалось скачать oui.csv: $($_.Exception.Message)" }
    } else {
        Write-Host 'Подсказка: запустите с -UpdateOui, чтобы видеть производителя по MAC.' -ForegroundColor DarkYellow
    }
}

# ---------- определение подсети ----------
function ConvertTo-UInt32Ip([string]$ip) { $b = ([Net.IPAddress]$ip).GetAddressBytes(); [Array]::Reverse($b); [BitConverter]::ToUInt32($b, 0) }
function ConvertFrom-UInt32Ip([uint32]$n) { $b = [BitConverter]::GetBytes($n); [Array]::Reverse($b); ([Net.IPAddress]$b).ToString() }

$gateway = $null
if (-not $Subnet) {
    $cfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } | Select-Object -First 1
    if (-not $cfg) { throw 'Не найден активный адаптер со шлюзом. Укажите -Subnet 192.168.1.0/24' }
    $ipObj   = $cfg.IPv4Address | Select-Object -First 1
    $prefix  = [int]$ipObj.PrefixLength
    $gateway = @($cfg.IPv4DefaultGateway)[0].NextHop
    $mask    = [uint32]([math]::Pow(2, 32) - [math]::Pow(2, 32 - $prefix))
    $net     = (ConvertTo-UInt32Ip $ipObj.IPAddress) -band $mask
    $Subnet  = "$(ConvertFrom-UInt32Ip $net)/$prefix"
    Write-Host "Адаптер: $($cfg.InterfaceAlias), IP $($ipObj.IPAddress), шлюз $gateway" -ForegroundColor Cyan
} else {
    $gwRoute = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1
    if ($gwRoute) { $gateway = $gwRoute.NextHop }
}

$netAddr, $prefixStr = $Subnet -split '/'
$prefix = [int]$prefixStr
if ($prefix -lt 20) { throw "Подсеть /$prefix слишком большая (больше 4094 адресов). Укажите /20 … /30." }
$mask  = [uint32]([math]::Pow(2, 32) - [math]::Pow(2, 32 - $prefix))
$start = ((ConvertTo-UInt32Ip $netAddr) -band $mask) + 1
$end   = ((ConvertTo-UInt32Ip $netAddr) -band $mask) + [uint32]([math]::Pow(2, 32 - $prefix)) - 2
$ips   = for ($n = $start; $n -le $end; $n++) { ConvertFrom-UInt32Ip ([uint32]$n) }
Write-Host "Сканирую $Subnet ($($ips.Count) адресов) ..." -ForegroundColor Cyan

# ---------- ping (параллельно, пачками) ----------
$alive = @{}
$batch = 256
for ($k = 0; $k -lt $ips.Count; $k += $batch) {
    $chunk = $ips[$k..([math]::Min($k + $batch, $ips.Count) - 1)]
    $jobs = foreach ($ip in $chunk) {
        $p = New-Object System.Net.NetworkInformation.Ping
        [pscustomobject]@{ Ip = $ip; Task = $p.SendPingAsync($ip, $TimeoutMs); Ping = $p }
    }
    try { [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($jobs.Task)) } catch { }
    foreach ($j in $jobs) {
        if ($j.Task.Status -eq 'RanToCompletion' -and $j.Task.Result.Status -eq 'Success') {
            $ttl = if ($j.Task.Result.Options) { $j.Task.Result.Options.Ttl } else { $null }
            $alive[$j.Ip] = [pscustomobject]@{ Ip = $j.Ip; RttMs = $j.Task.Result.RoundtripTime; Ttl = $ttl; Ping = $true }
        }
        $j.Ping.Dispose()
    }
    Write-Progress -Activity 'Ping' -PercentComplete ([math]::Min(100, ($k + $batch) / $ips.Count * 100))
}
Write-Progress -Activity 'Ping' -Completed

# ---------- ARP: MAC + устройства, которые не отвечают на ping ----------
$subnetStart = $start; $subnetEnd = $end
$arp = @{}
Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.State -ne 'Unreachable' -and $_.LinkLayerAddress -and $_.LinkLayerAddress -notmatch '^(00-00-00-00-00-00|FF-FF-FF-FF-FF-FF|01-00-5E)' } |
    ForEach-Object {
        $n = ConvertTo-UInt32Ip $_.IPAddress
        if ($n -ge $subnetStart -and $n -le $subnetEnd) { $arp[$_.IPAddress] = Format-Mac $_.LinkLayerAddress }
    }
foreach ($ip in $arp.Keys) {
    if (-not $alive.ContainsKey($ip)) { $alive[$ip] = [pscustomobject]@{ Ip = $ip; RttMs = $null; Ttl = $null; Ping = $false } }
}

# свой IP/MAC (в ARP-таблице себя нет)
$self = @{}
Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object {
    $a = Get-NetAdapter -InterfaceIndex $_.InterfaceIndex -ErrorAction SilentlyContinue
    if ($a) { $self[$_.IPAddress] = Format-Mac $a.MacAddress }
}

$hosts = @($alive.Values | Sort-Object { ConvertTo-UInt32Ip $_.Ip })
Write-Host "Найдено устройств: $($hosts.Count)" -ForegroundColor Green

# ---------- DNS-имена (параллельно) ----------
$dnsJobs = foreach ($h in $hosts) { [pscustomobject]@{ Ip = $h.Ip; Task = [Net.Dns]::GetHostEntryAsync($h.Ip) } }
try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($dnsJobs.Task), 5000) } catch { }
$names = @{}
foreach ($j in $dnsJobs) {
    if ($j.Task.Status -eq 'RanToCompletion' -and $j.Task.Result.HostName -and $j.Task.Result.HostName -ne $j.Ip) {
        $names[$j.Ip] = $j.Task.Result.HostName
    }
}

# ---------- TCP-порты (параллельно, только connect) ----------
$open = @{}
if (-not $NoPorts -and $hosts.Count) {
    Write-Host "Проверяю порты: $($Ports -join ', ') ..." -ForegroundColor Cyan
    $tcpJobs = foreach ($h in $hosts) {
        foreach ($port in $Ports) {
            $c = New-Object Net.Sockets.TcpClient
            [pscustomobject]@{ Ip = $h.Ip; Port = $port; Client = $c; Task = $c.ConnectAsync($h.Ip, $port) }
        }
    }
    try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($tcpJobs.Task), 1500) } catch { }
    foreach ($j in $tcpJobs) {
        if ($j.Task.Status -eq 'RanToCompletion' -and $j.Client.Connected) {
            if (-not $open.ContainsKey($j.Ip)) { $open[$j.Ip] = @() }
            $open[$j.Ip] += $j.Port
        }
        try { $j.Client.Close() } catch { }
    }
}

# ---------- угадываем тип ----------
function Get-GuessedType {
    param([string]$Ip, [string]$Vendor, [int[]]$OpenPorts, $Ttl, [string]$Name)
    $v = "$Vendor $Name"
    if ($Ip -eq $gateway)                                              { return @('Роутер / firewall', 'это шлюз по умолчанию') }
    if ($OpenPorts -contains 8291 -or $v -match 'MikroTik|Routerboard') { return @('Роутер / firewall', 'MikroTik') }
    if ($v -match 'Hikvision|Dahua|Axis|Uniview|Reolink' -or ($OpenPorts -contains 554 -and -not ($OpenPorts -contains 445))) { return @('Камера / NVR', 'RTSP/видео') }
    if ($v -match 'Synology|QNAP|Western Digital|Buffalo|ASUSTOR' -or ($OpenPorts -contains 5000 -and $OpenPorts -contains 5001)) { return @('NAS / сервер', 'похоже на NAS') }
    if ($OpenPorts -contains 9100 -or $OpenPorts -contains 515 -or $OpenPorts -contains 631 -or $v -match 'Brother|Canon|Kyocera|Epson|Xerox|Ricoh|Konica|Lexmark|Sharp|OKI|Hewlett Packard|HP Inc') {
        return @('МФУ', 'принтер/МФУ — уточнить: лазерный (НЕ на UPS) или струйный')
    }
    if ($v -match 'Yealink|Grandstream|Snom|Polycom|Gigaset|Fanvil|Cisco SPA') { return @('IP-телефон / АТС', '') }
    if ($v -match 'Ubiquiti|Aruba|Ruckus|EnGenius|Cambium')            { return @('Wi-Fi точка', 'уточнить: точка/свитч, питание от PoE?') }
    if ($v -match 'TP-LINK|Netgear|Zyxel|D-Link|Cisco|Juniper|Huawei|Tenda|Mercusys|Keenetic|ASUSTek|Edimax|Linksys|Fortinet') {
        return @('Switch', 'сетевое оборудование — уточнить: роутер/свитч/точка/модем')
    }
    if ($OpenPorts -contains 3389 -or $OpenPorts -contains 445 -or $OpenPorts -contains 139) { return @('ПК', 'Windows (SMB/RDP)') }
    if ($Vendor -eq '(случайный MAC)') { return @('Прочее (чайник, обогреватель)', 'телефон/ноутбук по Wi-Fi со случайным MAC — в учёт по 220 В обычно не нужен') }
    if ($v -match 'Apple|Samsung|Xiaomi|OnePlus|Huawei Device|Motorola|Google') { return @('Прочее (чайник, обогреватель)', 'вероятно телефон/планшет') }
    if ($Ttl -ge 120 -and $Ttl -le 128) { return @('ПК', 'TTL≈128 — вероятно Windows') }
    @('Прочее (чайник, обогреватель)', 'не удалось определить — проверить на месте')
}

$now = Get-InvNow
$raw = @(); $rows = @()
foreach ($h in $hosts) {
    $mac = if ($arp.ContainsKey($h.Ip)) { $arp[$h.Ip] } elseif ($self.ContainsKey($h.Ip)) { $self[$h.Ip] } else { '' }
    $vendor = Get-MacVendor $mac
    $ports = if ($open.ContainsKey($h.Ip)) { @($open[$h.Ip] | Sort-Object) } else { @() }
    $name = if ($names.ContainsKey($h.Ip)) { $names[$h.Ip] } else { '' }
    $guess = Get-GuessedType -Ip $h.Ip -Vendor $vendor -OpenPorts $ports -Ttl $h.Ttl -Name $name
    $type = $guess[0]; $hint = $guess[1]

    $raw += [pscustomobject][ordered]@{
        IP = $h.Ip; MAC = $mac; 'Производитель (MAC)' = $vendor; Hostname = $name
        Ping = $h.Ping; 'RTT, мс' = $h.RttMs; TTL = $h.Ttl; 'Открытые порты' = ($ports -join ',')
        'Тип (угадан)' = $type; 'Подсказка' = $hint; 'Это шлюз' = ($h.Ip -eq $gateway); 'Это этот ПК' = $self.ContainsKey($h.Ip)
    }

    $notes = @("найден сканом сети ($hint)".Replace(' ()', ''))
    if ($ports) { $notes += "порты: $($ports -join ',')" }
    if (-not $h.Ping) { $notes += 'не отвечает на ping, найден в ARP' }

    $rows += New-InvRow @{
        'Устройство'             = if ($name) { ($name -split '\.')[0] } else { $type }
        'Тип'                    = $type
        'Производитель / модель' = $vendor
        'IP'                     = $h.Ip
        'MAC'                    = $mac
        'Мощность, Вт'           = $script:TypicalWatts[$type]
        'Откуда Вт'              = 'Типовая (из таблицы)'
        'Примечания'             = $notes -join '; '
        'Hostname'               = $name
        'Источник'               = 'скан сети'
        'Дата сбора'             = $now
    }
}

$out = Get-InvOutputDir; $stamp = Get-InvStamp
Export-InvCsv -Rows $rows -Path (Join-Path $out "network_scan_$stamp.csv")
Export-InvCsv -Rows $raw  -Path (Join-Path $out "network_raw_$stamp.csv")

$raw | Format-Table IP, MAC, 'Производитель (MAC)', Hostname, TTL, 'Открытые порты', 'Тип (угадан)' -AutoSize | Out-String -Width 220 | Write-Host
Write-Host "Сохранено: network_scan_$stamp.csv и network_raw_$stamp.csv в $out" -ForegroundColor Green
Write-Host 'Тип угадывается эвристикой — проверьте на месте и поправьте в мастер-файле или через 04_Add-Device.ps1' -ForegroundColor DarkYellow
