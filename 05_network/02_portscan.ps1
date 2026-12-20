<#
.SYNOPSIS
    Быстрая проверка портов: все порты опрашиваются ПАРАЛЛЕЛЬНО с таймаутом
    (Test-NetConnection ждал ~20 с на каждый закрытый порт).
    Сканируй только свои устройства!

    .\02_portscan.ps1
    .\02_portscan.ps1 -Target 10.10.10.20 -Ports 22,80,443,623

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\05_network\02_portscan.ps1                      # роутер 10.10.10.1
        .\05_network\02_portscan.ps1 -Target 10.10.10.20 -Ports 22,80,443,623

    Права админа: не нужны.
    Справка:  Get-Help .\05_network\02_portscan.ps1 -Full
#>
param(
    [string]$Target = '10.10.10.1',
    [int[]]$Ports,
    [int]$TimeoutMs = 800
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

$known = @{
    21 = 'FTP'; 22 = 'SSH'; 23 = 'Telnet'; 25 = 'SMTP'; 53 = 'DNS'; 80 = 'HTTP'; 110 = 'POP3'; 135 = 'RPC'
    139 = 'NetBIOS'; 143 = 'IMAP'; 443 = 'HTTPS'; 445 = 'SMB'; 623 = 'IPMI'; 1433 = 'MSSQL'; 1723 = 'PPTP'
    3306 = 'MySQL'; 3389 = 'RDP'; 5432 = 'PostgreSQL'; 5900 = 'VNC'; 5985 = 'WinRM'; 8080 = 'HTTP-alt'
    8291 = 'WinBox'; 8728 = 'MikroTik API'; 9100 = 'Принтер'
}
if (-not $Ports) { $Ports = $known.Keys | Sort-Object }
$risky = 21, 23, 445, 1723, 3389, 5900, 8291, 8728

Write-Banner 'PORT SCAN' "$Target · портов: $($Ports.Count) · таймаут $TimeoutMs мс"

$jobs = foreach ($p in $Ports) {
    $c = New-Object Net.Sockets.TcpClient
    [pscustomobject]@{ Port = $p; Client = $c; Task = $c.ConnectAsync($Target, $p) }
}
try { [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$jobs.Task, $TimeoutMs) | Out-Null } catch { }

$open = 0
foreach ($j in $jobs | Sort-Object Port) {
    $isOpen = $j.Task.Status -eq 'RanToCompletion' -and $j.Client.Connected
    $name = if ($known[$j.Port]) { $known[$j.Port] } else { '' }
    if ($isOpen) {
        $open++
        $st = if ($j.Port -in $risky) { 'WARN' } else { 'OK' }
        Write-Status $st ("{0,5}  {1,-14} ОТКРЫТ{2}" -f $j.Port, $name, $(if ($st -eq 'WARN') { '  ← не должен смотреть в интернет' }))
    } else {
        Write-Host ("  [ ---- ] {0,5}  {1,-14} закрыт" -f $j.Port, $name) -ForegroundColor DarkGray
    }
    $j.Client.Dispose()
}
Write-Host "`n  Открыто: $open из $($Ports.Count)" -ForegroundColor White
