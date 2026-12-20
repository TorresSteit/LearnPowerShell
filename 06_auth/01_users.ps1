<#
.SYNOPSIS
    Локальные учётные записи с оценкой: включена ли, когда входили, истекает ли пароль, админ ли.

.DESCRIPTION
    Это ЛОКАЛЬНЫЕ пользователи этого ПК (не доменные). Обычно должны быть выключены:
    Гость (RID 501) и встроенный Администратор (RID 500). RID — последнее число в SID,
    по нему встроенные учётки узнаются на любом языке Windows.
    Доменные учётки: .\11_ad\Get-ADAudit.ps1

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\06_auth\01_users.ps1

    Права админа: не нужны.
    Отключить учётку (от админа):  Disable-LocalUser -Name 'Guest'
    Сменить пароль (от админа):    Set-LocalUser -Name 'user' -Password (Read-Host -AsSecureString)
#>
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'LOCAL USERS' "Локальные учётки · $env:COMPUTERNAME"

# Кто в группе Администраторы (по SID — работает и на русской Windows)
$admins = @()
try { $admins = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop | ForEach-Object { $_.Name.Split('\')[-1] }) } catch { }

Write-Host ''
Write-Host ('  {0,-3} {1,-22} {2,-9} {3,-17} {4,-16} {5}' -f '', 'Имя', 'Статус', 'Последний вход', 'Пароль истекает', 'Заметки') -ForegroundColor DarkGray
foreach ($u in (Get-LocalUser | Sort-Object Enabled -Descending)) {
    $rid = $u.SID.Value.Split('-')[-1]
    $notes = @()
    if ($u.Name -in $admins)                     { $notes += 'АДМИН' }
    if ($rid -eq '500')                          { $notes += 'встроенный админ' }
    if ($rid -eq '501')                          { $notes += 'гость' }
    if ($rid -in '503', '504')                   { $notes += 'системная' }
    if ($u.Enabled -and -not $u.PasswordRequired) { $notes += 'пароль НЕ обязателен!' }
    if ($u.Enabled -and $u.LastLogon -and $u.LastLogon -lt (Get-Date).AddDays(-90)) { $notes += 'не входил 90+ дн.' }

    # Цвет: красный — включённый гость/встроенный админ или без пароля; серый — выключенные
    $color = if (-not $u.Enabled) { 'DarkGray' }
             elseif ($rid -in '500', '501' -or -not $u.PasswordRequired) { 'Red' }
             elseif ($u.Name -in $admins) { 'Yellow' }
             else { 'White' }
    $mark = if ($u.Enabled) { '●' } else { '○' }
    $last = if ($u.LastLogon) { '{0:dd.MM.yyyy HH:mm}' -f $u.LastLogon } else { 'никогда' }
    $exp  = if ($u.PasswordExpires) { '{0:dd.MM.yyyy}' -f $u.PasswordExpires } else { 'никогда' }
    Write-Host ('  {0,-3} {1,-22} {2,-9} {3,-17} {4,-16} {5}' -f $mark, $u.Name, $(if ($u.Enabled) { 'вкл' } else { 'выкл' }), $last, $exp, ($notes -join ', ')) -ForegroundColor $color
}
Write-Host ''
Write-Host '  ● включена   ○ выключена   Жёлтым — локальные админы, красным — то, что надо исправить.' -ForegroundColor DarkGray
