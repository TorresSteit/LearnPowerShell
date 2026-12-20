<#
.SYNOPSIS
    Вся сетевая информация этого ПК в одном месте: внешний IP и провайдер, внутренние IP, MAC,
    шлюз, DNS, тип подключения (кабель/Wi-Fi) и скорость адаптера.

.DESCRIPTION
    Внешний IP берётся у сервиса ip-api.com (Invoke-RestMethod сразу превращает JSON в объект).
    Удобно проверить, через Starlink мы выходим или через резервный канал / VPN.

.PARAMETER Offline
    Не обращаться к внешнему сервису (только локальные данные).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\05_network\03_myip.ps1
        .\05_network\03_myip.ps1 -Offline

    Права админа: не нужны.
    Классика:  ipconfig /all
#>
param([switch]$Offline)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'MY NETWORK' "Сетевые настройки · $env:COMPUTERNAME"

function Show-Field($name, $value, $color = 'White') {
    Write-Host ('  {0,-16}' -f $name) -ForegroundColor DarkGray -NoNewline
    Write-Host $value -ForegroundColor $color
}

# ── Внешний IP ──────────────────────────────────────────────────────────────
if (-not $Offline) {
    Write-Section 'Выход в интернет'
    try {
        $info = Invoke-RestMethod 'http://ip-api.com/json/?fields=query,country,city,isp,org,as' -TimeoutSec 5
        Show-Field 'Внешний IP' $info.query 'Cyan'
        Show-Field 'Провайдер' "$($info.isp)$(if ($info.isp -match 'SpaceX|Starlink') { '  (Starlink)' })"
        Show-Field 'Где' "$($info.city), $($info.country)"
    } catch { Write-Status FAIL 'Нет ответа от ip-api.com — нет интернета?' }
}

# ── Адаптеры ────────────────────────────────────────────────────────────────
# Get-NetIPConfiguration собирает всё про активные адаптеры: IP, шлюз, DNS
foreach ($c in (Get-NetIPConfiguration | Where-Object { $_.NetAdapter.Status -eq 'Up' })) {
    $a = $c.NetAdapter
    $kind = if ($a.PhysicalMediaType -match '802\.11|Wireless') { 'Wi-Fi' } elseif ($a.InterfaceDescription -match 'VPN|WireGuard|TAP|Tunnel') { 'VPN' } else { 'Кабель' }
    Write-Section "$($c.InterfaceAlias) · $kind"
    Show-Field 'IP' (($c.IPv4Address | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" }) -join ', ') 'Cyan'
    Show-Field 'Шлюз' $(if ($c.IPv4DefaultGateway) { $c.IPv4DefaultGateway.NextHop } else { '—' })
    Show-Field 'DNS' (($c.DNSServer | Where-Object AddressFamily -eq 2).ServerAddresses -join ', ')
    Show-Field 'MAC' $a.MacAddress
    Show-Field 'Скорость' $a.LinkSpeed $(if ($a.LinkSpeed -match '^(10|100) Mbps') { 'Yellow' } else { 'White' })
    Show-Field 'Адаптер' $a.InterfaceDescription 'DarkGray'
    $dhcp = (Get-NetIPInterface -InterfaceIndex $c.InterfaceIndex -AddressFamily IPv4).Dhcp
    Show-Field 'Адрес' $(if ($dhcp -eq 'Enabled') { 'по DHCP' } else { 'статический' })
}
Write-Host ''
Write-Host '  Скорость 100 Mbps на кабеле = старый кабель/порт. Должно быть 1 Gbps.' -ForegroundColor DarkGray
