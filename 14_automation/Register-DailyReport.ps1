<#
.SYNOPSIS
    Создаёт задачу в Планировщике Windows: каждый будний день в 08:00 запускать Invoke-DailyReport.ps1.

.DESCRIPTION
    Запускать от администратора. По умолчанию задача работает, когда ты вошёл в систему.
    С -RunWhetherLoggedOn — работает всегда (спросит пароль твоей учётки; хранит его Windows).
    Удалить задачу: .\Register-DailyReport.ps1 -Unregister

.EXAMPLE
    .\Register-DailyReport.ps1
.EXAMPLE
    .\Register-DailyReport.ps1 -At '07:30' -EveryDay -RunWhetherLoggedOn

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\14_automation\Register-DailyReport.ps1                # будни 08:00
        .\14_automation\Register-DailyReport.ps1 -At 07:30 -EveryDay
        .\14_automation\Register-DailyReport.ps1 -Unregister    # удалить задачу

    Права админа: НУЖНЫ.
    Справка:  Get-Help .\14_automation\Register-DailyReport.ps1 -Full
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$At = '08:00',
    [switch]$EveryDay,
    [switch]$RunWhetherLoggedOn,
    [switch]$Unregister,
    [string]$TaskName = 'SysAdminKit - Daily Report'
)

$root = Split-Path -Parent $PSScriptRoot
Import-Module "$root\_lib\SysAdminKit.psm1" -Force
Write-Banner 'SCHEDULED TASK' $TaskName
Assert-Admin -Require | Out-Null

if ($Unregister) {
    if ($PSCmdlet.ShouldProcess($TaskName, 'Удалить задачу')) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
        Write-Status OK 'Задача удалена.'
    }
    return
}

$script = Join-Path $PSScriptRoot 'Invoke-DailyReport.ps1'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`"" -WorkingDirectory $PSScriptRoot

$trigger = if ($EveryDay) { New-ScheduledTaskTrigger -Daily -At $At }
           else { New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday, Tuesday, Wednesday, Thursday, Friday -At $At }

$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 30) `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartCount 2 -RestartInterval (New-TimeSpan -Minutes 5)

$user = "$env:USERDOMAIN\$env:USERNAME"
if ($PSCmdlet.ShouldProcess($TaskName, "Создать задачу ($At, от $user)")) {
    if ($RunWhetherLoggedOn) {
        $cred = Get-Credential -UserName $user -Message 'Пароль нужен, чтобы задача работала без входа в систему'
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings `
            -User $cred.UserName -Password $cred.GetNetworkCredential().Password -RunLevel Highest -Force | Out-Null
    } else {
        $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
    }
    $t = Get-ScheduledTask -TaskName $TaskName
    $next = ($t | Get-ScheduledTaskInfo).NextRunTime
    Write-Status OK "Задача создана. Следующий запуск: $next"
    Write-Status INFO "Запустить сейчас: Start-ScheduledTask -TaskName '$TaskName'"
    Write-Status INFO 'Посмотреть: taskschd.msc → Библиотека планировщика'
}
