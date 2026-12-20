<#
.SYNOPSIS
    Хэш файла (или всех файлов папки) + цифровая подпись + ссылка на VirusTotal.
    Умеет сравнить с ожидаемым хэшем с сайта производителя.

.DESCRIPTION
    ЧТО ТАКОЕ ХЭШ (подробно — КАК_РАБОТАЮТ_ХЭШИ_И_ПОДПИСИ.md, раздел 1)
      «Отпечаток пальца» файла: один и тот же файл → всегда один и тот же хэш.
      Изменился 1 байт → хэш совсем другой. По хэшу файл восстановить нельзя.

    ДЛЯ ЧЕГО ЭТОТ СКРИПТ
      1. Скачал ISO/установщик → сравни хэш с сайтом (-Expected). Совпало = файл настоящий.
      2. Подозрительный exe → скопируй ссылку VirusTotal, открой в браузере.
         На VirusTotal уходит ТОЛЬКО хэш (по ссылке), сам файл — нет.
      3. Перед/после копирования важных файлов — убедиться, что не побились.

.PARAMETER Path
    Файл или папка.

.PARAMETER Algorithm
    SHA256 (по умолчанию), SHA1, MD5, SHA512.

.PARAMETER Expected
    Ожидаемый хэш с сайта — скрипт скажет, совпал ли.

.PARAMETER Recurse
    Для папки — включая подпапки.

.PARAMETER ExportCsv
    Сохранить список хэшей в CSV.

.EXAMPLE
    .\16_hashes_signatures\01_Get-FileHashInfo.ps1 -Path "$env:USERPROFILE\Downloads\ubuntu.iso" -Expected 'a435f6f3…'
.EXAMPLE
    .\16_hashes_signatures\01_Get-FileHashInfo.ps1 -Path "$env:USERPROFILE\Downloads" -ExportCsv

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\16_hashes_signatures\01_Get-FileHashInfo.ps1 -Path C:\Windows\notepad.exe
        .\16_hashes_signatures\01_Get-FileHashInfo.ps1 -Path "$env:USERPROFILE\Downloads"
        .\16_hashes_signatures\01_Get-FileHashInfo.ps1 -Path .\file.iso -Expected '<хэш с сайта>'

    Права админа: не нужны.
    Классика:  Get-FileHash .\file.exe           certutil -hashfile .\file.exe SHA256
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   Expected СОВПАЛ        — файл тот самый, что выложил производитель. Можно ставить.
#   Expected НЕ совпал     — файл повреждён при скачивании ИЛИ подменён. НЕ запускай, скачай заново с официального сайта.
#   Подпись Valid          — издатель известен, файл не меняли. Нормально.
#   Подпись NotSigned      — для установщика из интернета ⚠ подозрительно; для своих скриптов, документов, архивов — нормально.
#   Подпись HashMismatch   — ✖ файл ИЗМЕНЁН после подписи. Очень подозрительно.
#   На VirusTotal:  0 из 70 — чисто · 1–3 — часто ложные срабатывания мелких антивирусов · 5+ — вредонос.
#                   «Файл не найден» — его никто не загружал. Для редкого exe из интернета это ⚠ повод насторожиться.
# ═══════════════════════════════════════════════════════════════════════════════
param(
    [Parameter(Mandatory)][string]$Path,
    [ValidateSet('SHA256', 'SHA1', 'MD5', 'SHA512')][string]$Algorithm = 'SHA256',
    [string]$Expected,
    [switch]$Recurse,
    [switch]$ExportCsv
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'FILE HASH' "$Algorithm · $Path"

if (-not (Test-Path -LiteralPath $Path)) { Write-Status FAIL 'Путь не найден'; return }
$item = Get-Item -LiteralPath $Path
$files = if ($item.PSIsContainer) { @(Get-ChildItem -LiteralPath $Path -File -Recurse:$Recurse -ErrorAction SilentlyContinue) } else { @($item) }
if ($Algorithm -in 'MD5', 'SHA1') { Write-Status WARN "$Algorithm устарел и подделывается — для безопасности используй SHA256" }

$rows = New-Object System.Collections.Generic.List[object]
$execExt = '.exe', '.dll', '.msi', '.ps1', '.sys', '.scr', '.bat', '.cmd', '.vbs', '.js', '.com'
foreach ($f in $files) {
    $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm $Algorithm -ErrorAction SilentlyContinue).Hash
    if (-not $h) { continue }
    $sig = $null; $sigTxt = ''; $sigColor = 'DarkGray'
    if ($f.Extension -in $execExt) {
        $sig = Get-AuthenticodeSignature -LiteralPath $f.FullName -ErrorAction SilentlyContinue
        $signer = if ($sig.SignerCertificate) { $sig.SignerCertificate.Subject -replace '^CN="?([^",]+).*', '$1' } else { '' }
        $sigTxt = "$($sig.Status)$(if ($signer) { " · $signer" })"
        $sigColor = switch ("$($sig.Status)") { 'Valid' { 'Green' } 'NotSigned' { 'Yellow' } default { 'Red' } }
    }
    $sha256 = if ($Algorithm -eq 'SHA256') { $h } else { (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash }
    $vt = "https://www.virustotal.com/gui/file/$($sha256.ToLower())"
    $rows.Add([pscustomobject]@{ File = $f.FullName; Size = $f.Length; Hash = $h; Signature = $sigTxt; VirusTotal = $vt })

    Write-Host ''
    Write-Host "  📄 $($f.Name)" -ForegroundColor White -NoNewline
    Write-Host "   $(Format-Bytes $f.Length)" -ForegroundColor DarkGray
    Write-Host "     $Algorithm  " -ForegroundColor DarkGray -NoNewline; Write-Host $h -ForegroundColor Cyan
    if ($sigTxt) { Write-Host '     Подпись ' -ForegroundColor DarkGray -NoNewline; Write-Host $sigTxt -ForegroundColor $sigColor }
    Write-Host '     VT      ' -ForegroundColor DarkGray -NoNewline; Write-Host $vt -ForegroundColor DarkCyan
}

# ── Сравнение с ожидаемым ───────────────────────────────────────────────────
if ($Expected) {
    Write-Host ''
    $exp = $Expected.Trim().Replace(' ', '').ToUpper()
    $match = $rows | Where-Object { $_.Hash -eq $exp }
    if ($match) { Write-Status OK "СОВПАДАЕТ с ожидаемым — файл подлинный: $($match[0].File)" }
    else { Write-Status FAIL 'НЕ СОВПАДАЕТ! Файл повреждён или подменён. Не запускай — скачай заново с официального сайта.' }
}

# ── Дубликаты (для папки) ───────────────────────────────────────────────────
if ($rows.Count -gt 1) {
    $dups = $rows | Group-Object Hash | Where-Object Count -gt 1
    if ($dups) {
        Write-Section 'Одинаковые файлы (совпадает хэш)'
        foreach ($d in $dups) {
            Write-Host "  $(Format-Bytes $d.Group[0].Size) × $($d.Count):" -ForegroundColor Yellow
            $d.Group | ForEach-Object { Write-Host "     $($_.File)" -ForegroundColor Gray }
        }
    }
}

if ($ExportCsv) {
    $csv = Join-Path (Get-ReportDir 'hashes') ("hashes_{0:yyyy-MM-dd_HHmm}.csv" -f (Get-Date))
    $rows | Export-Csv $csv -NoTypeInformation -Encoding UTF8 -Delimiter ';'
    Write-Host ''; Write-Status OK "CSV: $csv"
}
Write-Host ''
Write-Host "  Файлов: $($rows.Count)" -ForegroundColor DarkGray
