<#
.SYNOPSIS
    Ежедневная проверка здоровья ПК: диски, память, CPU, аптайм, перезагрузка, обновления, службы, ошибки.

.DESCRIPTION
    Работает на этом ПК или на списке ПК по сети (WinRM). На проверяемых ПК ничего не меняет.
    Пороги берутся из config.psd1 (раздел HealthCheck), иначе — значения по умолчанию.

.EXAMPLE
    .\Invoke-HealthCheck.ps1                          # этот ПК
.EXAMPLE
    .\Invoke-HealthCheck.ps1 -ComputerName PC-01,PC-02 -Credential (Get-Credential) -Open
.EXAMPLE
    .\Invoke-HealthCheck.ps1 -ListPath ..\computers.txt   # все ПК из списка

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\09_healthcheck\Invoke-HealthCheck.ps1 -Open
        .\09_healthcheck\Invoke-HealthCheck.ps1 -ListPath .\computers.txt -Credential (Get-Credential) -Open

    Права админа: желательно (иначе связь с доменом = SKIP).
    Справка:  Get-Help .\09_healthcheck\Invoke-HealthCheck.ps1 -Full
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# НОРМЫ, ПО КОТОРЫМ СКРИПТ СТАВИТ OK / WARN / FAIL (меняются в config.psd1)
#   Диск            OK > 15% свободно · WARN 5–15% · FAIL < 5%
#   Память          WARN если занято 90%+ в момент проверки
#   CPU             WARN если 90%+ (разовый пик — не страшно, смотри повторяемость)
#   Аптайм          WARN если без перезагрузки > 30 дней (обновления не применяются)
#   Обновления      OK < 35 дней · WARN 35–60 · FAIL > 60 дней (Microsoft выпускает их каждый второй вторник)
#   Ошибки журнала  INFO 1–9 · WARN 10+ за сутки
#   Связь с доменом FAIL = ПК «выпал» из домена, пользователи не смогут войти доменной учёткой
# ═══════════════════════════════════════════════════════════════════════════
[CmdletBinding()]
param(
    [string[]]$ComputerName,
    [string]$ListPath,
    [pscredential]$Credential,
    [switch]$Open,
    [switch]$NoReport,
    [switch]$Quiet,
    [switch]$PassThru
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

$cfg = (Get-KitConfig).HealthCheck
if (-not $cfg) { $cfg = @{} }
$T = @{
    DiskWarnPct    = 15;  DiskFailPct    = 5
    RamWarnPct     = 90;  CpuWarnPct     = 90
    UptimeWarnDays = 30
    UpdateWarnDays = 35;  UpdateFailDays = 60
    ErrorsWarn     = 10
    IgnoreServices = @('gupdate', 'gupdatem', 'edgeupdate', 'MapsBroker', 'sppsvc', 'RemoteRegistry',
                       'TrustedInstaller', 'UsoSvc', 'BITS', 'wuauserv', 'DoSvc', 'ShellHWDetection',
                       'CDPSvc', 'WbioSrvc', 'GoogleUpdaterService*', 'GoogleUpdaterInternalService*',
                       'MicrosoftEdgeElevationService', 'tiledatamodelsvc', 'stisvc', 'WSearch', 'clr_optimization*')
}
foreach ($k in @($cfg.Keys)) { $T[$k] = $cfg[$k] }

$targets = Get-TargetComputers -ComputerName $ComputerName -ListPath $ListPath
if (-not $Quiet) { Write-Banner 'HEALTH CHECK' "Проверка здоровья · ПК: $(@($targets).Count)" }

# ── Сбор сырых данных (этот блок выполняется НА проверяемом ПК) ──────────────
$collector = {
    $d = [ordered]@{}
    $os = Get-CimInstance Win32_OperatingSystem
    $d.OS        = "$($os.Caption) ($($os.BuildNumber))"
    $d.BootTime  = $os.LastBootUpTime
    $d.RamTotal  = [double]$os.TotalVisibleMemorySize * 1KB
    $d.RamFree   = [double]$os.FreePhysicalMemory * 1KB
    $d.Cpu       = (Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average
    $d.Disks     = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' |
                     Select-Object DeviceID, VolumeName, Size, FreeSpace)

    $reboot = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $reboot += 'CBS' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $reboot += 'Windows Update' }
    try {
        $pfro = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction Stop
        if ($pfro.PendingFileRenameOperations) { $reboot += 'Переименование файлов' }
    } catch { }
    $d.Reboot = $reboot

    $d.LastUpdate = $null
    try {
        $au = New-Object -ComObject Microsoft.Update.AutoUpdate
        $d.LastUpdate = $au.Results.LastInstallationSuccessDate
    } catch { }
    if (-not $d.LastUpdate -or $d.LastUpdate.Year -lt 2000) {
        $d.LastUpdate = Get-CimInstance Win32_QuickFixEngineering -ErrorAction SilentlyContinue |
            Where-Object InstalledOn | Sort-Object InstalledOn -Descending |
            Select-Object -First 1 -ExpandProperty InstalledOn
    }

    $d.StoppedAuto = @(Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State<>'Running'" |
                       Select-Object Name, DisplayName)

    $d.Errors = @()
    $d.ErrorsReadable = $true
    try {
        $d.Errors = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2; StartTime = (Get-Date).AddDays(-1) } -ErrorAction Stop |
                      Group-Object ProviderName | Sort-Object Count -Descending |
                      Select-Object Count, Name -First 5)
    } catch {
        if ($_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound') { $d.ErrorsReadable = $false }
    }

    $d.Domain = (Get-CimInstance Win32_ComputerSystem).PartOfDomain
    $d.SecureChannel = $null
    if ($d.Domain) { try { $d.SecureChannel = Test-ComputerSecureChannel -ErrorAction Stop } catch { } }

    [pscustomobject]$d
}

# ── Оценка (выполняется здесь, превращает сырые данные в OK/WARN/FAIL) ───────
$results = New-Object System.Collections.Generic.List[object]
foreach ($raw in (Invoke-Remote -ScriptBlock $collector -ComputerName $targets -Credential $Credential)) {
    if ($raw.PSObject.TypeNames -contains 'SysAdminKit.CheckResult' -or $raw.PSObject.Properties['Status']) { $results.Add($raw); continue }
    $pc = $raw.Computer
    $add = { param($cat, $chk, $st, $val, $det = '', $fix = '')
        $results.Add((New-CheckResult -Computer $pc -Category $cat -Check $chk -Status $st -Value $val -Details $det -Fix $fix)) }

    # Система
    & $add 'Система' 'ОС' INFO $raw.OS
    $up = (Get-Date) - $raw.BootTime
    $upTxt = '{0} дн. {1} ч.' -f [int][Math]::Floor($up.TotalDays), $up.Hours
    if ($up.TotalDays -gt $T.UptimeWarnDays) {
        & $add 'Система' 'Аптайм' WARN $upTxt "Без перезагрузки дольше $($T.UptimeWarnDays) дней" 'Перезагрузить в нерабочее время'
    } else { & $add 'Система' 'Аптайм' OK $upTxt }

    if ($raw.Reboot.Count) {
        & $add 'Система' 'Ожидает перезагрузку' WARN 'да' ("Причина: " + ($raw.Reboot -join ', ')) 'Перезагрузить, иначе обновления не применятся'
    } else { & $add 'Система' 'Ожидает перезагрузку' OK 'нет' }

    if ($raw.Domain) {
        if ($raw.SecureChannel -eq $false) {
            & $add 'Система' 'Связь с доменом' FAIL 'сломана' 'Доверие ПК ↔ домен нарушено' 'Test-ComputerSecureChannel -Repair -Credential DOMAIN\admin'
        } elseif ($raw.SecureChannel) { & $add 'Система' 'Связь с доменом' OK 'в порядке' }
        else { & $add 'Система' 'Связь с доменом' SKIP 'нужен админ' }
    }

    # Ресурсы
    $ramPct = [Math]::Round(100 - ($raw.RamFree / $raw.RamTotal * 100))
    $ramTxt = '{0}% из {1}' -f $ramPct, (Format-Bytes $raw.RamTotal)
    if ($ramPct -ge $T.RamWarnPct) { & $add 'Ресурсы' 'Память' WARN $ramTxt 'Память почти закончилась' 'Посмотреть топ процессов: 01_pipeline\02_top_memory.ps1' }
    else { & $add 'Ресурсы' 'Память' OK $ramTxt }

    if ($raw.Cpu -ge $T.CpuWarnPct) { & $add 'Ресурсы' 'Загрузка CPU' WARN "$($raw.Cpu)%" 'Высокая загрузка в момент проверки' }
    else { & $add 'Ресурсы' 'Загрузка CPU' OK "$($raw.Cpu)%" }

    foreach ($dk in $raw.Disks) {
        if (-not $dk.Size) { continue }
        $pct = [Math]::Round($dk.FreeSpace / $dk.Size * 100)
        $txt = '{0}% свободно ({1} из {2})' -f $pct, (Format-Bytes $dk.FreeSpace), (Format-Bytes $dk.Size)
        $st = if ($pct -lt $T.DiskFailPct) { 'FAIL' } elseif ($pct -lt $T.DiskWarnPct) { 'WARN' } else { 'OK' }
        $diskName = ("Диск $($dk.DeviceID) $($dk.VolumeName)").Trim()
        & $add 'Ресурсы' $diskName $st $txt '' 'Очистка: cleanmgr /sagerun, 04_maintenance\01_bigfiles.ps1'
    }

    # Обновления
    if ($raw.LastUpdate) {
        $age = [int]((Get-Date) - [datetime]$raw.LastUpdate).TotalDays
        $txt = '{0:dd.MM.yyyy} ({1} дн. назад)' -f [datetime]$raw.LastUpdate, $age
        $st = if ($age -gt $T.UpdateFailDays) { 'FAIL' } elseif ($age -gt $T.UpdateWarnDays) { 'WARN' } else { 'OK' }
        & $add 'Обновления' 'Последнее обновление' $st $txt '' 'Параметры → Центр обновления Windows → Проверить'
    } else { & $add 'Обновления' 'Последнее обновление' WARN 'неизвестно' 'Не удалось определить дату' }

    # Службы
    $stopped = @($raw.StoppedAuto | Where-Object {
        $n = $_.Name; -not ($T.IgnoreServices | Where-Object { $n -like $_ })
    })
    if ($stopped.Count) {
        & $add 'Службы' 'Автозапуск, но остановлены' WARN "$($stopped.Count) шт." (($stopped | Select-Object -First 6 | ForEach-Object { $_.DisplayName }) -join ', ') `
            'Start-Service <имя>; если так и задумано — добавь в IgnoreServices в config.psd1'
    } else { & $add 'Службы' 'Автозапуск, но остановлены' OK 'нет' }

    # Журнал
    if (-not $raw.ErrorsReadable) {
        & $add 'Журнал System' 'Ошибки за 24 ч' SKIP 'нет доступа к журналу'
    } else {
        $cnt = ($raw.Errors | Measure-Object Count -Sum).Sum
        if (-not $cnt) { $cnt = 0 }
        $top = ($raw.Errors | ForEach-Object { "$($_.Name) ×$($_.Count)" }) -join ', '
        $st = if ($cnt -ge $T.ErrorsWarn) { 'WARN' } elseif ($cnt -gt 0) { 'INFO' } else { 'OK' }
        & $add 'Журнал System' 'Ошибки за 24 ч' $st "$cnt" $top 'Подробно: 07_logs\01_errors.ps1'
    }
}

# ── Вывод ────────────────────────────────────────────────────────────────────
if (-not $Quiet) {
    $results | Write-CheckResult -GroupByComputer:(@($targets).Count -gt 1)
    Write-CheckSummary $results
}
if (-not $NoReport) {
    Export-CheckReport -Results $results -Name 'healthcheck' -Title 'Проверка здоровья ПК' -Subtitle 'EHOSS · Health Check' -Open:$Open | Out-Null
}
if ($PassThru) { $results }
