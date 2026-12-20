<#
.SYNOPSIS
    Что «закрепилось» в системе за последние дни: новые службы (7045), новые задачи планировщика (106/4698),
    изменённые задачи — с путём к файлу и проверкой подписи.

.DESCRIPTION
    ЗАЧЕМ
      Вредоносу мало запуститься — ему нужно переживать перезагрузку. Два самых частых способа:
      установить СЛУЖБУ или создать ЗАДАЧУ ПЛАНИРОВЩИКА. Windows записывает оба факта в журнал.
      Этот скрипт показывает всё новое за N дней — если ты ничего не ставил, список должен быть коротким
      и состоять из обновлялок (Google, Edge, Adobe, драйверы).

.PARAMETER Days
    За сколько дней (по умолчанию 14).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\02_Get-NewServicesAndTasks.ps1
        .\17_eventlogs\02_Get-NewServicesAndTasks.ps1 -Days 60

    Права админа: желательно (журнал задач читается и без, Security — только админ).
    Удалить подозрительную службу (после проверки!):  sc.exe delete <имя>
    Отключить задачу:                                  Disable-ScheduledTask -TaskName '<имя>'
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   НОРМАЛЬНО: GoogleUpdater, MicrosoftEdgeUpdate, Adobe, OneDrive, драйверы (Intel, Realtek, NVIDIA),
#              службы программ, которые ты сам ставил (Docker, VMware, Zoom), подписанные производителем.
#   ПОДОЗРИТЕЛЬНО:
#     ✖ Служба/задача запускает файл из Temp, AppData, ProgramData\<случайная папка>, Users\Public
#     ✖ Запускает powershell.exe / cmd.exe / mshta / rundll32 / regsvr32 с длинными аргументами (особенно -enc)
#     ✖ Случайное имя службы (8 случайных букв) или имя «под Microsoft» без подписи Microsoft
#     ✖ Файл не подписан
#   Служба PSEXESVC — кто-то запускал PsExec на этом ПК (админ или атакующий — выясни, кто).
# ═══════════════════════════════════════════════════════════════════════════════
param([int]$Days = 14)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'NEW SERVICES & TASKS' "Что появилось за $Days дн."
Assert-Admin | Out-Null
$start = (Get-Date).AddDays(-$Days)

function Get-ExeFromCommand([string]$cmd) {
    if (-not $cmd) { return $null }
    $c = [Environment]::ExpandEnvironmentVariables($cmd.Trim())
    if ($c -match '^"([^"]+)"') { return $Matches[1] }
    if ($c -match '^(.+?\.(exe|dll|sys|bat|cmd|ps1))') { return $Matches[1] }
    ($c -split ' ')[0]
}
function Show-Item($time, $kind, $name, $cmd, $who) {
    $exe = Get-ExeFromCommand $cmd
    if ($exe -match '^\\SystemRoot\\') { $exe = $exe -replace '^\\SystemRoot', $env:windir }
    if ($exe -match '^system32\\') { $exe = Join-Path $env:windir $exe }
    $sig = if ($exe -and (Test-Path -LiteralPath $exe -ErrorAction SilentlyContinue)) { Get-AuthenticodeSignature -LiteralPath $exe -ErrorAction SilentlyContinue } else { $null }
    $signer = if ($sig -and $sig.SignerCertificate) { $sig.SignerCertificate.Subject -replace '^CN="?([^",]+).*', '$1' } else { '' }
    $bad = $cmd -match '(?i)\\Temp\\|\\AppData\\|\\Users\\Public\\|powershell.*-e(nc)?\s|mshta|regsvr32|rundll32.*http|cmd(\.exe)? /c' -or ($sig -and $sig.Status -ne 'Valid')
    $color = if ($bad) { 'Red' } elseif (-not $sig) { 'Yellow' } else { 'Gray' }

    Write-Host ''
    Write-Host ('  {0:dd.MM.yyyy HH:mm}  ' -f $time) -ForegroundColor DarkGray -NoNewline
    Write-Host "$kind  " -ForegroundColor Cyan -NoNewline
    Write-Host $name -ForegroundColor $color
    Write-Host "      команда: $cmd" -ForegroundColor DarkGray
    if ($who) { Write-Host "      от: $who" -ForegroundColor DarkGray }
    Write-Host '      подпись: ' -ForegroundColor DarkGray -NoNewline
    if ($sig) { Write-Host "$($sig.Status) $signer" -ForegroundColor $(if ($sig.Status -eq 'Valid') { 'Green' } else { 'Red' }) }
    else { Write-Host 'файл не найден' -ForegroundColor Yellow }
    return [bool]$bad
}

$sus = 0
Write-Section 'Новые службы (System, событие 7045)'
$svc = @(Get-WinEventSafe -Filter @{ LogName = 'System'; Id = 7045; StartTime = $start })
foreach ($e in ($svc | Sort-Object TimeCreated)) {
    $d = Get-EventData $e
    if (Show-Item $e.TimeCreated 'СЛУЖБА' $d.ServiceName $d.ImagePath $d.AccountName) { $sus++ }
}
if (-not $svc) { Write-Status OK 'Новых служб не устанавливалось' }

Write-Section 'Новые и изменённые задачи (TaskScheduler 106/140)'
$tasks = @(Get-WinEventSafe -Filter @{ LogName = 'Microsoft-Windows-TaskScheduler/Operational'; Id = 106, 140; StartTime = $start })
$seen = @{}
foreach ($e in ($tasks | Sort-Object TimeCreated -Descending)) {
    $d = Get-EventData $e
    $tn = $d.TaskName
    if ($seen[$tn]) { continue }; $seen[$tn] = $true
    $t = Get-ScheduledTask | Where-Object { ($_.TaskPath + $_.TaskName) -eq $tn } | Select-Object -First 1
    $cmd = if ($t) { (@($t.Actions) | ForEach-Object { "`"$($_.Execute)`" $($_.Arguments)" }) -join ' ; ' } else { '(задача уже удалена)' }
    $kind = if ($e.Id -eq 106) { 'ЗАДАЧА+' } else { 'ЗАДАЧА✎' }
    if (Show-Item $e.TimeCreated $kind $tn $cmd $d.UserContext) { $sus++ }
}
if (-not $tasks) { Write-Status INFO 'Журнал задач пуст или выключен (включить: wevtutil sl Microsoft-Windows-TaskScheduler/Operational /e:true)' }

Write-Host ''
if ($sus) { Write-Status WARN "Подозрительных (красных): $sus — проверь путь, подпись, хэш на virustotal.com" }
else { Write-Status OK 'Ничего подозрительного' }
