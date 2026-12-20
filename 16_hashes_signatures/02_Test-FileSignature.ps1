<#
.SYNOPSIS
    Проверка цифровой подписи файлов: кто подписал, каким центром выдан сертификат, есть ли метка времени,
    не изменён ли файл после подписи. Для одного файла — подробная карточка с цепочкой сертификатов.

.DESCRIPTION
    КАК WINDOWS ПРОВЕРЯЕТ ПОДПИСЬ (подробно — КАК_РАБОТАЮТ_ХЭШИ_И_ПОДПИСИ.md, раздел 2)
      1. Достаёт из файла подпись и сертификат издателя.
      2. Расшифровывает подпись открытым ключом → получает хэш «как было при подписи».
      3. Считает хэш файла сейчас. Совпали → файл не меняли. Нет → HashMismatch.
      4. Проверяет сертификат: выдан доверенным центром, был действителен в момент подписи, не отозван.

    ТИПЫ ПОДПИСИ
      Authenticode — подпись вшита в сам файл (большинство программ).
      Catalog      — хэш файла записан в подписанный каталог Windows (системные файлы: notepad.exe, cmd.exe).

.PARAMETER Path
    Файл или папка.

.PARAMETER Recurse
    Для папки — с подпапками.

.PARAMETER OnlyProblems
    Показать только неподписанные и с ошибками.

.EXAMPLE
    .\16_hashes_signatures\02_Test-FileSignature.ps1 -Path C:\Windows\System32\notepad.exe
.EXAMPLE
    .\16_hashes_signatures\02_Test-FileSignature.ps1 -Path "C:\Program Files" -Recurse -OnlyProblems

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\16_hashes_signatures\02_Test-FileSignature.ps1 -Path C:\Windows\System32\notepad.exe
        .\16_hashes_signatures\02_Test-FileSignature.ps1 -Path "$env:USERPROFILE\Downloads" -OnlyProblems
        .\16_hashes_signatures\02_Test-FileSignature.ps1 -Path .\09_healthcheck\Invoke-HealthCheck.ps1

    Права админа: не нужны.
    Графически: ПКМ по файлу → Свойства → вкладка «Цифровые подписи».
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   ✔ Valid        — всё хорошо. Смотри только, ЧЕЙ издатель: Microsoft, Google, Dell — нормально;
#                    незнакомая фирма — погугли её.
#   ⚠ NotSigned    — подписи нет. Норма для скриптов, документов, старых/мелких утилит.
#                    Для установщика «известной» программы (Chrome, Zoom) — ПОДОЗРИТЕЛЬНО: настоящие всегда подписаны.
#   ✖ HashMismatch — файл изменён ПОСЛЕ подписи. Так выглядит заражённый/подменённый файл. Не запускать!
#   ⚠ NotTrusted   — подписан сертификатом, которому Windows не доверяет (самоподписанный / поддельный центр).
#   ⚠ UnknownError — сертификат отозван или истёк без метки времени. Отозванный = издатель сам сказал «ключ украли».
#   Метки времени нет + сертификат истёк — подпись перестанет считаться действительной.
# ═══════════════════════════════════════════════════════════════════════════════
param(
    [Parameter(Mandatory)][string]$Path,
    [switch]$Recurse,
    [switch]$OnlyProblems
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'DIGITAL SIGNATURE' $Path

if (-not (Test-Path -LiteralPath $Path)) { Write-Status FAIL 'Путь не найден'; return }
$item = Get-Item -LiteralPath $Path

# ── Один файл: подробная карточка ───────────────────────────────────────────
if (-not $item.PSIsContainer) {
    $s = Get-AuthenticodeSignature -LiteralPath $item.FullName
    $st = switch ("$($s.Status)") { 'Valid' { 'OK' } 'NotSigned' { 'WARN' } default { 'FAIL' } }
    Write-Section 'Подпись'
    Write-Status $st "Статус: $($s.Status)  ·  тип: $($s.SignatureType)"
    if ($s.StatusMessage -and $s.Status -ne 'Valid') { Write-Host "           └ $($s.StatusMessage)" -ForegroundColor DarkGray }
    if (-not $s.SignerCertificate) { Write-Host "`n  Подписи нет. Хэш для VirusTotal: $((Get-FileHash $item.FullName).Hash)" -ForegroundColor DarkGray; return }

    $c = $s.SignerCertificate
    Write-Section 'Сертификат издателя'
    $rows = [ordered]@{
        'Издатель (Subject)' = $c.Subject
        'Кем выдан (Issuer)' = $c.Issuer
        'Действует'          = ('{0:dd.MM.yyyy} – {1:dd.MM.yyyy}' -f $c.NotBefore, $c.NotAfter)
        'Отпечаток'          = $c.Thumbprint
        'Назначение'         = ($c.EnhancedKeyUsageList.FriendlyName -join ', ')
    }
    foreach ($k in $rows.Keys) { Write-Host ('  {0,-20} ' -f $k) -ForegroundColor DarkGray -NoNewline; Write-Host $rows[$k] }
    if ($c.NotAfter -lt (Get-Date)) { Write-Host '  Сертификат уже истёк — подпись держится только на метке времени.' -ForegroundColor Yellow }

    Write-Section 'Метка времени (TimeStamp)'
    if ($s.TimeStamperCertificate) { Write-Status OK "Есть · $($s.TimeStamperCertificate.Subject -replace '^CN="?([^",]+).*', '$1')" }
    else { Write-Status WARN 'Нет — когда сертификат истечёт, подпись станет недействительной' }

    # Цепочка доверия: строим её как Windows
    Write-Section 'Цепочка доверия'
    $chain = New-Object Security.Cryptography.X509Certificates.X509Chain
    $chain.ChainPolicy.RevocationMode = 'Online'       # проверить, не отозван ли (нужен интернет)
    $ok = $chain.Build($c)
    $i = 0
    foreach ($el in $chain.ChainElements) {
        $name = $el.Certificate.Subject -replace '^CN="?([^",]+).*', '$1'
        $role = if ($i -eq 0) { 'издатель' } elseif ($i -eq $chain.ChainElements.Count - 1) { 'корневой центр' } else { 'промежуточный' }
        Write-Host ('  ' + ('   ' * $i) + '└ ') -ForegroundColor DarkGray -NoNewline
        Write-Host $name -ForegroundColor $(if ($el.ChainElementStatus.Count) { 'Yellow' } else { 'Green' }) -NoNewline
        Write-Host "  ($role, до $('{0:dd.MM.yyyy}' -f $el.Certificate.NotAfter))" -ForegroundColor DarkGray
        $i++
    }
    if ($ok) { Write-Status OK 'Цепочка строится до доверенного корневого центра' }
    else { $chain.ChainStatus | ForEach-Object { Write-Status WARN "$($_.Status): $($_.StatusInformation.Trim())" } }
    return
}

# ── Папка: сводная таблица ──────────────────────────────────────────────────
$ext = '*.exe', '*.dll', '*.msi', '*.ps1', '*.psm1', '*.sys', '*.scr'
$files = @(Get-ChildItem -LiteralPath $Path -File -Include $ext -Recurse:$Recurse -ErrorAction SilentlyContinue)
if (-not $Recurse) { $files = @(Get-ChildItem -Path (Join-Path $Path '*') -File -Include $ext -ErrorAction SilentlyContinue) }
Write-Host "  Проверяю $($files.Count) файлов…" -ForegroundColor DarkGray

$stats = @{}
foreach ($f in $files) {
    $s = Get-AuthenticodeSignature -LiteralPath $f.FullName -ErrorAction SilentlyContinue
    $status = "$($s.Status)"
    $stats[$status] = 1 + [int]$stats[$status]
    if ($OnlyProblems -and $status -eq 'Valid') { continue }
    $color = switch ($status) { 'Valid' { 'Green' } 'NotSigned' { 'Yellow' } default { 'Red' } }
    $who = if ($s.SignerCertificate) { $s.SignerCertificate.Subject -replace '^CN="?([^",]+).*', '$1' } else { '—' }
    Write-Host ('  {0,-13}' -f $status) -ForegroundColor $color -NoNewline
    Write-Host ('{0,-30}' -f $(if ($who.Length -gt 29) { $who.Substring(0, 28) + '…' } else { $who })) -ForegroundColor Gray -NoNewline
    Write-Host $f.FullName.Replace($Path, '…') -ForegroundColor DarkGray
}
Write-Host ''
foreach ($k in $stats.Keys | Sort-Object) {
    $st = switch ($k) { 'Valid' { 'OK' } 'NotSigned' { 'WARN' } default { 'FAIL' } }
    Write-Status $st "$k : $($stats[$k])"
}
