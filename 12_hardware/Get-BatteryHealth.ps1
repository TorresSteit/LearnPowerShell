<#
.SYNOPSIS
    Износ батареи ноутбука: заводская ёмкость vs текущая, циклы зарядки. Плюс полный HTML-отчёт Windows.

.DESCRIPTION
    Использует встроенный powercfg /batteryreport. Админ не нужен.
    На ПК без батареи пишет SKIP.

.EXAMPLE
    .\Get-BatteryHealth.ps1
.EXAMPLE
    .\Get-BatteryHealth.ps1 -ComputerName LAPTOP-01,LAPTOP-02 -Credential (Get-Credential)
.EXAMPLE
    .\Get-BatteryHealth.ps1 -OpenWindowsReport     # открыть подробный отчёт Windows (графики разряда)

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\12_hardware\Get-BatteryHealth.ps1
        .\12_hardware\Get-BatteryHealth.ps1 -OpenWindowsReport   # подробный отчёт Windows с графиками

    Права админа: не нужны.
    Справка:  Get-Help .\12_hardware\Get-BatteryHealth.ps1 -Full
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName,
    [string]$ListPath,
    [pscredential]$Credential,
    [int]$WarnHealthPct = 70,
    [int]$FailHealthPct = 50,
    [switch]$OpenWindowsReport,
    [switch]$Open,
    [switch]$NoReport,
    [switch]$PassThru
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
$targets = Get-TargetComputers -ComputerName $ComputerName -ListPath $ListPath
Write-Banner 'BATTERY HEALTH' "Батареи ноутбуков · ПК: $(@($targets).Count)"

$collector = {
    if (-not (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)) { return [pscustomobject]@{ NoBattery = $true } }
    $xmlPath = Join-Path $env:TEMP 'battery_report.xml'
    powercfg /batteryreport /xml /output $xmlPath | Out-Null
    [xml]$x = Get-Content $xmlPath -Raw
    foreach ($b in @($x.BatteryReport.Batteries.Battery)) {
        [pscustomobject]@{
            NoBattery = $false
            Name      = ("$($b.Manufacturer) $($b.Id)").Trim()
            Design    = [double]$b.DesignCapacity
            Full      = [double]$b.FullChargeCapacity
            Cycles    = $b.CycleCount
            Model     = (Get-CimInstance Win32_ComputerSystem).Model
        }
    }
    Remove-Item $xmlPath -ErrorAction SilentlyContinue
}

$results = New-Object System.Collections.Generic.List[object]
foreach ($b in (Invoke-Remote -ScriptBlock $collector -ComputerName $targets -Credential $Credential)) {
    if ($b.PSObject.Properties['Status']) { $results.Add($b); continue }
    if ($b.NoBattery) { $results.Add((New-CheckResult -Computer $b.Computer -Category 'Батарея' -Check 'Батарея' -Status SKIP -Value 'нет (стационарный ПК)')); continue }

    $pct = if ($b.Design) { [Math]::Round($b.Full / $b.Design * 100) } else { 0 }
    $bar = ('█' * [Math]::Round($pct / 10)).PadRight(10, '░')
    $st = if ($pct -lt $FailHealthPct) { 'FAIL' } elseif ($pct -lt $WarnHealthPct) { 'WARN' } else { 'OK' }
    $cat = "Батарея · $($b.Model)"
    $results.Add((New-CheckResult -Computer $b.Computer -Category $cat -Check "Здоровье: $($b.Name)" -Status $st -Value "$bar $pct%" `
        -Details ("Сейчас {0:N0} мВт·ч из заводских {1:N0}" -f $b.Full, $b.Design) -Fix 'Заказать новую батарею (модель — в отчёте powercfg)'))
    if ($b.Cycles) {
        $results.Add((New-CheckResult -Computer $b.Computer -Category $cat -Check 'Циклы зарядки' -Status $(if ([int]$b.Cycles -gt 800) { 'WARN' } else { 'INFO' }) -Value "$($b.Cycles)"))
    }
}

$results | Write-CheckResult -GroupByComputer:(@($targets).Count -gt 1)
Write-CheckSummary $results

if ($OpenWindowsReport) {
    $html = Join-Path (Get-ReportDir 'battery') 'windows_battery_report.html'
    powercfg /batteryreport /output $html | Out-Null
    Invoke-Item $html
}
if (-not $NoReport) { Export-CheckReport -Results $results -Name 'battery' -Title 'Батареи ноутбуков' -Subtitle 'EHOSS · Battery Health' -Open:$Open | Out-Null }
if ($PassThru) { $results }
