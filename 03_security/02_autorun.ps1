<#
.SYNOPSIS
    Быстрый просмотр автозапуска из реестра и папок «Автозагрузка».

.DESCRIPTION
    Полный аудит с задачами планировщика, службами, WMI и проверкой подписи: 10_security\Get-Persistence.ps1

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\03_security\02_autorun.ps1

    Права админа: не нужны (HKLM читается и так).
    Справка:  Get-Help .\03_security\02_autorun.ps1 -Full
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАК ПОНЯТЬ РЕЗУЛЬТАТ
#   НОРМАЛЬНО В АВТОЗАПУСКЕ
#     ✔ SecurityHealth (Defender), драйверы (Realtek, Intel, NVIDIA, Synaptics), OneDrive, Teams,
#       Telegram, Zoom, Dropbox, Google Drive, утилиты производителя (Dell, Lenovo, HP)
#   ПОДОЗРИТЕЛЬНО
#     ⚠ Путь в Temp, AppData\Roaming, ProgramData с непонятным именем
#     ⚠ Команда начинается с powershell -enc / -w hidden, mshta http://..., wscript, rundll32 <странный.dll>
#     ⚠ Имя записи пустое, случайное (a1b2c3) или маскируется (Windows Update в HKCU\Run)
#     ⚠ Файл, на который указывает запись, не существует (остаток удалённой программы — не опасно, но мусор)
#   ЧТО ДЕЛАТЬ: полный аудит с проверкой подписи — .\10_security\Get-Persistence.ps1 -OnlySuspicious
# ═══════════════════════════════════════════════════════════════════════════
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

$keys = @(
    'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'
    'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
    'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce'
    'HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run'
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
)
foreach ($key in $keys) {
    if (-not (Test-Path $key)) { continue }
    $vals = (Get-ItemProperty $key).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS(Path|ParentPath|ChildName|Drive|Provider)$' }
    if (-not $vals) { continue }
    Write-Section ($key -replace 'Software\\Microsoft\\Windows\\CurrentVersion\\', '…\')
    foreach ($v in $vals) {
        $st = if ($v.Value -match '(?i)\\AppData\\|\\Temp\\|powershell|wscript|mshta') { 'WARN' } else { 'INFO' }
        Write-Status $st ("{0,-28} {1}" -f $v.Name, $v.Value)
    }
}
foreach ($f in [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup')) {
    $items = Get-ChildItem $f -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini'
    if ($items) { Write-Section "Папка: $f"; $items | ForEach-Object { Write-Status INFO $_.Name } }
}
Write-Host "`n  Полный аудит: ..\10_security\Get-Persistence.ps1 -Open" -ForegroundColor DarkGray
