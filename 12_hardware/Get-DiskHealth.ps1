<#
.SYNOPSIS
    Здоровье физических дисков: статус, SMART-прогноз отказа, износ SSD, температура, ошибки, часы работы.

.DESCRIPTION
    Счётчики надёжности (износ, температура, ошибки) и SMART видны только от администратора.
    Помогает поймать умирающий диск ДО того, как он умрёт.

.EXAMPLE
    .\Get-DiskHealth.ps1
.EXAMPLE
    .\Get-DiskHealth.ps1 -ListPath ..\computers.txt -Credential (Get-Credential) -Open

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\12_hardware\Get-DiskHealth.ps1 -Open

    Права админа: НУЖНЫ для SMART, износа и температуры.
    Справка:  Get-Help .\12_hardware\Get-DiskHealth.ps1 -Full
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАК ПОНЯТЬ РЕЗУЛЬТАТ
#   Состояние Healthy                  — хорошо. Warning/Unhealthy — бэкап СЕГОДНЯ и замена.
#   Износ SSD (Wear)                   — 0–50% хорошо, 50–80% следить, 80%+ готовить замену, 100% — ресурс исчерпан
#   Температура SSD/HDD                — до 45°C отлично, 45–55°C нормально, 55–65°C жарко, 65°C+ перегрев
#   Температура NVMe под нагрузкой     — до 70°C допустимо
#   Неисправимые ошибки чтения/записи  — должно быть 0. Любое число > 0 и растёт — диск умирает
#   Наработка HDD                      — 3–5 лет (26 000–44 000 ч) средний срок; старше 5 лет — менять планово
# ═══════════════════════════════════════════════════════════════════════════
[CmdletBinding()]
param(
    [string[]]$ComputerName,
    [string]$ListPath,
    [pscredential]$Credential,
    [int]$TempWarn = 55,
    [int]$WearWarn = 80,
    [switch]$Open,
    [switch]$NoReport,
    [switch]$Quiet,
    [switch]$PassThru
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
$targets = Get-TargetComputers -ComputerName $ComputerName -ListPath $ListPath
if (-not $Quiet) { Write-Banner 'DISK HEALTH' "Физические диски · ПК: $(@($targets).Count)"; Assert-Admin | Out-Null }

$collector = {
    $smart = @{}
    try {
        Get-CimInstance -Namespace root/wmi -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction Stop |
            ForEach-Object { $smart[$_.InstanceName] = $_.PredictFailure }
    } catch { }
    $anyPredict = ($smart.Values | Where-Object { $_ }).Count

    foreach ($d in Get-PhysicalDisk -ErrorAction SilentlyContinue) {
        $rc = $null
        try { $rc = $d | Get-StorageReliabilityCounter -ErrorAction Stop } catch { }
        [pscustomobject]@{
            Name         = $d.FriendlyName
            Serial       = "$($d.SerialNumber)".Trim()
            Media        = "$($d.MediaType)"
            Bus          = "$($d.BusType)"
            Size         = [double]$d.Size
            Health       = "$($d.HealthStatus)"
            Operational  = ($d.OperationalStatus -join ', ')
            Wear         = $(if ($rc) { $rc.Wear } else { $null })
            Temp         = $(if ($rc) { $rc.Temperature } else { $null })
            TempMax      = $(if ($rc) { $rc.TemperatureMax } else { $null })
            ReadErrors   = $(if ($rc) { $rc.ReadErrorsUncorrected } else { $null })
            WriteErrors  = $(if ($rc) { $rc.WriteErrorsUncorrected } else { $null })
            Hours        = $(if ($rc) { $rc.PowerOnHours } else { $null })
            Counters     = [bool]$rc
            SmartAny     = $anyPredict
            SmartRead    = $smart.Count -gt 0
        }
    }
}

$results = New-Object System.Collections.Generic.List[object]
foreach ($d in (Invoke-Remote -ScriptBlock $collector -ComputerName $targets -Credential $Credential)) {
    if ($d.PSObject.Properties['Status']) { $results.Add($d); continue }
    $cat = "{0} · {1} {2} · {3}" -f $d.Name, $d.Media, $d.Bus, (Format-Bytes $d.Size)
    $add = { param($chk, $st, $val, $det = '', $fix = '')
        $results.Add((New-CheckResult -Computer $d.Computer -Category $cat -Check $chk -Status $st -Value $val -Details $det -Fix $fix)) }

    $st = switch ($d.Health) { 'Healthy' { 'OK' } 'Warning' { 'WARN' } 'Unhealthy' { 'FAIL' } default { 'INFO' } }
    & $add 'Состояние' $st "$($d.Health) / $($d.Operational)" "S/N: $($d.Serial)" 'Сделать бэкап и заменить диск'

    if ($d.SmartRead) {
        if ($d.SmartAny) { & $add 'SMART: прогноз отказа (по ПК)' FAIL 'есть диск на грани' 'SMART сообщает PredictFailure хотя бы для одного диска этого ПК; виновник — тот, у кого Состояние ≠ Healthy или растут ошибки' 'СРОЧНО бэкап и замена' }
        else { & $add 'SMART: прогноз отказа' OK 'нет' }
    }

    if (-not $d.Counters) { & $add 'Счётчики (износ/темп./ошибки)' SKIP 'нужен админ или не поддерживается'; continue }

    if ($null -ne $d.Wear -and $d.Media -eq 'SSD') {
        $st = if ($d.Wear -ge 95) { 'FAIL' } elseif ($d.Wear -ge $WearWarn) { 'WARN' } else { 'OK' }
        & $add 'Износ SSD' $st "$($d.Wear)%" 'Сколько ресурса записи уже израсходовано' 'Запланировать замену'
    }
    if ($d.Temp) {
        $st = if ($d.Temp -ge $TempWarn + 10) { 'FAIL' } elseif ($d.Temp -ge $TempWarn) { 'WARN' } else { 'OK' }
        & $add 'Температура' $st ("{0}°C (макс. {1}°C)" -f $d.Temp, $d.TempMax) '' 'Проверить охлаждение и пыль'
    }
    $err = [int]$d.ReadErrors + [int]$d.WriteErrors
    if ($null -ne $d.ReadErrors -or $null -ne $d.WriteErrors) {
        $st = if ($err -gt 0) { 'WARN' } else { 'OK' }
        & $add 'Неисправимые ошибки чтения/записи' $st "$err" '' 'Проверить chkdsk /scan, следить за ростом'
    }
    if ($d.Hours) {
        $years = [Math]::Round($d.Hours / 8760, 1)
        $st = if ($d.Media -eq 'HDD' -and $years -ge 5) { 'WARN' } else { 'INFO' }
        & $add 'Наработка' $st "$($d.Hours) ч (~$years лет)" '' 'HDD старше 5 лет — кандидат на замену'
    }
}

if (-not $Quiet) {
    $results | Write-CheckResult -GroupByComputer:(@($targets).Count -gt 1)
    Write-CheckSummary $results
}
if (-not $NoReport) { Export-CheckReport -Results $results -Name 'disks' -Title 'Здоровье дисков' -Subtitle 'EHOSS · Disk Health' -Open:$Open | Out-Null }
if ($PassThru) { $results }
