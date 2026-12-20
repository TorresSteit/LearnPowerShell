<#
.SYNOPSIS
    Разобрать ЛЮБОЙ сертификат по-человечески: из файла (.cer/.crt/.pem/.pfx), из хранилища Windows
    (по отпечатку) или с сайта (по адресу). Что внутри, для чего годится, на какие имена, кем выдан,
    строится ли цепочка доверия и почему нет.

.DESCRIPTION
    ПОЛЯ СЕРТИФИКАТА (подробно — 16_hashes_signatures\КАК_РАБОТАЮТ_ХЭШИ_И_ПОДПИСИ.md, раздел 3)
      Subject — кому выдан · SAN — на какие имена действует (браузеры смотрят ТОЛЬКО сюда)
      Issuer — кто выдал · Срок · Назначение (EKU): сервер, клиент, подпись кода, почта
      Отпечаток — «номер» в Windows · Закрытый ключ — есть ли на этом ПК

.PARAMETER File
    Путь к файлу сертификата (.cer, .crt, .pem, .pfx).

.PARAMETER Thumbprint
    Отпечаток сертификата из хранилища Windows (ищется во всех хранилищах).

.PARAMETER Url
    Адрес сайта: ehoss.fr или https://ehoss.fr:8443

.EXAMPLE
    .\13_certificates\Show-CertificateDetails.ps1 -Url ehoss.fr
.EXAMPLE
    .\13_certificates\Show-CertificateDetails.ps1 -File .\reports\certificates\test.ehoss.local.cer
.EXAMPLE
    .\13_certificates\Show-CertificateDetails.ps1 -Thumbprint A1B2C3D4…

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\13_certificates\Show-CertificateDetails.ps1 -Url ehoss.fr
        .\13_certificates\Show-CertificateDetails.ps1 -Url google.com
        .\13_certificates\Show-CertificateDetails.ps1 -File C:\path\cert.cer

    Права админа: не нужны.
    Все сертификаты компьютера:  Get-ChildItem Cert:\LocalMachine\My | Format-Table Thumbprint, Subject, NotAfter
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   ✔ Цепочка строится, срок в норме, нужное имя есть в SAN — сертификат рабочий.
#   ✖ UntrustedRoot          — корневой центр не в «Доверенных корневых» (самоподписанный / свой CA не раздан).
#   ✖ PartialChain           — нет промежуточного сертификата. На сервере (nginx) нужно fullchain.pem, а не cert.pem.
#   ✖ NotTimeValid           — истёк или ещё не начал действовать (проверь и часы на ПК!).
#   ✖ Revoked                — отозван центром. Не использовать.
#   ⚠ Имени нет в SAN        — браузер выдаст «NET::ERR_CERT_COMMON_NAME_INVALID».
#   ⚠ RSA < 2048 или SHA1    — слабая криптография, браузеры не примут.
# ═══════════════════════════════════════════════════════════════════════════════
[CmdletBinding(DefaultParameterSetName = 'Url')]
param(
    [Parameter(ParameterSetName = 'File', Mandatory)][string]$File,
    [Parameter(ParameterSetName = 'Store', Mandatory)][string]$Thumbprint,
    [Parameter(ParameterSetName = 'Url', Mandatory)][string]$Url
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

# ── Получаем сертификат ─────────────────────────────────────────────────────
$cert = $null; $source = ''
switch ($PSCmdlet.ParameterSetName) {
    'File' {
        $source = $File
        if ($File -match '\.pfx$|\.p12$') {
            $pw = Read-Host '  Пароль от .pfx' -AsSecureString
            $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2($File, $pw)
        } else {
            $raw = Get-Content $File -Raw
            if ($raw -match '-----BEGIN CERTIFICATE-----\s*([A-Za-z0-9+/=\s]+?)\s*-----END CERTIFICATE-----') {
                $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2(, [Convert]::FromBase64String(($Matches[1] -replace '\s', '')))
            } else { $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2((Resolve-Path $File).Path) }
        }
    }
    'Store' {
        $cert = Get-ChildItem Cert:\ -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Thumbprint -eq $Thumbprint.Replace(' ', '').ToUpper() } | Select-Object -First 1
        if ($cert) { $source = ($cert.PSParentPath -replace '^.*::', 'Cert:\') }
    }
    'Url' {
        $u = $Url -replace '^https?://', '' -replace '/.*$', ''
        $hostName, $port = $u.Split(':'); $port = if ($port) { [int]$port } else { 443 }
        $source = "${hostName}:$port"
        $tcp = New-Object Net.Sockets.TcpClient
        try {
            if (-not $tcp.ConnectAsync($hostName, $port).Wait(5000)) { throw 'таймаут подключения' }
            $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, ([Net.Security.RemoteCertificateValidationCallback] { $true }))
            $ssl.AuthenticateAsClient($hostName)
            $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
            $proto = "$($ssl.SslProtocol)"
            $ssl.Dispose()
        } catch { Write-Status FAIL "Не удалось подключиться к ${hostName}:$port — $($_.Exception.Message)"; return }
        finally { $tcp.Dispose() }
    }
}
if (-not $cert) { Write-Status FAIL 'Сертификат не найден'; return }

$cn = $cert.Subject -replace '^.*?CN=([^,]+).*$', '$1'
Write-Banner 'CERTIFICATE' "$cn · $source"

function F($name, $value, $color = 'White') { Write-Host ('  {0,-22}' -f $name) -ForegroundColor DarkGray -NoNewline; Write-Host $value -ForegroundColor $color }

# ── Основное ────────────────────────────────────────────────────────────────
Write-Section 'Кому и кем'
F 'Кому (Subject)' $cert.Subject 'Cyan'
F 'Кем выдан (Issuer)' $cert.Issuer
$self = $cert.Subject -eq $cert.Issuer
if ($self) { F '' 'самоподписанный (выдан сам себе)' 'Yellow' }

$san = $cert.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' }
$sanText = if ($san) { $san.Format($false) } else { '' }
F 'Имена (SAN)' $(if ($sanText) { $sanText } else { 'НЕТ — современные браузеры не примут для сайта' }) $(if ($sanText) { 'White' } else { 'Yellow' })
if ($PSCmdlet.ParameterSetName -eq 'Url' -and $sanText) {
    # Проверка: есть ли имя сайта в SAN (с учётом *.домен)
    $names = [regex]::Matches($sanText, '(?:DNS Name|DNS-имя)=([^,\s]+)') | ForEach-Object { $_.Groups[1].Value }
    # *.ehoss.fr подходит для www.ehoss.fr, но НЕ для ehoss.fr и не для a.b.ehoss.fr — звёздочка = ровно одна часть имени
    $match = $names | Where-Object { $hostName -match ('^' + ([regex]::Escape($_) -replace '^\\\*', '[^.]+') + '$') }
    if ($match) { Write-Status OK "Имя $hostName есть в сертификате" } else { Write-Status FAIL "Имени $hostName НЕТ в SAN" }
}

Write-Section 'Срок'
$left = [int][math]::Floor(($cert.NotAfter - (Get-Date)).TotalDays)
F 'Действует с' ('{0:dd.MM.yyyy HH:mm}' -f $cert.NotBefore)
F 'Действует до' ('{0:dd.MM.yyyy HH:mm}' -f $cert.NotAfter) $(if ($left -lt 0) { 'Red' } elseif ($left -lt 21) { 'Yellow' } else { 'Green' })
F 'Осталось' $(if ($left -lt 0) { "ИСТЁК $(-$left) дн. назад" } else { "$left дн." }) $(if ($left -lt 0) { 'Red' } elseif ($left -lt 21) { 'Yellow' } else { 'Green' })

Write-Section 'Для чего годится'
$eku = $cert.EnhancedKeyUsageList
$ekuRu = @{ '1.3.6.1.5.5.7.3.1' = 'сервер (сайты, RDP, VPN-сервер)'; '1.3.6.1.5.5.7.3.2' = 'клиент (вход по сертификату, VPN-клиент)'; '1.3.6.1.5.5.7.3.3' = 'подпись кода'
            '1.3.6.1.5.5.7.3.4' = 'почта (S/MIME)'; '1.3.6.1.5.5.7.3.8' = 'метка времени'; '1.3.6.1.4.1.311.10.3.4' = 'шифрование файлов (EFS)'; '1.3.6.1.4.1.311.20.2.2' = 'смарт-карта' }
if ($eku) { foreach ($e in $eku) { F '•' ("{0}  ({1})" -f $(if ($ekuRu[$e.ObjectId]) { $ekuRu[$e.ObjectId] } else { $e.FriendlyName }), $e.ObjectId) } }
else { F '•' 'любое назначение (ограничений нет)' }
$bc = $cert.Extensions | Where-Object { $_ -is [Security.Cryptography.X509Certificates.X509BasicConstraintsExtension] }
if ($bc -and $bc.CertificateAuthority) { F 'Это ЦЕНТР сертификации' 'да — может подписывать другие сертификаты' 'Yellow' }

Write-Section 'Технически'
$keySize = try { $cert.PublicKey.Key.KeySize } catch { '?' }
$alg = $cert.SignatureAlgorithm.FriendlyName
F 'Ключ' "$($cert.PublicKey.Oid.FriendlyName) $keySize бит" $(if ($keySize -is [int] -and $keySize -lt 2048 -and $cert.PublicKey.Oid.FriendlyName -eq 'RSA') { 'Red' } else { 'White' })
F 'Алгоритм подписи' $alg $(if ($alg -match 'sha1|md5') { 'Red' } else { 'White' })
F 'Отпечаток' $cert.Thumbprint 'Cyan'
F 'Серийный номер' $cert.SerialNumber
F 'Закрытый ключ здесь' $(if ($cert.HasPrivateKey) { 'ЕСТЬ (можно использовать на этом ПК)' } else { 'нет' })
if ($proto) { F 'Протокол сайта' $proto $(if ($proto -match 'Tls13|Tls12') { 'Green' } else { 'Yellow' }) }

# ── Цепочка ─────────────────────────────────────────────────────────────────
Write-Section 'Цепочка доверия'
$chain = New-Object Security.Cryptography.X509Certificates.X509Chain
$chain.ChainPolicy.RevocationMode = 'Online'
$ok = $chain.Build($cert)
$i = 0
foreach ($el in $chain.ChainElements) {
    $nm = $el.Certificate.Subject -replace '^.*?CN=([^,]+).*$', '$1'
    $role = if ($i -eq 0) { 'этот сертификат' } elseif ($i -eq $chain.ChainElements.Count - 1) { 'корневой' } else { 'промежуточный' }
    $bad = $el.ChainElementStatus | Where-Object { $_.Status -ne 'NoError' }
    Write-Host ('  ' + ('   ' * $i) + '└ ') -ForegroundColor DarkGray -NoNewline
    Write-Host $nm -ForegroundColor $(if ($bad) { 'Yellow' } else { 'Green' }) -NoNewline
    Write-Host "  ($role, до $('{0:dd.MM.yyyy}' -f $el.Certificate.NotAfter))" -ForegroundColor DarkGray
    $i++
}
$why = @{ UntrustedRoot = 'корневой центр не доверенный на этом ПК'; PartialChain = 'нет промежуточного сертификата (на сервере нужен fullchain)'
          NotTimeValid = 'истёк или ещё не действует'; Revoked = 'ОТОЗВАН'; RevocationStatusUnknown = 'не удалось проверить отзыв (нет интернета / CRL недоступен)'
          OfflineRevocation = 'сервер отзыва недоступен'; NotValidForUsage = 'не подходит для этого назначения'; InvalidBasicConstraints = 'неверные ограничения CA' }
if ($ok) { Write-Status OK 'Цепочка строится до доверенного корневого центра — Windows доверяет этому сертификату' }
else { foreach ($s in $chain.ChainStatus) { Write-Status $(if ($s.Status -match 'Revocation') { 'WARN' } else { 'FAIL' }) ("{0}: {1}" -f $s.Status, $(if ($why["$($s.Status)"]) { $why["$($s.Status)"] } else { $s.StatusInformation.Trim() })) } }
