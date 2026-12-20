<#
.SYNOPSIS
    Получить сертификат от ДОМЕННОГО центра сертификации (AD CS) для своего компьютера/сервера/себя:
    найти CA в домене, показать доступные шаблоны, запросить сертификат, включить автозапись.

.DESCRIPTION
    ЧТО ТАКОЕ AD CS
      Active Directory Certificate Services — свой центр сертификации в домене. Его корневой сертификат
      АВТОМАТИЧЕСКИ доверенный на всех ПК домена (раздаётся через AD). Поэтому сертификаты от него
      не вызывают предупреждений — в отличие от самоподписанных.

    ШАБЛОНЫ (Templates) — «бланки» сертификатов
      Computer / Machine   — сертификат компьютера (Wi-Fi 802.1X, VPN, IPsec)
      WebServer            — для сайтов и сервисов (имена задаёшь сам). Часто нужно разрешение на запрос
      User                 — сертификат пользователя (шифрование почты, EFS, вход по сертификату)
      CodeSigning          — подпись скриптов и программ
      DomainController     — для контроллеров домена (выдаётся автоматически)
      Права на шаблон (кто может «Enroll») настраиваются на CA: certtmpl.msc → шаблон → Безопасность.

    АВТОЗАПИСЬ (Autoenrollment)
      Если в GPO включена автозапись, ПК сам получает и продлевает сертификаты по шаблонам.
      Принудительно: certutil -pulse (или gpupdate /force).

.PARAMETER ListCA
    Найти центры сертификации в домене.

.PARAMETER ListTemplates
    Показать шаблоны, доступные на CA.

.PARAMETER Template
    Имя шаблона для запроса (системное имя, без пробелов: WebServer, Machine, User, CodeSigning).

.PARAMETER DnsName
    Имена для сертификата (для WebServer): 'portal.ehoss.local','portal'.

.PARAMETER User
    Запросить в хранилище пользователя (CurrentUser), а не компьютера.

.EXAMPLE
    .\13_certificates\Request-DomainCertificate.ps1 -ListCA
.EXAMPLE
    .\13_certificates\Request-DomainCertificate.ps1 -ListTemplates
.EXAMPLE
    .\13_certificates\Request-DomainCertificate.ps1 -Template WebServer -DnsName 'portal.ehoss.local','portal'
.EXAMPLE
    .\13_certificates\Request-DomainCertificate.ps1 -Template CodeSigning -User

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\13_certificates\Request-DomainCertificate.ps1 -ListCA                 # есть ли AD CS вообще
        .\13_certificates\Request-DomainCertificate.ps1 -ListTemplates          # что можно запросить
        .\13_certificates\Request-DomainCertificate.ps1 -Template Machine       # сертификат для этого ПК
        .\13_certificates\Request-DomainCertificate.ps1 -Template WebServer -DnsName 'srv.ehoss.local' -WhatIf

    Права: ПК в домене; для хранилища компьютера — админ; на шаблон — право Enroll.
    Если AD CS в EHOSS нет: используй New-InternalCertificate.ps1 (свой мини-CA) или подними роль AD CS на сервере.
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   «CA не найден»         — в домене нет AD CS. Сертификаты делаются вручную (New-InternalCertificate.ps1).
#   Status Issued          — сертификат выдан и уже лежит в хранилище. Готово.
#   Status Pending         — запрос ждёт одобрения администратором CA (certsrv.msc → Ожидающие запросы).
#   «Denied» / «Отказано»  — нет права Enroll на шаблон или неверные имена. Попроси админа CA выдать права.
#   «Template not found»   — шаблон не опубликован на CA (certsrv.msc → Шаблоны сертификатов → Выдать).
# ═══════════════════════════════════════════════════════════════════════════════
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Request')]
param(
    [Parameter(ParameterSetName = 'ListCA')][switch]$ListCA,
    [Parameter(ParameterSetName = 'ListTemplates')][switch]$ListTemplates,
    [Parameter(ParameterSetName = 'Request', Mandatory)][string]$Template,
    [Parameter(ParameterSetName = 'Request')][string[]]$DnsName,
    [Parameter(ParameterSetName = 'Request')][switch]$User
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'DOMAIN CERTIFICATE (AD CS)' $(if ($Template) { "Шаблон $Template" } elseif ($ListTemplates) { 'Шаблоны' } else { 'Центры сертификации' })

if (-not (Get-CimInstance Win32_ComputerSystem).PartOfDomain) { Write-Status FAIL 'ПК не в домене — AD CS недоступен. Используй New-InternalCertificate.ps1'; return }

# ── Поиск CA через AD (работает без RSAT) ───────────────────────────────────
# Все Enterprise CA публикуются в: CN=Enrollment Services,CN=Public Key Services,CN=Services,<конфигурация леса>
function Get-EnterpriseCA {
    $configNC = ([ADSI]'LDAP://RootDSE').configurationNamingContext
    $es = [ADSI]"LDAP://CN=Enrollment Services,CN=Public Key Services,CN=Services,$configNC"
    try {
        foreach ($ca in $es.Children) {
            [pscustomobject]@{
                Name      = "$($ca.cn)"
                Host      = "$($ca.dNSHostName)"
                Config    = "$($ca.dNSHostName)\$($ca.cn)"         # формат для certutil -config
                Templates = @($ca.certificateTemplates)
            }
        }
    } catch { }
}
$cas = @(Get-EnterpriseCA)

if ($ListCA -or -not $cas) {
    Write-Section 'Центры сертификации в домене'
    if (-not $cas) {
        Write-Status WARN 'Enterprise CA не найден — в домене нет AD CS.'
        Write-Host '  Варианты: 1) New-InternalCertificate.ps1 (свой мини-CA)  2) роль AD CS на сервере (Add-WindowsFeature ADCS-Cert-Authority)' -ForegroundColor DarkGray
        return
    }
    foreach ($ca in $cas) {
        Write-Status OK "$($ca.Name)  на  $($ca.Host)"
        Write-Host "           config для certutil: $($ca.Config)" -ForegroundColor DarkGray
        Write-Host "           шаблонов опубликовано: $($ca.Templates.Count)" -ForegroundColor DarkGray
        # Доступен ли CA прямо сейчас
        $ping = certutil -config "$($ca.Config)" -ping 2>&1 | Out-String
        if ($ping -match 'interface is alive|интерфейс активен|CertUtil: -ping command completed successfully|успешно') { Write-Status OK '  отвечает' } else { Write-Status WARN '  не отвечает (выключен? брандмауэр?)' }
    }
    if ($ListCA) { return }
}

if ($ListTemplates) {
    Write-Section 'Шаблоны, опубликованные на CA'
    $desc = @{ Machine = 'сертификат компьютера'; Computer = 'сертификат компьютера'; WebServer = 'сайты и сервисы'; User = 'пользователь'
               CodeSigning = 'подпись кода'; DomainController = 'контроллеры домена'; SubCA = 'подчинённый CA'; EFSRecovery = 'восстановление EFS'
               Administrator = 'администратор'; KerberosAuthentication = 'Kerberos (DC)'; DirectoryEmailReplication = 'репликация DC'; RASAndIASServer = 'VPN/RADIUS сервер' }
    foreach ($ca in $cas) {
        Write-Host "  $($ca.Name):" -ForegroundColor Cyan
        foreach ($t in ($ca.Templates | Sort-Object)) { Write-Host ('    {0,-32} {1}' -f $t, $desc[$t]) -ForegroundColor Gray }
    }
    Write-Host "`n  Можешь ли ТЫ запросить шаблон — зависит от прав Enroll на нём. Попробуй с -WhatIf, затем без." -ForegroundColor DarkGray
    return
}

# ── Запрос ──────────────────────────────────────────────────────────────────
$store = if ($User) { 'Cert:\CurrentUser\My' } else { 'Cert:\LocalMachine\My' }
if (-not $User) { Assert-Admin -Require | Out-Null }
$p = @{ Template = $Template; CertStoreLocation = $store; Url = 'ldap:' }       # ldap: = найти CA через AD автоматически
if ($DnsName) {
    $p.DnsName = $DnsName
    $p.SubjectName = "CN=$($DnsName[0])"
}
Write-Section 'Запрос'
Write-Host ('  {0,-12} {1}' -f 'Шаблон', $Template)
Write-Host ('  {0,-12} {1}' -f 'Хранилище', $store)
if ($DnsName) { Write-Host ('  {0,-12} {1}' -f 'Имена', ($DnsName -join ', ')) }

if ($PSCmdlet.ShouldProcess($store, "Запросить сертификат по шаблону $Template")) {
    try {
        $r = Get-Certificate @p -ErrorAction Stop
        if ($r.Status -eq 'Issued') {
            Write-Status OK "Выдан: $($r.Certificate.Subject)"
            Write-Host ('  {0,-12} {1}' -f 'Отпечаток', $r.Certificate.Thumbprint) -ForegroundColor Cyan
            Write-Host ('  {0,-12} {1:dd.MM.yyyy} – {2:dd.MM.yyyy}' -f 'Действует', $r.Certificate.NotBefore, $r.Certificate.NotAfter)
            Write-Host ('  {0,-12} {1}' -f 'Выдал', $r.Certificate.Issuer)
        } elseif ($r.Status -eq 'Pending') {
            Write-Status WARN "Ожидает одобрения администратором CA. ID запроса: $($r.Request.RequestId)"
            Write-Host '  Когда одобрят:  Get-Certificate -Request (Get-ChildItem Cert:\LocalMachine\Request)' -ForegroundColor DarkGray
        } else { Write-Status FAIL "Статус: $($r.Status)" }
    } catch {
        Write-Status FAIL $_.Exception.Message
        Write-Host '  Частые причины: нет права Enroll на шаблон · шаблон не опубликован · для WebServer нужен -DnsName' -ForegroundColor DarkGray
    }
}
Write-Host ''
Write-Host '  Автозапись по GPO принудительно:  certutil -pulse     ·    Хранилище:  certlm.msc' -ForegroundColor DarkGray
