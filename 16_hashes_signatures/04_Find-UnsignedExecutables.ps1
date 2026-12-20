<#
.SYNOPSIS
    Охота на вредоносы: ищет исполняемые файлы и скрипты в местах, где их любят прятать
    (AppData, Temp, ProgramData, Public, Downloads, автозагрузка), проверяет подпись,
    считает хэш и (по желанию) спрашивает VirusTotal — отправляется ТОЛЬКО хэш, не файл.

.DESCRIPTION
    ПОЧЕМУ ИМЕННО ЭТИ ПАПКИ
      Чтобы записать файл в C:\Windows или C:\Program Files, нужны права админа.
      В AppData, Temp, Downloads, ProgramData, C:\Users\Public может писать ЛЮБОЙ пользователь —
      поэтому вредоносы, запущенные из письма или браузера, кладут себя туда.

    VIRUSTOTAL API (необязательно)
      Бесплатный ключ: зарегистрируйся на virustotal.com → профиль → API Key.
      Лимит бесплатного: 4 запроса в минуту, 500 в день → скрипт сам делает паузы.
      Отправляется только SHA256 — содержимое файла никуда не уходит.

.PARAMETER VirusTotalApiKey
    Ключ API VirusTotal. Можно положить в config.psd1 → Security.VirusTotalApiKey.

.PARAMETER IncludeSigned
    Показывать и подписанные файлы (по умолчанию — только неподписанные/с проблемами).

.PARAMETER Days
    Только файлы, изменённые за последние N дней (быстрее и точнее при расследовании).

.EXAMPLE
    .\16_hashes_signatures\04_Find-UnsignedExecutables.ps1
.EXAMPLE
    .\16_hashes_signatures\04_Find-UnsignedExecutables.ps1 -Days 7 -VirusTotalApiKey '<ключ>'

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\16_hashes_signatures\04_Find-UnsignedExecutables.ps1
        .\16_hashes_signatures\04_Find-UnsignedExecutables.ps1 -Days 7
        .\16_hashes_signatures\04_Find-UnsignedExecutables.ps1 -Days 30 -VirusTotalApiKey '<твой ключ>'

    Права админа: желательно (чтобы видеть папки всех пользователей и ProgramData целиком).
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   Неподписанный файл — ещё НЕ вирус. В AppData много нормального неподписанного: плагины, Python, Node, игры, твои утилиты.
#   Смотри на сочетание признаков:
#     ✖ Temp / Downloads / Public + .exe/.scr/.vbs/.js + НЕ подписан + создан недавно — проверить в первую очередь
#     ✖ Случайное имя (a8f3k2.exe), двойное расширение (invoice.pdf.exe), иконка документа у exe
#     ✖ .scr, .vbs, .js, .hta в пользовательских папках — почти всегда мусор или вредонос
#     ⚠ Неподписанный .dll рядом с подписанным .exe в AppData — техника «DLL sideloading»
#   VirusTotal:  0 — чисто · 1–3 — вероятно ложное срабатывание · 5+ — вредонос · «не найден» — уникальный файл, ⚠ насторожиться
#   ЧТО ДЕЛАТЬ при находке: не удалять сразу → отключить ПК от сети → Start-MpScan -ScanType FullScan →
#   найти, откуда запускается (10_security\Get-Persistence.ps1) → сообщить.
# ═══════════════════════════════════════════════════════════════════════════════
param(
    [string]$VirusTotalApiKey,
    [switch]$IncludeSigned,
    [int]$Days = 0
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'HUNT: UNSIGNED EXECUTABLES' $(if ($Days) { "Изменённые за $Days дн." } else { 'Все файлы в рискованных папках' })
Assert-Admin | Out-Null
if (-not $VirusTotalApiKey) { $VirusTotalApiKey = (Get-KitConfig).Security.VirusTotalApiKey }

# Рискованные места: для всех профилей пользователей + общие
$places = New-Object System.Collections.Generic.List[string]
foreach ($prof in (Get-ChildItem 'C:\Users' -Directory -ErrorAction SilentlyContinue | Where-Object Name -notin 'Default', 'Default User', 'All Users')) {
    foreach ($sub in 'AppData\Roaming', 'AppData\Local\Temp', 'Downloads', 'Desktop', 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup') {
        $p = Join-Path $prof.FullName $sub; if (Test-Path $p) { $places.Add($p) }
    }
}
foreach ($p in "$env:ProgramData", 'C:\Users\Public', "$env:windir\Temp") { if (Test-Path $p) { $places.Add($p) } }

$ext = '.exe', '.dll', '.scr', '.ps1', '.vbs', '.js', '.hta', '.bat', '.cmd', '.msi', '.jar', '.lnk'
$always = '.scr', '.vbs', '.js', '.hta'                 # эти показываем всегда — в пользовательских папках им почти нечего делать
$cutoff = if ($Days) { (Get-Date).AddDays(-$Days) } else { [datetime]::MinValue }

Write-Host "  Ищу в $($places.Count) папках…" -ForegroundColor DarkGray
$found = New-Object System.Collections.Generic.List[object]
foreach ($place in $places) {
    Get-ChildItem -LiteralPath $place -File -Recurse -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in $ext -and $_.LastWriteTime -ge $cutoff } |
        ForEach-Object {
            $sig = Get-AuthenticodeSignature -LiteralPath $_.FullName -ErrorAction SilentlyContinue
            $status = "$($sig.Status)"
            if ($status -eq 'Valid' -and -not $IncludeSigned -and $_.Extension -notin $always) { return }
            $found.Add([pscustomobject]@{
                File     = $_.FullName
                Ext      = $_.Extension
                Size     = $_.Length
                Modified = $_.LastWriteTime
                Status   = $status
                Signer   = $(if ($sig.SignerCertificate) { $sig.SignerCertificate.Subject -replace '^CN="?([^",]+).*', '$1' } else { '' })
                SHA256   = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
                VT       = ''
            })
        }
}

# ── VirusTotal ──────────────────────────────────────────────────────────────
if ($VirusTotalApiKey -and $found.Count) {
    Write-Section "VirusTotal (только хэши, 4 запроса/мин)"
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $toCheck = $found | Where-Object { $_.Ext -notin '.lnk', '.ps1', '.bat', '.cmd' -and $_.SHA256 } | Select-Object -First 40
    $n = 0
    foreach ($f in $toCheck) {
        if ($n -gt 0 -and $n % 4 -eq 0) { Write-Host '  …пауза 60 с (лимит бесплатного API)' -ForegroundColor DarkGray; Start-Sleep 61 }
        $n++
        try {
            $r = Invoke-RestMethod -Uri "https://www.virustotal.com/api/v3/files/$($f.SHA256)" -Headers @{ 'x-apikey' = $VirusTotalApiKey } -ErrorAction Stop
            $st = $r.data.attributes.last_analysis_stats
            $f.VT = "$($st.malicious)/$($st.malicious + $st.undetected + $st.harmless + $st.suspicious)"
        } catch {
            $f.VT = if ($_.Exception.Response.StatusCode.value__ -eq 404) { 'не найден' } else { 'ошибка' }
        }
        Write-Host ('  {0,-10} {1}' -f $f.VT, (Split-Path $f.File -Leaf)) -ForegroundColor $(if ($f.VT -match '^([5-9]|\d\d+)/') { 'Red' } elseif ($f.VT -match '^[1-4]/') { 'Yellow' } else { 'Gray' })
    }
}

# ── Вывод ───────────────────────────────────────────────────────────────────
Write-Section "Найдено: $($found.Count)"
foreach ($f in ($found | Sort-Object Modified -Descending | Select-Object -First 80)) {
    $danger = $f.Ext -in $always -or ($f.File -match '(?i)\\Temp\\|\\Downloads\\|\\Public\\' -and $f.Ext -in '.exe', '.scr') -or $f.File -match '\.\w{2,4}\.(exe|scr|js|vbs)$' -or $f.VT -match '^([5-9]|\d\d+)/'
    $color = if ($danger) { 'Red' } elseif ($f.Status -ne 'Valid') { 'Yellow' } else { 'Gray' }
    Write-Host ('  {0:dd.MM.yy HH:mm}  ' -f $f.Modified) -ForegroundColor DarkGray -NoNewline
    Write-Host ('{0,-11}' -f $f.Status) -ForegroundColor $color -NoNewline
    if ($f.VT) { Write-Host ('VT {0,-9} ' -f $f.VT) -ForegroundColor $color -NoNewline }
    Write-Host $f.File -ForegroundColor $color
}
if ($found.Count -gt 80) { Write-Host "  … ещё $($found.Count - 80) — смотри CSV" -ForegroundColor DarkGray }

$csv = Join-Path (Get-ReportDir 'hunt') ("unsigned_{0}_{1:yyyy-MM-dd_HHmm}.csv" -f $env:COMPUTERNAME, (Get-Date))
$found | Export-Csv $csv -NoTypeInformation -Encoding UTF8 -Delimiter ';'
Write-Host ''
Write-Status INFO "Полный список с хэшами: $csv"
Write-Host '  Красным — проверить в первую очередь. Ссылка на VT вручную: https://www.virustotal.com/gui/file/<SHA256>' -ForegroundColor DarkGray
