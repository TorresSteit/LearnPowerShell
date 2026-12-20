<#
.SYNOPSIS
    Здоровье сервера Dell PowerEdge через iDRAC (Redfish API): система, CPU, память, диски RAID,
    блоки питания, вентиляторы, температуры, потребление, свежие события SEL.

.DESCRIPTION
    Ничего не меняет на сервере — только GET-запросы.
    Лучше завести в iDRAC отдельного пользователя с ролью «Read Only» для мониторинга.
    Адрес iDRAC можно положить в config.psd1 → Hardware.IdracHost.

.EXAMPLE
    .\Get-IdracHealth.ps1 -IdracHost 10.10.10.20 -Credential (Get-Credential) -Open

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\12_hardware\Get-IdracHealth.ps1 -IdracHost 10.10.10.20 -Credential (Get-Credential) -Open

    Права админа: не нужны (нужна учётка iDRAC).
    Справка:  Get-Help .\12_hardware\Get-IdracHealth.ps1 -Full
#>
[CmdletBinding()]
param(
    [string]$IdracHost,
    [Parameter(Mandatory)][pscredential]$Credential,
    [int]$SelDays = 7,
    [switch]$Open,
    [switch]$NoReport,
    [switch]$Quiet,
    [switch]$PassThru
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
if (-not $IdracHost) { $IdracHost = (Get-KitConfig).Hardware.IdracHost }
if (-not $IdracHost) { throw 'Укажи -IdracHost или Hardware.IdracHost в config.psd1' }
if (-not $Quiet) { Write-Banner 'iDRAC / DELL SERVER' "Redfish · $IdracHost" }

# iDRAC обычно с самоподписанным сертификатом
$irm = @{ Credential = $Credential; Method = 'Get'; ErrorAction = 'Stop'; TimeoutSec = 30 }
if ($PSVersionTable.PSVersion.Major -ge 6) {
    $irm.SkipCertificateCheck = $true
} else {
    if (-not ('TrustAllCertsPolicy' -as [type])) {
        Add-Type @'
using System.Net; using System.Security.Cryptography.X509Certificates;
public class TrustAllCertsPolicy : ICertificatePolicy {
    public bool CheckValidationResult(ServicePoint s, X509Certificate c, WebRequest r, int p) { return true; }
}
'@
    }
    [Net.ServicePointManager]::CertificatePolicy = New-Object TrustAllCertsPolicy
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
}
$base = "https://$IdracHost"
function Get-Rf([string]$path) { Invoke-RestMethod -Uri ($base + $path) @irm }
function Map-Health($h) { switch ("$h") { 'OK' { 'OK' } 'Warning' { 'WARN' } 'Critical' { 'FAIL' } default { 'INFO' } } }

$results = New-Object System.Collections.Generic.List[object]
$srv = $IdracHost
$add = { param($cat, $chk, $st, $val, $det = '', $fix = '')
    $results.Add((New-CheckResult -Computer $srv -Category $cat -Check $chk -Status $st -Value $val -Details $det -Fix $fix)) }

try {
    $sys = Get-Rf '/redfish/v1/Systems/System.Embedded.1'
} catch {
    Write-Status FAIL "Нет ответа от iDRAC: $($_.Exception.Message)"; return
}
$srv = "$($sys.Model) · $($sys.SKU)"

# ── Система ──────────────────────────────────────────────────────────────────
& $add 'Система' 'Общее здоровье' (Map-Health $sys.Status.HealthRollup) "$($sys.Status.HealthRollup)" '' 'Смотри детали ниже и Lifecycle Log в iDRAC'
& $add 'Система' 'Питание' $(if ($sys.PowerState -eq 'On') { 'OK' } else { 'WARN' }) "$($sys.PowerState)"
& $add 'Система' 'Service Tag / BIOS' INFO "$($sys.SKU) · BIOS $($sys.BiosVersion)"
& $add 'Система' 'Процессоры' (Map-Health $sys.ProcessorSummary.Status.HealthRollup) "$($sys.ProcessorSummary.Count) × $($sys.ProcessorSummary.Model)"
& $add 'Система' 'Память' (Map-Health $sys.MemorySummary.Status.HealthRollup) "$($sys.MemorySummary.TotalSystemMemoryGiB) GiB · $($sys.MemorySummary.Status.HealthRollup)" '' 'Проверь схему установки модулей (Dell: заполнять по парам/по каналам)'

# ── Хранилище ────────────────────────────────────────────────────────────────
try {
    $storage = Get-Rf '/redfish/v1/Systems/System.Embedded.1/Storage'
    foreach ($m in $storage.Members) {
        $ctl = Get-Rf $m.'@odata.id'
        if (-not $ctl.Drives -or $ctl.Drives.Count -eq 0) { continue }
        & $add 'Хранилище' "Контроллер: $($ctl.Name)" (Map-Health $ctl.Status.HealthRollup) "$($ctl.Status.HealthRollup)"
        foreach ($dref in $ctl.Drives) {
            $dr = Get-Rf $dref.'@odata.id'
            $val = "{0} · {1} · {2}" -f $dr.MediaType, (Format-Bytes $dr.CapacityBytes), $dr.Status.Health
            $det = "S/N $($dr.SerialNumber) · $($dr.Model)"
            $st = Map-Health $dr.Status.Health
            if ($dr.FailurePredicted) { $st = 'FAIL'; $det += ' · ПРОГНОЗ ОТКАЗА' }
            if ($null -ne $dr.PredictedMediaLifeLeftPercent) {
                $det += " · ресурс $($dr.PredictedMediaLifeLeftPercent)%"
                if ($dr.PredictedMediaLifeLeftPercent -lt 10 -and $st -eq 'OK') { $st = 'WARN' }
            }
            & $add 'Хранилище' $dr.Name $st $val $det 'Замена по гарантии Dell ProSupport / реселлер'
        }
    }
} catch { & $add 'Хранилище' 'Диски' SKIP 'не удалось прочитать' $_.Exception.Message }

# ── Питание ──────────────────────────────────────────────────────────────────
try {
    $pwr = Get-Rf '/redfish/v1/Chassis/System.Embedded.1/Power'
    foreach ($ps in $pwr.PowerSupplies) {
        & $add 'Питание' $ps.Name (Map-Health $ps.Status.Health) "$($ps.Status.Health) · $($ps.PowerCapacityWatts) Вт" '' 'Проверь кабель и UPS; замена БП — по гарантии'
    }
    if (@($pwr.PowerSupplies).Count -lt 2) { & $add 'Питание' 'Резервирование БП' WARN 'один блок питания' 'Отказ БП = остановка сервера' }
    $w = $pwr.PowerControl[0].PowerConsumedWatts
    if ($w) { & $add 'Питание' 'Потребление сейчас' INFO "$w Вт" 'Нужно для расчёта UPS (08_inventory)' }
} catch { & $add 'Питание' 'Блоки питания' SKIP 'не удалось прочитать' }

# ── Охлаждение ───────────────────────────────────────────────────────────────
try {
    $th = Get-Rf '/redfish/v1/Chassis/System.Embedded.1/Thermal'
    foreach ($t in $th.Temperatures | Where-Object ReadingCelsius) {
        $st = Map-Health $t.Status.Health
        if ($t.UpperThresholdNonCritical -and $t.ReadingCelsius -ge $t.UpperThresholdNonCritical -and $st -eq 'OK') { $st = 'WARN' }
        & $add 'Охлаждение' $t.Name $st ("{0}°C" -f $t.ReadingCelsius) $(if ($t.UpperThresholdCritical) { "критично: $($t.UpperThresholdCritical)°C" }) 'Проверь кондиционер в серверной и пыль'
    }
    $badFans = @($th.Fans | Where-Object { $_.Status.Health -and $_.Status.Health -ne 'OK' })
    $rpm = @($th.Fans | Where-Object Reading | ForEach-Object { [double]$_.Reading })
    $avgRpm = if ($rpm.Count) { [Math]::Round(($rpm | Measure-Object -Average).Average) } else { '?' }
    $fanTxt = "$(@($th.Fans).Count) шт. · в среднем $avgRpm RPM"
    if ($badFans.Count) { & $add 'Охлаждение' 'Вентиляторы' FAIL "$($badFans.Count) неисправно" (($badFans.Name) -join ', ') }
    else { & $add 'Охлаждение' 'Вентиляторы' OK $fanTxt }
} catch { & $add 'Охлаждение' 'Датчики' SKIP 'не удалось прочитать' }

# ── Журнал SEL ───────────────────────────────────────────────────────────────
try {
    $sel = Get-Rf '/redfish/v1/Managers/iDRAC.Embedded.1/LogServices/Sel/Entries'
    $since = (Get-Date).AddDays(-$SelDays)
    $bad = @($sel.Members | Where-Object { $_.Severity -in 'Warning', 'Critical' -and [datetime]$_.Created -gt $since })
    if ($bad.Count) {
        foreach ($e in $bad | Select-Object -First 10) {
            & $add "Журнал SEL ($SelDays дн.)" ("{0:dd.MM HH:mm}" -f [datetime]$e.Created) (Map-Health $e.Severity) $e.Severity $e.Message
        }
    } else { & $add "Журнал SEL ($SelDays дн.)" 'Предупреждения и ошибки' OK 'нет' }
} catch { & $add 'Журнал SEL' 'События' SKIP 'не удалось прочитать' }

if (-not $Quiet) { $results | Write-CheckResult; Write-CheckSummary $results }
if (-not $NoReport) { Export-CheckReport -Results $results -Name 'idrac' -Title "Сервер Dell · $srv" -Subtitle "iDRAC $IdracHost" -Open:$Open | Out-Null }
if ($PassThru) { $results }
