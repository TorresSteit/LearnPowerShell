<#
.SYNOPSIS
    Пинг всей подсети /24 ПАРАЛЛЕЛЬНО (254 адреса за 1–2 секунды вместо минут) + имя хоста по DNS.

    .\04_subnet.ps1
    .\04_subnet.ps1 -Subnet 10.10.10

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\05_network\04_subnet.ps1 -Subnet 10.10.10

    Права админа: не нужны.
    Справка:  Get-Help .\05_network\04_subnet.ps1 -Full
#>
param(
    [string]$Subnet = '192.168.56',
    [int]$TimeoutMs = 700,
    [switch]$NoDns
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'SUBNET SWEEP' "$Subnet.0/24"

$sw = [Diagnostics.Stopwatch]::StartNew()
$pings = foreach ($i in 1..254) {
    $ping = New-Object Net.NetworkInformation.Ping
    [pscustomobject]@{ Ip = "$Subnet.$i"; Ping = $ping; Task = $ping.SendPingAsync("$Subnet.$i", $TimeoutMs) }
}
try { [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$pings.Task) } catch { }

$alive = foreach ($p in $pings) {
    if ($p.Task.Status -eq 'RanToCompletion' -and $p.Task.Result.Status -eq 'Success') {
        [pscustomobject]@{ Ip = $p.Ip; Ms = $p.Task.Result.RoundtripTime; Ttl = $p.Task.Result.Options.Ttl }
    }
    $p.Ping.Dispose()
}

foreach ($a in $alive) {
    $name = ''
    if (-not $NoDns) { try { $name = [Net.Dns]::GetHostEntry($a.Ip).HostName } catch { } }
    $os = if ($a.Ttl -gt 64 -and $a.Ttl -le 128) { 'Windows?' } elseif ($a.Ttl -le 64) { 'Linux/сеть?' } else { 'сеть?' }
    Write-Host '  ● ' -ForegroundColor Green -NoNewline
    Write-Host ('{0,-16}' -f $a.Ip) -ForegroundColor White -NoNewline
    Write-Host ('{0,4} мс  TTL {1,-4} {2,-12}' -f $a.Ms, $a.Ttl, $os) -ForegroundColor DarkGray -NoNewline
    Write-Host $name -ForegroundColor Cyan
}
Write-Host ("`n  Живых: {0} · {1:N1} c" -f @($alive).Count, $sw.Elapsed.TotalSeconds) -ForegroundColor White
Write-Host '  Подробный скан (MAC, производитель, тип устройства): 08_inventory\03_Scan-Network.ps1' -ForegroundColor DarkGray
