<#
.SYNOPSIS
    Бэкап папки в zip с ротацией: хранит последние N архивов, исключает мусор (.venv, .idea, reports, кэш).
    Исправлено: раньше архивы копились бесконечно и в них попадал .venv.
    Совет: -Destination лучше указывать на ДРУГОЙ диск / сетевую папку — бэкап на том же диске не спасёт.

    .\03_backup.ps1
    .\03_backup.ps1 -Source D:\Work -Destination \\nas\backup\taras -Keep 14

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\04_maintenance\03_backup.ps1
        .\04_maintenance\03_backup.ps1 -Destination D:\Backups -Keep 14

    Права админа: не нужны.
    Справка:  Get-Help .\04_maintenance\03_backup.ps1 -Full
#>
param(
    [string]$Source = (Split-Path -Parent $PSScriptRoot),
    [string]$Destination = "$env:USERPROFILE\Backups",
    [int]$Keep = 7,
    [string[]]$Exclude = @('.venv', '.idea', 'reports', '__pycache__', 'node_modules', '.git')
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
$Source = (Resolve-Path $Source).Path.TrimEnd('\')
$name = Split-Path $Source -Leaf
Write-Banner 'BACKUP' "$name → $Destination"

New-Item -ItemType Directory -Path $Destination -Force | Out-Null
$zip = Join-Path $Destination ("{0}_{1:yyyy-MM-dd_HHmm}.zip" -f $name, (Get-Date))

# Временная копия без исключённых папок → zip (Compress-Archive не умеет исключать)
$tmp = Join-Path $env:TEMP "backup_$([guid]::NewGuid().ToString('N'))"
$excludeRegex = '\\(' + (($Exclude | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')(\\|$)'
$files = Get-ChildItem $Source -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName.Substring($Source.Length) -notmatch $excludeRegex }
foreach ($f in $files) {
    $dst = Join-Path $tmp $f.FullName.Substring($Source.Length)
    New-Item -ItemType Directory -Path (Split-Path $dst) -Force | Out-Null
    Copy-Item $f.FullName $dst
}
Compress-Archive -Path (Join-Path $tmp '*') -DestinationPath $zip -CompressionLevel Optimal -Force
Remove-Item $tmp -Recurse -Force

$size = (Get-Item $zip).Length
Write-Status OK ("Архив: {0}  ({1}, файлов: {2})" -f $zip, (Format-Bytes $size), @($files).Count)

# Ротация
$old = Get-ChildItem $Destination -Filter "$name`_*.zip" | Sort-Object LastWriteTime -Descending | Select-Object -Skip $Keep
foreach ($o in $old) { Remove-Item $o.FullName; Write-Status INFO "Удалён старый: $($o.Name)" }
Write-Status INFO "Хранится архивов: $([Math]::Min($Keep, @(Get-ChildItem $Destination -Filter "$name`_*.zip").Count)) (лимит $Keep)"
