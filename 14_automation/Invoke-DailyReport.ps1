<#
.SYNOPSIS
    Утренний отчёт: запускает все проверки, собирает один общий HTML и шлёт сводку в Telegram.

.DESCRIPTION
    Какие проверки запускать — config.psd1 → DailyReport.Checks.
    Лог каждого запуска пишется в reports\logs. Старые отчёты и логи удаляются через KeepDays.
    Для проверки iDRAC один раз сохрани пароль: .\Invoke-DailyReport.ps1 -SaveIdracCredential
    (шифруется DPAPI — расшифровать может только этот пользователь на этом ПК).

.EXAMPLE
    .\Invoke-DailyReport.ps1 -Open
.EXAMPLE
    .\Invoke-DailyReport.ps1 -TestTelegram

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\14_automation\Invoke-DailyReport.ps1 -TestTelegram        # проверить бота
        .\14_automation\Invoke-DailyReport.ps1 -Open                # весь отчёт
        .\14_automation\Invoke-DailyReport.ps1 -SaveIdracCredential # один раз, для iDRAC

    Права админа: желательно.
    Справка:  Get-Help .\14_automation\Invoke-DailyReport.ps1 -Full
#>
[CmdletBinding()]
param(
    [switch]$Open,
    [switch]$TestTelegram,
    [switch]$SaveIdracCredential,
    [switch]$NoTelegram
)

$root = Split-Path -Parent $PSScriptRoot
Import-Module "$root\_lib\SysAdminKit.psm1" -Force
$cfg = Get-KitConfig
$tg = $cfg.Telegram
$dr = if ($cfg.DailyReport) { $cfg.DailyReport } else { @{} }
$credFile = Join-Path (Get-ReportDir 'secrets') 'idrac.cred.xml'

# ── Служебные режимы ─────────────────────────────────────────────────────────
if ($SaveIdracCredential) {
    Get-Credential -Message 'Учётка iDRAC (лучше Read Only)' | Export-Clixml $credFile
    Write-Status OK "Сохранено (DPAPI): $credFile"; return
}
if ($TestTelegram) {
    if (-not $tg -or -not $tg.Token) { Write-Status FAIL 'Заполни Telegram.Token и ChatId в config.psd1'; return }
    Send-TelegramMessage -Token $tg.Token -ChatId $tg.ChatId -Text "✅ <b>SysAdminKit</b> на <code>$env:COMPUTERNAME</code> подключён."
    Write-Status OK 'Тестовое сообщение отправлено.'; return
}

# ── Лог ──────────────────────────────────────────────────────────────────────
$logDir = Get-ReportDir 'logs'
$log = Join-Path $logDir ("daily_{0:yyyy-MM-dd_HHmm}.log" -f (Get-Date))
Start-Transcript -Path $log -Force | Out-Null
$sw = [Diagnostics.Stopwatch]::StartNew()

Write-Banner 'DAILY REPORT' 'Утренняя проверка инфраструктуры'

$checks = if ($dr.Checks) { $dr.Checks } else { @('HealthCheck', 'Security', 'Disks', 'WebCerts', 'CertStore') }
$common = @{ Quiet = $true; NoReport = $true; PassThru = $true }
if ($dr.UseComputerList) { $common.ListPath = Join-Path $root 'computers.txt' }

$plan = [ordered]@{
    HealthCheck = @{ Title = 'Здоровье ПК';       Script = '09_healthcheck\Invoke-HealthCheck.ps1';        Args = $common }
    Security    = @{ Title = 'Базовая защита';    Script = '10_security\Invoke-SecurityBaseline.ps1';      Args = $common }
    Disks       = @{ Title = 'Диски';             Script = '12_hardware\Get-DiskHealth.ps1';               Args = $common }
    WebCerts    = @{ Title = 'HTTPS-сертификаты'; Script = '13_certificates\Test-WebCertificate.ps1';      Args = @{ Quiet = $true; NoReport = $true; PassThru = $true } }
    CertStore   = @{ Title = 'Сертификаты Windows'; Script = '13_certificates\Get-ExpiringCertificates.ps1'; Args = $common }
    Idrac       = @{ Title = 'Сервер Dell';       Script = '12_hardware\Get-IdracHealth.ps1';              Args = @{ Quiet = $true; NoReport = $true; PassThru = $true } }
}

$all = New-Object System.Collections.Generic.List[object]
foreach ($name in $checks) {
    $p = $plan[$name]
    if (-not $p) { Write-Status WARN "Неизвестная проверка: $name"; continue }
    $a = @{} + $p.Args
    if ($name -eq 'Idrac') {
        if (-not (Test-Path $credFile)) { Write-Status SKIP 'iDRAC: нет пароля (запусти с -SaveIdracCredential)'; continue }
        $a.Credential = Import-Clixml $credFile
    }
    Write-Host ('  ▸ {0,-22}' -f $p.Title) -NoNewline
    $t = [Diagnostics.Stopwatch]::StartNew()
    try {
        $r = @(& (Join-Path $root $p.Script) @a | Where-Object { $_ -and $_.PSObject.Properties['Status'] })
        foreach ($x in $r) { $x.Category = "$($p.Title) · $($x.Category)"; $all.Add($x) }
        $c = Get-StatusCounts $r
        $color = if ($c.FAIL) { 'Red' } elseif ($c.WARN) { 'Yellow' } else { 'Green' }
        Write-Host ("{0} OK · {1} WARN · {2} FAIL" -f $c.OK, $c.WARN, $c.FAIL) -ForegroundColor $color -NoNewline
        Write-Host ("   {0:N1} c" -f $t.Elapsed.TotalSeconds) -ForegroundColor DarkGray
    } catch {
        Write-Host 'ошибка' -ForegroundColor Red
        $all.Add((New-CheckResult -Category $p.Title -Check 'Запуск проверки' -Status FAIL -Value 'упала' -Details $_.Exception.Message))
    }
}

Write-CheckSummary $all
$html = Export-CheckReport -Results $all -Name 'daily' -Title 'Утренний отчёт' -Subtitle "EHOSS · $($checks -join ', ')" -Open:$Open

# ── Telegram ─────────────────────────────────────────────────────────────────
$counts = Get-StatusCounts $all
$problems = $counts.FAIL + $counts.WARN
if (-not $NoTelegram -and $tg -and $tg.Enabled -and $tg.Token) {
    if ($tg.OnlyOnProblems -and -not $problems) {
        Write-Status INFO 'Telegram: проблем нет, сообщение не отправлено (OnlyOnProblems).'
    } else {
        try {
            $text = Format-TelegramSummary -Results $all -Title "Утренний отчёт · $env:COMPUTERNAME"
            Send-TelegramMessage -Token $tg.Token -ChatId $tg.ChatId -Text $text -DocumentPath $html
            Write-Status OK 'Сводка и HTML отправлены в Telegram.'
        } catch { Write-Status FAIL "Telegram: $($_.Exception.Message)" }
    }
}

# ── Уборка старых отчётов ────────────────────────────────────────────────────
$keep = if ($dr.KeepDays) { $dr.KeepDays } else { 30 }
Get-ChildItem (Join-Path $root 'reports') -Recurse -File -Include *.html, *.csv, *.log -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$keep) -and $_.FullName -notmatch '\\(offboarding|secrets)\\' } |
    Remove-Item -ErrorAction SilentlyContinue

Write-Host ("`n  Готово за {0:N0} c" -f $sw.Elapsed.TotalSeconds) -ForegroundColor DarkGray
Stop-Transcript | Out-Null
