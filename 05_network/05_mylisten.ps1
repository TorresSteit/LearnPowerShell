<#
.SYNOPSIS
    Какие порты этот ПК слушает (ждёт подключений), какая программа и доступен ли порт со всей сети.

.DESCRIPTION
    LocalAddress 0.0.0.0 или ::  → порт доступен ВСЕМ в сети (выделено),
    127.0.0.1 / ::1               → только с этого ПК (безопасно).
    Порты 135/139/445 — нормальные службы Windows. Неожиданный слушающий порт
    (например, 4444, 5900 VNC, 3389 RDP, 8080) — повод разобраться.

.PARAMETER Udp
    Показать и UDP-порты.

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\05_network\05_mylisten.ps1
        .\05_network\05_mylisten.ps1 -Udp

    Права админа: желательно (иначе у части процессов не будет имени).
    Кто занял конкретный порт:  Get-NetTCPConnection -LocalPort 8080 -State Listen
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАК ПОНЯТЬ РЕЗУЛЬТАТ
#   НОРМАЛЬНО НА ЛЮБОМ WINDOWS
#     135 (RPC), 139/445 (SMB, общие папки), 5040, 7680 (доставка обновлений), 49664–49670 (службы Windows),
#     5985 (WinRM — если включал PowerShell Remoting)
#   НАДО ЗНАТЬ, ЗАЧЕМ ОТКРЫТ
#     3389 RDP — только если к этому ПК реально подключаются удалённо
#     22 SSH, 80/443/8080 — веб-сервер/разработка (Docker, IntelliJ, Node) — нормально у разработчика
#     3306/5432/1433 — база данных; не должна быть доступна со всей сети, если не нужно
#   ОПАСНО
#     ✖ 4444, 5555, 1337, 31337 — классические порты троянов/бэкдоров
#     ✖ 5900 VNC без пароля, 23 Telnet
#     ✖ Слушает «вся сеть» программа из Temp/AppData
#   ГЛАВНОЕ: «только этот ПК» (127.0.0.1) — безопасно. «Вся сеть» — смотри, кто и зачем.
# ═══════════════════════════════════════════════════════════════════════════
param([switch]$Udp)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'LISTENING PORTS' 'Какие порты открыты на этом ПК'

$known = @{ 135 = 'RPC'; 139 = 'NetBIOS'; 445 = 'SMB (шары)'; 3389 = 'RDP'; 5985 = 'WinRM'; 5986 = 'WinRM HTTPS'
            80 = 'HTTP'; 443 = 'HTTPS'; 22 = 'SSH'; 5900 = 'VNC'; 3306 = 'MySQL'; 5432 = 'PostgreSQL'; 1433 = 'MSSQL'
            8080 = 'HTTP-alt'; 7680 = 'Delivery Optimization'; 5040 = 'CDP (Windows)'; 53 = 'DNS'; 67 = 'DHCP'; 123 = 'NTP'; 5353 = 'mDNS'; 137 = 'NetBIOS' }
$risky = 3389, 5900, 22, 3306, 5432, 1433, 8080, 23, 21

$procs = @{}; Get-Process | ForEach-Object { $procs[$_.Id] = $_.ProcessName }     # PID → имя (быстрее, чем Get-Process в цикле)

function Show-Ports($title, $items) {
    Write-Section $title
    # Один порт может слушаться и на IPv4, и на IPv6 — схлопываем
    $items | Group-Object LocalPort, OwningProcess | ForEach-Object {
        $f = $_.Group[0]
        $addrs = $_.Group.LocalAddress
        $public = $addrs | Where-Object { $_ -in '0.0.0.0', '::' -or ($_ -notmatch '^(127\.|::1$)') }
        $name = $procs[[int]$f.OwningProcess]
        [pscustomobject]@{ Port = [int]$f.LocalPort; Proc = $(if ($name) { $name } else { "PID $($f.OwningProcess)" }); Public = [bool]$public; Addr = ($addrs | Select-Object -Unique) -join ', ' }
    } | Sort-Object Port | ForEach-Object {
        $svc = if ($known[$_.Port]) { $known[$_.Port] } else { '' }
        $color = if (-not $_.Public) { 'DarkGray' } elseif ($_.Port -in $risky) { 'Yellow' } elseif ($_.Port -ge 49152) { 'Gray' } else { 'White' }
        Write-Host ('  {0,6}  ' -f $_.Port) -ForegroundColor $color -NoNewline
        Write-Host ('{0,-24}' -f $_.Proc) -ForegroundColor $color -NoNewline
        Write-Host ('{0,-22}' -f $svc) -ForegroundColor Cyan -NoNewline
        Write-Host $(if ($_.Public) { 'вся сеть' } else { 'только этот ПК' }) -ForegroundColor $(if ($_.Public) { $color } else { 'DarkGray' })
    }
}

Show-Ports 'TCP' (Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue)
if ($Udp) { Show-Ports 'UDP' (Get-NetUDPEndpoint -ErrorAction SilentlyContinue) }

Write-Host ''
Write-Host '  Жёлтым — порты, которые не должны торчать наружу без необходимости.' -ForegroundColor DarkGray
Write-Host '  Порты 49152+ — временные (динамические) порты Windows, обычно это нормально.' -ForegroundColor DarkGray
