<#
.SYNOPSIS
    Откат увольнения по бэкапу из Invoke-Offboarding.ps1: включает учётку, возвращает группы,
    описание и исходную OU. Пароль не восстанавливается — задай новый.

.EXAMPLE
    .\Restore-Offboarding.ps1 -BackupFile ..\reports\offboarding\ivanov_2026-12-20_1400.json -WhatIf

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        Get-ChildItem .\reports\offboarding     # найти бэкап
        .\11_ad\Restore-Offboarding.ps1 -BackupFile .\reports\offboarding\ivanov_2026-12-20_1400.json -WhatIf

    Права админа: права на изменение пользователей в AD.
    Справка:  Get-Help .\11_ad\Restore-Offboarding.ps1 -Full
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][string]$BackupFile,
    [string]$Server
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Import-Module ActiveDirectory
$ad = @{}; if ($Server) { $ad.Server = $Server }

$b = Get-Content $BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
Write-Banner 'RESTORE OFFBOARDING' "Откат · $($b.SamAccountName) · бэкап от $($b.Date)"

$u = Get-ADUser @ad -Identity $b.SamAccountName

$origOu = $b.DistinguishedName -replace '^CN=[^,]+,', ''
$curOu  = $u.DistinguishedName -replace '^CN=[^,]+,', ''
if ($curOu -ne $origOu -and $PSCmdlet.ShouldProcess($b.SamAccountName, "Вернуть в $origOu")) {
    Move-ADObject @ad -Identity $u.DistinguishedName -TargetPath $origOu
    Write-Status OK "Возвращён в $origOu"
    $u = Get-ADUser @ad -Identity $b.SamAccountName
}
foreach ($g in @($b.Groups)) {
    if ($PSCmdlet.ShouldProcess($g, "Добавить $($b.SamAccountName)")) {
        try { Add-ADGroupMember @ad -Identity $g -Members $u -ErrorAction Stop; Write-Status OK "Группа: $(($g -split ',')[0] -replace '^CN=')" }
        catch { Write-Status WARN "$g : $($_.Exception.Message)" }
    }
}
if ($PSCmdlet.ShouldProcess($b.SamAccountName, 'Вернуть описание')) {
    if ($b.Description) { Set-ADUser @ad -Identity $u -Description $b.Description } else { Set-ADUser @ad -Identity $u -Clear description }
    Write-Status OK 'Описание восстановлено'
}
if ($b.Enabled -and $PSCmdlet.ShouldProcess($b.SamAccountName, 'Включить учётку')) {
    Enable-ADAccount @ad -Identity $u
    Write-Status OK 'Учётка включена'
}
Write-Status INFO "Задай новый пароль: Set-ADAccountPassword $($b.SamAccountName) -Reset; Set-ADUser $($b.SamAccountName) -ChangePasswordAtLogon `$true"
