<#
.SYNOPSIS
    Активные соединения с внешним миром: какой процесс, куда, (опционально) какая страна.
    Исправлено: отсекаются ВСЕ частные сети; страна — только с -Geo и одним пакетным запросом
    (раньше был запрос на каждое соединение → лимит ip-api 45/мин и утечка адресов наружу).

    .\04_connections.ps1
    .\04_connections.ps1 -Geo

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\03_security\04_connections.ps1
        .\03_security\04_connections.ps1 -Geo        # + страна и организация по IP

    Права админа: не нужны.
    Справка:  Get-Help .\03_security\04_connections.ps1 -Full
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАК ПОНЯТЬ РЕЗУЛЬТАТ
#   НОРМАЛЬНО
#     ✔ Порт 443 (HTTPS) и 80 (HTTP) — почти весь интернет-трафик
#     ✔ Браузеры, Teams, Outlook, OneDrive, Defender (MsMpEng), svchost — к Microsoft/Google/Amazon/Cloudflare
#     ✔ Telegram, Zoom — к своим серверам, порты 443/5222/8801
#   ПОДОЗРИТЕЛЬНО
#     ⚠ Нестандартные порты: 4444, 1337, 6666–6669 (IRC-боты), 3333/14444 (майнинг-пулы), 9001 (Tor)
#     ⚠ powershell.exe, cmd.exe, rundll32.exe, mshta.exe, wscript.exe держат соединение наружу
#     ⚠ Программа из Temp/AppData соединяется со страной, с которой вы не работаете
#     ⚠ Много соединений от одного неизвестного процесса
#   ЧТО ДЕЛАТЬ
#     → Посмотреть путь процесса: (Get-Process -Id <PID>).Path
#     → Проверить IP: abuseipdb.com / virustotal.com
#     → Временно заблокировать: New-NetFirewallRule -DisplayName 'Block X' -Direction Outbound -RemoteAddress <IP> -Action Block
# ═══════════════════════════════════════════════════════════════════════════
param([switch]$Geo)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Section 'Внешние соединения'

function Test-PrivateIp([string]$ip) {
    $ip -match '^(10\.|127\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|0\.0\.0\.0|::1$|fe80:|fc|fd|::$)'
}

$procs = @{}; Get-Process | ForEach-Object { $procs[$_.Id] = $_ }
$conns = Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue |
    Where-Object { -not (Test-PrivateIp $_.RemoteAddress) } |
    ForEach-Object {
        $p = $procs[[int]$_.OwningProcess]
        [pscustomobject]@{
            Process = if ($p) { $p.ProcessName } else { "PID $($_.OwningProcess)" }
            Path    = if ($p) { $p.Path } else { '' }
            Remote  = $_.RemoteAddress
            Port    = $_.RemotePort
            Country = ''
        }
    } | Sort-Object Process, Remote -Unique

if (-not $conns) { Write-Status OK 'Внешних соединений нет'; return }

if ($Geo) {
    $ips = @($conns.Remote | Select-Object -Unique | Select-Object -First 100)
    try {
        $geo = Invoke-RestMethod -Uri 'http://ip-api.com/batch?fields=query,countryCode,org' -Method Post -Body (ConvertTo-Json @($ips)) -ContentType 'application/json'
        $map = @{}; foreach ($g in $geo) { $map[$g.query] = "$($g.countryCode) · $($g.org)" }
        foreach ($c in $conns) { $c.Country = $map[$c.Remote] }
    } catch { Write-Status WARN "Гео-запрос не удался: $($_.Exception.Message)" }
}

foreach ($c in $conns) {
    $susp = $c.Path -match '(?i)\\AppData\\|\\Temp\\|\\Users\\Public\\' -or $c.Port -notin 80, 443
    Write-Host ('  {0,-22}' -f $c.Process) -ForegroundColor $(if ($susp) { 'Yellow' } else { 'White' }) -NoNewline
    Write-Host ('{0,-40}' -f "$($c.Remote):$($c.Port)") -ForegroundColor Cyan -NoNewline
    Write-Host $c.Country -ForegroundColor DarkGray
}
Write-Host "`n  Жёлтым — нестандартный порт или программа из AppData/Temp: стоит проверить." -ForegroundColor DarkGray
