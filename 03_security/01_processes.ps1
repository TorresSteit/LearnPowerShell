<#
.SYNOPSIS
    Процессы вне системных папок с проверкой цифровой подписи и производителя — что подозрительно, подсвечено.

.DESCRIPTION
    Нормальные программы лежат в C:\Windows или C:\Program Files и подписаны производителем.
    Скрипт показывает всё остальное и для каждого процесса:
      ✔ подписано (кем)   ✖ не подписано   ⚠ запуск из Temp/Downloads/Public
    Не всё из списка опасно (Chrome, Telegram, Zoom ставятся в AppData и подписаны),
    но НЕподписанное из Temp/Downloads — повод проверить на virustotal.com.

.PARAMETER All
    Показать и процессы из системных папок тоже.

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\03_security\01_processes.ps1
        .\03_security\01_processes.ps1 -All

    Права админа: желательно (иначе путь у части процессов не виден).
    Хэш файла для virustotal:  Get-FileHash 'C:\путь\файл.exe'
    Глубже: .\10_security\Get-Persistence.ps1 -OnlySuspicious
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАК ПОНЯТЬ, ЧТО ЭТО ВИРУС (признаки по убыванию важности)
#   ✖ Не подписан + лежит в Temp / Downloads / AppData\Roaming / ProgramData / Users\Public
#   ✖ Имя маскируется под системное: svch0st.exe, csrss.exe НЕ в C:\Windows\System32,
#     explorer.exe НЕ в C:\Windows, «chrome.exe» в AppData\Roaming (настоящий — в Program Files или AppData\Local)
#   ✖ Случайное имя из букв/цифр: x7f3k9.exe, aB12cD.exe
#   ⚠ Подписан, но издатель неизвестный или «странный»
#   ⚠ Грузит CPU, когда ПК простаивает
#
# НОРМАЛЬНО (не пугайся)
#   ✔ Chrome, Teams, Zoom, Telegram, Slack, Spotify, OneDrive — ставятся в AppData\Local и подписаны
#   ✔ Обновлялки (GoogleUpdater, Dropbox) в ProgramData — если подписаны
#   ✔ Твои собственные программы/скрипты в папках проектов
#
# ЧТО ДЕЛАТЬ С ПОДОЗРИТЕЛЬНЫМ
#   1. Get-FileHash 'путь'  → вставить хэш на virustotal.com (файл не загружаешь — безопасно)
#   2. Если красное: отключить ПК от сети, Start-MpScan -ScanType FullScan, сообщить Виктору
#   3. НЕ удаляй сразу — сначала найди, откуда запускается: .\10_security\Get-Persistence.ps1
# ═══════════════════════════════════════════════════════════════════════════
param([switch]$All)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'PROCESSES' 'Процессы вне системных папок + проверка подписи'

$procs = Get-Process | Where-Object {
    $_.Path -and (
        $All -or (
            $_.Path -notlike "$env:windir\*" -and              # -notlike = не совпадает с шаблоном (* — любые символы)
            $_.Path -notlike "*\Program Files*" -and           # покрывает и Program Files (x86)
            $_.Path -notlike "*\WindowsApps\*"                 # приложения из Microsoft Store
        )
    )
} | Sort-Object Path -Unique                                    # один exe — одна строка (у Chrome их десятки)

$stats = @{ ok = 0; warn = 0 }
foreach ($p in ($procs | Sort-Object ProcessName)) {
    $sig = Get-AuthenticodeSignature -FilePath $p.Path -ErrorAction SilentlyContinue
    $signed = $sig.Status -eq 'Valid'
    $signer = if ($sig.SignerCertificate) { $sig.SignerCertificate.Subject -replace '^CN="?([^",]+).*', '$1' } else { '' }
    $badPlace = $p.Path -match '(?i)\\Temp\\|\\Downloads\\|\\Users\\Public\\|\\ProgramData\\[^\\]+\.exe$'

    if ($signed -and -not $badPlace) { $mark = '✔'; $color = 'Green'; $stats.ok++ }
    elseif ($signed)                 { $mark = '⚠'; $color = 'Yellow'; $stats.warn++ }
    else                             { $mark = '✖'; $color = 'Red'; $stats.warn++ }

    Write-Host "  $mark " -ForegroundColor $color -NoNewline
    Write-Host ('{0,-24}' -f $p.ProcessName) -ForegroundColor White -NoNewline
    Write-Host ('{0,-28}' -f $(if ($signed) { $signer } else { "не подписан ($($sig.Status))" })) -ForegroundColor $color -NoNewline
    Write-Host $p.Path -ForegroundColor DarkGray
}

Write-Host ''
Write-Status OK   "Подписано и из нормального места: $($stats.ok)"
if ($stats.warn) { Write-Status WARN "Стоит проверить: $($stats.warn)  → Get-FileHash <путь> и поиск хэша на virustotal.com" }
