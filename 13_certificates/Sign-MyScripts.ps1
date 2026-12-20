<#
.SYNOPSIS
    Подписать СВОИ PowerShell-скрипты цифровой подписью: создать сертификат для подписи кода
    (если его нет), подписать все .ps1/.psm1 в папке с меткой времени, сделать сертификат доверенным,
    проверить результат.

.DESCRIPTION
    ЗАЧЕМ ПОДПИСЫВАТЬ СКРИПТЫ
      • Политика AllSigned разрешает запуск только подписанных скриптов — защита от случайного
        запуска чужого/вредоносного .ps1 (например, из письма).
      • Подпись гарантирует, что скрипт не меняли: изменишь хоть символ → HashMismatch.
      • Видно, КТО автор скрипта.

    КАК ЭТО РАБОТАЕТ
      1. Сертификат с назначением «Code Signing» (1.3.6.1.5.5.7.3.3) в Cert:\CurrentUser\My.
      2. Set-AuthenticodeSignature вычисляет хэш скрипта, подписывает его закрытым ключом и
         дописывает в конец файла блок «# SIG # Begin signature block».
      3. Метка времени (timestamp.digicert.com) — чтобы подпись оставалась действительной
         и после истечения сертификата.
      4. Чтобы Windows доверяла подписи без вопросов, сертификат кладут в
         Trusted Root (доверие самому сертификату) и TrustedPublisher (доверенный издатель скриптов).

    ⚠ ПОСЛЕ ЛЮБОГО ИЗМЕНЕНИЯ СКРИПТА ЕГО НУЖНО ПОДПИСАТЬ ЗАНОВО (просто запусти этот скрипт ещё раз).
    ⚠ В домене лучше взять сертификат из AD CS (шаблон Code Signing) — им уже доверяют все ПК.

.PARAMETER Path
    Папка или файл для подписи (по умолчанию — весь LearnPowerShell).

.PARAMETER CreateCert
    Создать новый сертификат для подписи кода (если ещё нет).

.PARAMETER Trust
    Сделать сертификат доверенным на ЭТОМ ПК (Root + TrustedPublisher). Нужен админ.

.PARAMETER Thumbprint
    Каким сертификатом подписывать (если их несколько).

.PARAMETER NoTimestamp
    Не обращаться к серверу меток времени (если нет интернета).

.EXAMPLE
    .\13_certificates\Sign-MyScripts.ps1 -CreateCert -Trust
.EXAMPLE
    .\13_certificates\Sign-MyScripts.ps1 -Path .\09_healthcheck

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА — для -Trust):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\13_certificates\Sign-MyScripts.ps1 -CreateCert -Trust -WhatIf     # посмотреть, что будет
        .\13_certificates\Sign-MyScripts.ps1 -CreateCert -Trust             # первый раз
        .\13_certificates\Sign-MyScripts.ps1                                # переподписать после изменений
        Set-ExecutionPolicy AllSigned -Scope CurrentUser                    # потом — разрешать только подписанное

    Проверить подпись:  .\16_hashes_signatures\02_Test-FileSignature.ps1 -Path .\Start-Menu.ps1
    Вернуть политику:   Set-ExecutionPolicy RemoteSigned -Scope CurrentUser
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   Valid       — подписан и доверен. С AllSigned запустится без вопросов.
#   UnknownError / NotTrusted — подписан, но сертификату не доверяют → запусти с -Trust (или раздай .cer по GPO).
#   HashMismatch — скрипт изменён после подписи → переподпиши.
#   На ДРУГОМ ПК скрипт будет Valid, только если там тоже доверяют твоему сертификату (Root + TrustedPublisher).
#   Внимание: Set-ExecutionPolicy AllSigned затронет и чужие неподписанные скрипты (например, профили) — они перестанут запускаться.
# ═══════════════════════════════════════════════════════════════════════════════
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Path = (Split-Path -Parent $PSScriptRoot),
    [switch]$CreateCert,
    [switch]$Trust,
    [string]$Thumbprint,
    [switch]$NoTimestamp,
    [string]$TimestampServer = 'http://timestamp.digicert.com'
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'SIGN MY SCRIPTS' $Path

# ── 1. Сертификат ───────────────────────────────────────────────────────────
$certs = @(Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert | Where-Object { $_.NotAfter -gt (Get-Date) -and $_.HasPrivateKey })
if ($Thumbprint) { $certs = @($certs | Where-Object Thumbprint -eq $Thumbprint) }

if (-not $certs -and $CreateCert) {
    if ($PSCmdlet.ShouldProcess('Cert:\CurrentUser\My', 'Создать сертификат для подписи кода')) {
        $c = New-SelfSignedCertificate -Type CodeSigningCert -Subject "CN=$env:USERNAME PowerShell Code Signing, O=EHOSS" `
            -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 -NotAfter (Get-Date).AddYears(5) `
            -CertStoreLocation Cert:\CurrentUser\My
        Write-Status OK "Создан сертификат: $($c.Subject)  ($($c.Thumbprint))"
        $certs = @($c)
    }
}
if (-not $certs) {
    Write-Status FAIL 'Нет сертификата для подписи кода. Запусти с -CreateCert'
    return
}
$cert = $certs | Sort-Object NotAfter -Descending | Select-Object -First 1
Write-Status INFO "Подписываю сертификатом: $($cert.Subject) · до $('{0:dd.MM.yyyy}' -f $cert.NotAfter)"

# ── 2. Доверие ──────────────────────────────────────────────────────────────
if ($Trust) {
    if (-not (Test-IsAdmin)) { Write-Status FAIL '-Trust требует запуска от администратора'; return }
    if ($PSCmdlet.ShouldProcess('LocalMachine\Root + TrustedPublisher', "Доверять «$($cert.Subject)»")) {
        $tmp = Join-Path $env:TEMP "codesign_$($cert.Thumbprint).cer"
        Export-Certificate -Cert $cert -FilePath $tmp | Out-Null
        foreach ($store in 'Root', 'TrustedPublisher') {
            if (-not (Test-Path "Cert:\LocalMachine\$store\$($cert.Thumbprint)")) {
                Import-Certificate -FilePath $tmp -CertStoreLocation "Cert:\LocalMachine\$store" | Out-Null
                Write-Status OK "Добавлен в LocalMachine\$store"
            } else { Write-Status INFO "Уже есть в LocalMachine\$store" }
        }
        $cerOut = Join-Path (Get-ReportDir 'certificates') 'CodeSigning.cer'
        Copy-Item $tmp $cerOut -Force; Remove-Item $tmp
        Write-Status INFO "Для других ПК: $cerOut (импортировать в Root и TrustedPublisher или раздать по GPO)"
    }
}

# ── 3. Подпись ──────────────────────────────────────────────────────────────
$files = if (Test-Path $Path -PathType Leaf) { @(Get-Item $Path) } else {
    @(Get-ChildItem $Path -Recurse -File -Include *.ps1, *.psm1, *.psd1 | Where-Object { $_.FullName -notmatch '\\(\.venv|reports|\.git)\\' })
}
Write-Section "Подпись ($($files.Count) файлов)"
$stats = @{ signed = 0; skipped = 0; failed = 0 }
foreach ($f in $files) {
    $cur = Get-AuthenticodeSignature $f.FullName
    # Уже подписан этим же сертификатом и не изменён — пропускаем
    if ($cur.Status -eq 'Valid' -and $cur.SignerCertificate.Thumbprint -eq $cert.Thumbprint) { $stats.skipped++; continue }
    if (-not $PSCmdlet.ShouldProcess($f.FullName, 'Подписать')) { continue }
    $p = @{ FilePath = $f.FullName; Certificate = $cert; HashAlgorithm = 'SHA256' }
    if (-not $NoTimestamp) { $p.TimestampServer = $TimestampServer }
    try {
        $r = Set-AuthenticodeSignature @p -ErrorAction Stop
        $ok = $r.Status -in 'Valid', 'UnknownError'          # UnknownError = подписан, но сертификату ещё не доверяют
        if ($ok) { $stats.signed++ } else { $stats.failed++ }
        Write-Host ('  {0,-13}' -f $r.Status) -ForegroundColor $(if ($r.Status -eq 'Valid') { 'Green' } elseif ($ok) { 'Yellow' } else { 'Red' }) -NoNewline
        Write-Host $f.FullName.Replace($Path, '…') -ForegroundColor Gray
    } catch {
        $stats.failed++
        Write-Status FAIL "$($f.Name): $($_.Exception.Message)"
    }
}

Write-Host ''
Write-Status OK "Подписано: $($stats.signed)"
if ($stats.skipped) { Write-Status INFO "Уже подписаны и не менялись: $($stats.skipped)" }
if ($stats.failed) { Write-Status FAIL "Ошибок: $($stats.failed)" }
if (-not $Trust -and -not (Test-Path "Cert:\LocalMachine\TrustedPublisher\$($cert.Thumbprint)")) {
    Write-Host '  Сертификат ещё не доверенный → статус будет UnknownError. Запусти от админа с -Trust.' -ForegroundColor DarkYellow
}
Write-Host '  Текущая политика: ' -ForegroundColor DarkGray -NoNewline; Write-Host (Get-ExecutionPolicy) -ForegroundColor Cyan
