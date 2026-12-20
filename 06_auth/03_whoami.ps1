<#
.SYNOPSIS
    Кто я в системе — понятная карточка: имя, SID, домен, админ ли окно, уровень целостности,
    группы (важные подсвечены) и включённые привилегии.

.DESCRIPTION
    Полезно, когда непонятно, почему не хватает прав. Сравни вывод в обычном и админском окне:
    в админском уровень High, и появятся привилегии вроде SeDebugPrivilege.

.PARAMETER Raw
    Дополнительно показать сырой вывод whoami /all.

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\06_auth\03_whoami.ps1
        .\06_auth\03_whoami.ps1 -Raw

    Права админа: не нужны.
#>
param([switch]$Raw)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal $id
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Banner 'WHO AM I' $id.Name

function Show-Field($name, $value, $color = 'White') {
    Write-Host ('  {0,-20}' -f $name) -ForegroundColor DarkGray -NoNewline; Write-Host $value -ForegroundColor $color
}

Write-Section 'Учётная запись'
Show-Field 'Пользователь' $id.Name 'Cyan'
Show-Field 'SID' $id.User.Value
Show-Field 'Тип входа' $id.AuthenticationType
Show-Field 'Домен ПК' $(if ((Get-CimInstance Win32_ComputerSystem).PartOfDomain) { (Get-CimInstance Win32_ComputerSystem).Domain } else { 'нет (рабочая группа)' })
Show-Field 'Окно от админа' $(if ($isAdmin) { 'ДА (High)' } else { 'нет (Medium)' }) $(if ($isAdmin) { 'Green' } else { 'Yellow' })

# Группы: переводим SID → имя; важные подсвечиваем
Write-Section 'Группы'
$important = 'Administrators|Администраторы|Domain Admins|Администраторы домена|Remote Desktop|Удалённого рабочего стола|Backup|архива'
$groups = $id.Groups | ForEach-Object {
    try { $_.Translate([Security.Principal.NTAccount]).Value } catch { $_.Value }    # не переводится — показываем SID
} | Sort-Object -Unique
foreach ($g in $groups) {
    $color = if ($g -match $important) { 'Yellow' } elseif ($g -match '^(NT AUTHORITY|BUILTIN|NT-AUTORIT|ВСТРОЕННЫЕ)') { 'DarkGray' } else { 'White' }
    Write-Host "  • $g" -ForegroundColor $color
}

# Привилегии: парсим whoami /priv /fo csv — вывод CSV удобно превращать в объекты
Write-Section 'Привилегии'
$privs = whoami /priv /fo csv | Where-Object { $_ } | ConvertFrom-Csv      # пустые строки убираем
foreach ($p in $privs) {
    $props = @($p.PSObject.Properties.Value)                 # колонки локализованы, поэтому берём по позиции
    $enabled = $props[2] -match 'Enabled|Включен'
    Write-Host ('  {0} {1,-36}' -f $(if ($enabled) { '✔' } else { '·' }), $props[0]) -ForegroundColor $(if ($enabled) { 'Green' } else { 'DarkGray' }) -NoNewline
    Write-Host $props[1] -ForegroundColor DarkGray
}

if ($Raw) { Write-Section 'whoami /all'; whoami /all }
