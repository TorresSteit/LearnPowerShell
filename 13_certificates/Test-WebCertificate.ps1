<#
.SYNOPSIS
    Проверка HTTPS-сертификатов сайтов: сколько дней до истечения, совпадает ли имя, доверенная ли цепочка.

.DESCRIPTION
    Let's Encrypt продлевает сертификат примерно за 30 дней до конца. Если осталось меньше 21 дня —
    значит, автопродление (certbot) на сервере сломалось. Список сайтов — параметр или
    config.psd1 → Certificates.Hosts.

.EXAMPLE
    .\Test-WebCertificate.ps1 -HostName ehoss.fr, ehoss.be, www.ehoss.com
.EXAMPLE
    .\Test-WebCertificate.ps1 -HostName 'mail.example.com:993'      # любой TLS-порт

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\13_certificates\Test-WebCertificate.ps1 -HostName ehoss.fr, ehoss.be

    Права админа: не нужны.
    Справка:  Get-Help .\13_certificates\Test-WebCertificate.ps1 -Full
#>
[CmdletBinding()]
param(
    [string[]]$HostName,
    [int]$WarnDays = 21,
    [int]$FailDays = 7,
    [int]$TimeoutMs = 5000,
    [switch]$Open,
    [switch]$NoReport,
    [switch]$Quiet,
    [switch]$PassThru
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
if (-not $HostName) { $HostName = (Get-KitConfig).Certificates.Hosts }
if (-not $HostName) { throw 'Укажи -HostName или Certificates.Hosts в config.psd1' }
if (-not $Quiet) { Write-Banner 'TLS CERTIFICATES' "HTTPS-сертификаты · сайтов: $(@($HostName).Count)" }

function Get-RemoteCertificate([string]$TargetHost, [int]$Port, [int]$Timeout) {
    $tcp = New-Object Net.Sockets.TcpClient
    try {
        if (-not $tcp.ConnectAsync($TargetHost, $Port).Wait($Timeout)) { throw "таймаут подключения к ${TargetHost}:$Port" }
        $script:policyErrors = 'None'
        $cb = [Net.Security.RemoteCertificateValidationCallback] { param($s, $c, $ch, $e) $script:policyErrors = "$e"; $true }
        $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, $cb)
        try {
            $ssl.AuthenticateAsClient($TargetHost)
            $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
            $san = ($cert.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' } | ForEach-Object { $_.Format($false) })
            [pscustomobject]@{
                NotAfter  = $cert.NotAfter
                NotBefore = $cert.NotBefore
                Subject   = $cert.Subject
                Issuer    = ($cert.Issuer -replace '^.*?CN=([^,]+).*$', '$1')
                San       = $san
                Errors    = $script:policyErrors
                Protocol  = "$($ssl.SslProtocol)"
            }
        } finally { $ssl.Dispose() }
    } finally { $tcp.Dispose() }
}

$results = New-Object System.Collections.Generic.List[object]
foreach ($h in $HostName) {
    $name, $port = $h.Split(':'); $port = if ($port) { [int]$port } else { 443 }
    $label = if ($port -eq 443) { $name } else { "${name}:$port" }
    try {
        $c = Get-RemoteCertificate $name $port $TimeoutMs
        $days = [int][Math]::Floor(($c.NotAfter - (Get-Date)).TotalDays)
        $st = if ($days -lt 0) { 'FAIL' } elseif ($days -lt $FailDays) { 'FAIL' } elseif ($days -lt $WarnDays) { 'WARN' } else { 'OK' }
        $val = if ($days -lt 0) { "ИСТЁК {0:dd.MM.yyyy}" -f $c.NotAfter } else { "{0} дн. (до {1:dd.MM.yyyy})" -f $days, $c.NotAfter }
        $results.Add((New-CheckResult -Computer $label -Category 'Сертификат' -Check 'Срок действия' -Status $st -Value $val `
            -Details "Выдал: $($c.Issuer) · $($c.Protocol)" -Fix 'На сервере: sudo certbot renew --dry-run; systemctl list-timers | grep certbot'))

        if ($c.Errors -match 'RemoteCertificateNameMismatch') {
            $results.Add((New-CheckResult -Computer $label -Category 'Сертификат' -Check 'Имя в сертификате' -Status FAIL -Value 'не совпадает' -Details "SAN: $($c.San)" -Fix "sudo certbot --nginx -d $name"))
        } else {
            $results.Add((New-CheckResult -Computer $label -Category 'Сертификат' -Check 'Имя в сертификате' -Status OK -Value 'совпадает' -Details "SAN: $($c.San)"))
        }
        if ($c.Errors -match 'RemoteCertificateChainErrors') {
            $results.Add((New-CheckResult -Computer $label -Category 'Сертификат' -Check 'Цепочка доверия' -Status WARN -Value 'ошибка цепочки' -Details 'Самоподписанный или нет промежуточного сертификата' -Fix 'В nginx использовать fullchain.pem, а не cert.pem'))
        } else {
            $results.Add((New-CheckResult -Computer $label -Category 'Сертификат' -Check 'Цепочка доверия' -Status OK -Value 'доверенная'))
        }
        if ($c.Protocol -match 'Tls$|Tls11|Ssl') {
            $results.Add((New-CheckResult -Computer $label -Category 'Сертификат' -Check 'Протокол' -Status WARN -Value $c.Protocol -Fix 'В nginx: ssl_protocols TLSv1.2 TLSv1.3;'))
        }
    } catch {
        $results.Add((New-CheckResult -Computer $label -Category 'Сертификат' -Check 'Подключение' -Status FAIL -Value 'нет ответа' -Details $_.Exception.InnerException.Message -Fix 'Сайт лежит? DNS? Порт открыт?'))
    }
}

if (-not $Quiet) { $results | Write-CheckResult -GroupByComputer; Write-CheckSummary $results }
if (-not $NoReport) { Export-CheckReport -Results $results -Name 'webcerts' -Title 'HTTPS-сертификаты сайтов' -Subtitle 'EHOSS · TLS' -Open:$Open | Out-Null }
if ($PassThru) { $results }
