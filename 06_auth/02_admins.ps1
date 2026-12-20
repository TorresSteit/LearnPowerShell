<#
.SYNOPSIS
    Кто имеет права администратора на этом ПК — с раскрытием доменных групп и пометкой «лишних».

.DESCRIPTION
    Группа ищется по SID S-1-5-32-544, поэтому работает и на русской Windows («Администраторы»).
    Если Get-LocalGroupMember падает (известный баг с «осиротевшими» SID удалённых учёток) —
    используется запасной способ через ADSI.
    Обычный сотрудник НЕ должен быть локальным админом: так любой вирус получает полные права.

.PARAMETER Allowed
    Кто МОЖЕТ быть админом (остальные помечаются жёлтым). Шаблоны через *.

.EXAMPLE
    .\06_auth\02_admins.ps1 -Allowed 'Administrator', 'Domain Admins', 'adm-*'

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\06_auth\02_admins.ps1

    Права админа: не нужны.
    Убрать из админов (от админа):  Remove-LocalGroupMember -SID S-1-5-32-544 -Member 'ДОМЕН\user'
    На многих ПК сразу:            .\10_security\Invoke-SecurityBaseline.ps1 -ListPath .\computers.txt
#>
param([string[]]$Allowed = @('Administrator', 'Администратор', 'Domain Admins', 'Администраторы домена', 'adm-*'))
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

$groupName = (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
Write-Banner 'LOCAL ADMINS' "Группа «$groupName» на $env:COMPUTERNAME"

try {
    $members = Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop |
        Select-Object Name, ObjectClass, @{ N = 'Source'; E = { "$($_.PrincipalSource)" } }
} catch {
    Write-Status INFO 'Get-LocalGroupMember не справился — использую ADSI'
    $grp = [ADSI]"WinNT://./$groupName,group"
    $members = $grp.psbase.Invoke('Members') | ForEach-Object {
        $path = $_.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $_, $null)
        $cls  = $_.GetType().InvokeMember('Class', 'GetProperty', $null, $_, $null)
        [pscustomobject]@{ Name = (($path -replace '^WinNT://', '') -replace '/', '\'); ObjectClass = $cls; Source = '' }
    }
}

Write-Host ''
$extra = 0
foreach ($m in $members) {
    $short = $m.Name.Split('\')[-1]
    $ok = [bool]($Allowed | Where-Object { $short -like $_ })
    if (-not $ok) { $extra++ }
    $icon = if ("$($m.ObjectClass)" -match 'Group') { '👥' } else { '👤' }
    Write-Host ("  $icon ") -NoNewline
    Write-Host ('{0,-40}' -f $m.Name) -ForegroundColor $(if ($ok) { 'Green' } else { 'Yellow' }) -NoNewline
    Write-Host ('{0,-8} {1}' -f $m.ObjectClass, $m.Source) -ForegroundColor DarkGray

    # Доменная группа — покажем, кто в ней (если есть модуль AD)
    if ("$($m.ObjectClass)" -match 'Group' -and $m.Name -match '\\' -and (Get-Module -ListAvailable ActiveDirectory)) {
        try {
            Get-ADGroupMember -Identity $short -Recursive -ErrorAction Stop | Select-Object -First 15 |
                ForEach-Object { Write-Host "        └ $($_.SamAccountName)" -ForegroundColor DarkGray }
        } catch { }
    }
}
Write-Host ''
if ($extra) { Write-Status WARN "Не из списка разрешённых: $extra (жёлтые). Проверь, нужны ли им права админа." }
else { Write-Status OK 'Только разрешённые учётки' }
