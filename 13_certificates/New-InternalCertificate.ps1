<#
.SYNOPSIS
    Сделать СВОЙ сертификат для внутреннего сервиса (сайт в сети, NAS, iDRAC, тестовый сервер, RDP):
    самоподписанный или от собственного мини-центра сертификации (свой «корневой» CA для офиса).
    Экспорт в .pfx (с ключом) и .cer (без ключа), по желанию — доверие на этом ПК.

.DESCRIPTION
    ДВА РЕЖИМА
      1. Простой самоподписанный (по умолчанию): один сертификат, подписан сам собой.
         Чтобы браузер не ругался — его .cer кладут в «Доверенные корневые» на каждом ПК.
      2. Свой корневой CA (-CreateRootCA, потом -SignWithRoot):
         один раз создаёшь «EHOSS Internal Root CA», раздаёшь его .cer на все ПК (GPO),
         и дальше выпускаешь сколько угодно сертификатов для серверов — все автоматически доверенные.
         Так устроены настоящие компании (только у них это AD CS, см. Request-DomainCertificate.ps1).

    ЧТО ВАЖНО В СЕРТИФИКАТЕ СЕРВЕРА
      • SAN (DnsName) — все имена, по которым к серверу обращаются: имя, FQDN, IP. Браузеры смотрят ТОЛЬКО сюда.
      • Назначение — Server Authentication (для сайтов/RDP).
      • Срок — для внутренних 1–2 года (корневой CA — 10 лет).
      • Закрытый ключ остаётся в хранилище Windows. В .pfx он экспортируется ПОД ПАРОЛЕМ.

    ⚠ БЕЗОПАСНОСТЬ
      Закрытый ключ корневого CA = возможность подделать ЛЮБОЙ сайт для всех ПК, которые ему доверяют.
      Храни .pfx корневого CA офлайн (флешка в сейфе / Bitwarden-вложение), не оставляй на рабочем ПК.

.PARAMETER DnsName
    Имена сервера: 'nas.ehoss.local','nas','10.10.10.30'. Первое станет основным (Subject).

.PARAMETER CreateRootCA
    Создать свой корневой центр сертификации.

.PARAMETER SignWithRoot
    Отпечаток (Thumbprint) корневого CA, которым подписать новый сертификат.

.PARAMETER Years
    Срок действия (по умолчанию 2; для корневого CA — 10).

.PARAMETER TrustOnThisPC
    Положить сертификат (или корневой CA) в «Доверенные корневые» ЭТОГО ПК.

.EXAMPLE
    .\13_certificates\New-InternalCertificate.ps1 -DnsName 'nas.ehoss.local','nas','10.10.10.30'
.EXAMPLE
    .\13_certificates\New-InternalCertificate.ps1 -CreateRootCA -TrustOnThisPC
.EXAMPLE
    .\13_certificates\New-InternalCertificate.ps1 -DnsName 'portal.ehoss.local' -SignWithRoot 'A1B2C3…'

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\13_certificates\New-InternalCertificate.ps1 -DnsName 'test.ehoss.local','localhost' -WhatIf
        .\13_certificates\New-InternalCertificate.ps1 -DnsName 'test.ehoss.local','localhost'
        .\13_certificates\New-InternalCertificate.ps1 -CreateRootCA
        .\13_certificates\New-InternalCertificate.ps1 -DnsName 'nas.ehoss.local' -SignWithRoot '<отпечаток CA>'

    Права админа: НУЖНЫ (хранилище компьютера).
    Для nginx на Linux нужен PEM:  openssl pkcs12 -in cert.pfx -out cert.pem -clcerts -nokeys
                                   openssl pkcs12 -in cert.pfx -out key.pem  -nocerts -nodes
    Для ПУБЛИЧНЫХ сайтов (ehoss.fr) — НЕ это, а Let's Encrypt (certbot), им доверяют все браузеры мира.
    Теория: 16_hashes_signatures\КАК_РАБОТАЮТ_ХЭШИ_И_ПОДПИСИ.md, разделы 3–4.
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   Отпечаток (Thumbprint) — «номер» сертификата. По нему его находят: Get-Item Cert:\LocalMachine\My\<отпечаток>
#   .pfx — сертификат + ЗАКРЫТЫЙ ключ (под паролем). Ставится на СЕРВЕР. Никому не отдавать.
#   .cer — только открытая часть. Раздаётся на КЛИЕНТЫ, чтобы они доверяли. Можно свободно копировать.
#   Браузер всё равно ругается? Проверь: 1) .cer (или корневой CA) в «Доверенных корневых» на клиенте,
#   2) имя в адресной строке есть в SAN, 3) браузер перезапущен. Firefox использует своё хранилище —
#   включи security.enterprise_roots.enabled = true в about:config.
# ═══════════════════════════════════════════════════════════════════════════════
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Server')]
param(
    [Parameter(ParameterSetName = 'Server', Mandatory)][string[]]$DnsName,
    [Parameter(ParameterSetName = 'Server')][string]$SignWithRoot,
    [Parameter(ParameterSetName = 'Root', Mandatory)][switch]$CreateRootCA,
    [string]$RootName = 'EHOSS Internal Root CA',
    [int]$Years = 0,
    [switch]$TrustOnThisPC,
    [switch]$NoExport
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Assert-Admin -Require | Out-Null
$outDir = Get-ReportDir 'certificates'

if ($CreateRootCA) {
    Write-Banner 'NEW ROOT CA' $RootName
    if (-not $Years) { $Years = 10 }
    $p = @{
        Subject           = "CN=$RootName, O=EHOSS, C=SK"
        KeyUsage          = 'CertSign', 'CRLSign', 'DigitalSignature'
        KeyAlgorithm      = 'RSA'; KeyLength = 4096; HashAlgorithm = 'SHA256'
        KeyExportPolicy   = 'Exportable'
        NotAfter          = (Get-Date).AddYears($Years)
        CertStoreLocation = 'Cert:\LocalMachine\My'
        # 2.5.29.19 = Basic Constraints: «это центр сертификации», pathlength=0 — может подписывать только конечные сертификаты
        TextExtension     = @('2.5.29.19={critical}{text}ca=1&pathlength=0')
    }
    $label = "корневой CA «$RootName» на $Years лет"
} else {
    Write-Banner 'NEW CERTIFICATE' ($DnsName -join ', ')
    if (-not $Years) { $Years = 2 }
    # Разделяем имена и IP-адреса: в SAN это разные типы записей
    $dns = @($DnsName | Where-Object { $_ -notmatch '^\d{1,3}(\.\d{1,3}){3}$' })
    $ips = @($DnsName | Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' })
    $san = (@($dns | ForEach-Object { "DNS=$_" }) + @($ips | ForEach-Object { "IPAddress=$_" })) -join '&'
    $p = @{
        Subject           = "CN=$($DnsName[0])"
        KeyAlgorithm      = 'RSA'; KeyLength = 2048; HashAlgorithm = 'SHA256'
        KeyExportPolicy   = 'Exportable'
        NotAfter          = (Get-Date).AddYears($Years)
        CertStoreLocation = 'Cert:\LocalMachine\My'
        # 2.5.29.37 = назначение: 1.3.6.1.5.5.7.3.1 Server Authentication; 2.5.29.17 = SAN
        TextExtension     = @('2.5.29.37={text}1.3.6.1.5.5.7.3.1', "2.5.29.17={text}$san")
    }
    if ($SignWithRoot) {
        $root = Get-Item "Cert:\LocalMachine\My\$SignWithRoot" -ErrorAction SilentlyContinue
        if (-not $root -or -not $root.HasPrivateKey) { Write-Status FAIL "Корневой CA $SignWithRoot не найден в LocalMachine\My (или нет закрытого ключа)"; return }
        $p.Signer = $root
        $label = "сертификат для $($DnsName -join ', '), подписан «$($root.Subject)»"
    } else { $label = "самоподписанный сертификат для $($DnsName -join ', ')" }
}

if (-not $PSCmdlet.ShouldProcess('Cert:\LocalMachine\My', "Создать $label")) { return }

$cert = New-SelfSignedCertificate @p
Write-Status OK "Создан: $($cert.Subject)"
Write-Host ('  {0,-14} {1}' -f 'Отпечаток', $cert.Thumbprint) -ForegroundColor Cyan
Write-Host ('  {0,-14} {1:dd.MM.yyyy} – {2:dd.MM.yyyy}' -f 'Действует', $cert.NotBefore, $cert.NotAfter)
Write-Host ('  {0,-14} {1}' -f 'Кем подписан', $cert.Issuer)
$sanExt = $cert.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' }
if ($sanExt) { Write-Host ('  {0,-14} {1}' -f 'Имена (SAN)', $sanExt.Format($false)) }

# ── Экспорт ─────────────────────────────────────────────────────────────────
if (-not $NoExport) {
    $base = Join-Path $outDir (($cert.Subject -replace '^CN=([^,]+).*', '$1') -replace '[^\w.-]', '_')
    Export-Certificate -Cert $cert -FilePath "$base.cer" | Out-Null
    Write-Status OK "Открытая часть (.cer, раздавать клиентам): $base.cer"
    Write-Host '  Пароль для .pfx (закрытый ключ). Сохрани его в Bitwarden!' -ForegroundColor Yellow
    $pw = Read-Host '  Пароль' -AsSecureString
    Export-PfxCertificate -Cert $cert -FilePath "$base.pfx" -Password $pw | Out-Null
    Write-Status OK "С закрытым ключом (.pfx, только на сервер): $base.pfx"
}

# ── Доверие на этом ПК ──────────────────────────────────────────────────────
if ($TrustOnThisPC -and $PSCmdlet.ShouldProcess('Cert:\LocalMachine\Root', 'Доверять этому сертификату на этом ПК')) {
    $tmp = Join-Path $env:TEMP "$($cert.Thumbprint).cer"
    Export-Certificate -Cert $cert -FilePath $tmp | Out-Null
    Import-Certificate -FilePath $tmp -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
    Remove-Item $tmp
    Write-Status OK 'Добавлен в «Доверенные корневые центры» этого ПК'
}

Write-Section 'Что дальше'
if ($CreateRootCA) {
    Write-Host "  1. Раздай $RootName.cer на все ПК: GPO → Конфигурация компьютера → Политики → Параметры Windows →" -ForegroundColor Gray
    Write-Host '     Параметры безопасности → Политики открытого ключа → Доверенные корневые центры → Импорт' -ForegroundColor Gray
    Write-Host "  2. Выпускай сертификаты:  .\13_certificates\New-InternalCertificate.ps1 -DnsName 'nas.ehoss.local' -SignWithRoot $($cert.Thumbprint)" -ForegroundColor Gray
    Write-Host '  3. Перенеси .pfx корневого CA в надёжное место и УДАЛИ закрытый ключ с этого ПК, когда закончишь.' -ForegroundColor Yellow
} else {
    Write-Host '  • Windows-сервер/IIS/RDP: сертификат уже в LocalMachine\My — выбери его по отпечатку.' -ForegroundColor Gray
    Write-Host '  • Другое устройство (NAS, iDRAC, nginx): загрузи .pfx (или PEM, см. openssl в справке).' -ForegroundColor Gray
    Write-Host '  • Клиенты: .cer (или корневой CA) → «Доверенные корневые» (GPO), иначе браузер предупредит.' -ForegroundColor Gray
}
Write-Host "  Проверить:  .\13_certificates\Show-CertificateDetails.ps1 -Thumbprint $($cert.Thumbprint)" -ForegroundColor DarkGray
