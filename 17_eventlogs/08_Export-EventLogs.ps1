<#
.SYNOPSIS
    Сохранить журналы для расследования: System, Application, Security, PowerShell, Defender, RDP,
    планировщик + снимок системы (процессы, соединения, службы, автозапуск) → один zip-архив.

.DESCRIPTION
    ПЕРВОЕ ПРАВИЛО РАССЛЕДОВАНИЯ: СНАЧАЛА СОХРАНИ ДАННЫЕ
      Журналы перезаписываются по кругу, злоумышленник может их очистить, а перезагрузка стирает
      список процессов и соединений. Поэтому при подозрении на инцидент — сначала этот скрипт,
      потом всё остальное.

    ЧТО ПОЛУЧИТСЯ
      reports\export\<ПК>_<дата>.zip:
        *.evtx                — журналы (открываются двойным щелчком в Просмотре событий на любом ПК)
        processes.csv         — процессы с путями и командной строкой
        connections.csv       — сетевые соединения с процессами
        services.csv, tasks.csv, autoruns (реестр), systeminfo.txt, ipconfig.txt, users.txt

.PARAMETER Hours
    Экспортировать только события за последние N часов (0 = журналы целиком).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\08_Export-EventLogs.ps1               # всё целиком
        .\17_eventlogs\08_Export-EventLogs.ps1 -Hours 72     # только последние 3 суток (меньше размер)

    Права админа: НУЖНЫ (журнал Security).
    Архив может содержать личные данные (имена, IP, команды) — храни и передавай аккуратно.
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   Обычный размер архива: 20–300 МБ. Если журнал Security почти пустой (несколько КБ) при работающем ПК —
#   его недавно очищали (проверь 07_logs\04_log_cleared.ps1).
#   Открыть .evtx на другом ПК: eventvwr.msc → Действие → Открыть сохранённый журнал.
#   Или в PowerShell:  Get-WinEvent -Path .\Security.evtx -MaxEvents 50
# ═══════════════════════════════════════════════════════════════════════════════
param([int]$Hours = 0)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'EXPORT FOR INVESTIGATION' $(if ($Hours) { "Последние $Hours ч" } else { 'Журналы целиком' })
Assert-Admin -Require | Out-Null

$stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
$work = Join-Path $env:TEMP "export_$($env:COMPUTERNAME)_$stamp"
New-Item $work -ItemType Directory -Force | Out-Null

$logs = 'System', 'Application', 'Security',
        'Microsoft-Windows-PowerShell/Operational', 'Windows PowerShell',
        'Microsoft-Windows-Windows Defender/Operational',
        'Microsoft-Windows-TerminalServices-LocalSessionManager/Operational',
        'Microsoft-Windows-TerminalServices-RemoteConnectionManager/Operational',
        'Microsoft-Windows-TaskScheduler/Operational',
        'Microsoft-Windows-Sysmon/Operational'

Write-Section 'Журналы'
foreach ($l in $logs) {
    if (-not (Get-WinEvent -ListLog $l -ErrorAction SilentlyContinue)) { continue }
    $file = Join-Path $work (($l -replace '[/\\ ]', '_') + '.evtx')
    $wargs = @('epl', $l, $file)
    # XPath-фильтр по времени: timediff в миллисекундах
    if ($Hours) { $wargs += "/q:*[System[TimeCreated[timediff(@SystemTime) <= $($Hours * 3600000)]]]" }
    wevtutil @wargs 2>$null
    if (Test-Path $file) { Write-Status OK ('{0,-70} {1}' -f $l, (Format-Bytes (Get-Item $file).Length)) }
    else { Write-Status SKIP $l }
}

Write-Section 'Снимок системы'
$snap = [ordered]@{
    'processes.csv'   = { Get-CimInstance Win32_Process | Select-Object ProcessId, ParentProcessId, Name, ExecutablePath, CommandLine, CreationDate | Export-Csv $args[0] -NoTypeInformation -Encoding UTF8 }
    'connections.csv' = { Get-NetTCPConnection | Select-Object LocalAddress, LocalPort, RemoteAddress, RemotePort, State, OwningProcess, @{ N = 'Process'; E = { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).Path } }, CreationTime | Export-Csv $args[0] -NoTypeInformation -Encoding UTF8 }
    'services.csv'    = { Get-CimInstance Win32_Service | Select-Object Name, DisplayName, State, StartMode, StartName, PathName | Export-Csv $args[0] -NoTypeInformation -Encoding UTF8 }
    'tasks.csv'       = { Get-ScheduledTask | ForEach-Object { [pscustomobject]@{ Path = $_.TaskPath + $_.TaskName; State = $_.State; Author = $_.Author; Actions = (@($_.Actions) | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' ; ' } } | Export-Csv $args[0] -NoTypeInformation -Encoding UTF8 }
    'autoruns.txt'    = { 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' | ForEach-Object { "[$_]"; (Get-ItemProperty $_ -ErrorAction SilentlyContinue | Out-String) } | Out-File $args[0] -Encoding utf8 }
    'systeminfo.txt'  = { systeminfo | Out-File $args[0] -Encoding utf8 }
    'ipconfig.txt'    = { ipconfig /all | Out-File $args[0] -Encoding utf8; route print | Out-File $args[0] -Append -Encoding utf8; arp -a | Out-File $args[0] -Append -Encoding utf8 }
    'users.txt'       = { quser 2>&1 | Out-File $args[0] -Encoding utf8; Get-LocalUser | Format-Table Name, Enabled, LastLogon | Out-File $args[0] -Append -Encoding utf8; Get-LocalGroupMember -SID S-1-5-32-544 | Out-File $args[0] -Append -Encoding utf8 }
    'dns_cache.txt'   = { Get-DnsClientCache | Select-Object Entry, Data | Out-File $args[0] -Encoding utf8 }
}
foreach ($k in $snap.Keys) {
    try { & $snap[$k] (Join-Path $work $k); Write-Status OK $k } catch { Write-Status WARN "$k : $($_.Exception.Message)" }
}

$zip = Join-Path (Get-ReportDir 'export') "$($env:COMPUTERNAME)_$stamp.zip"
Compress-Archive -Path (Join-Path $work '*') -DestinationPath $zip -Force
Remove-Item $work -Recurse -Force
$hash = (Get-FileHash $zip).Hash
Write-Host ''
Write-Status OK "Архив: $zip ($(Format-Bytes (Get-Item $zip).Length))"
Write-Status INFO "SHA256 архива: $hash"
Write-Host '  Запиши хэш — по нему потом можно доказать, что архив не меняли.' -ForegroundColor DarkGray
