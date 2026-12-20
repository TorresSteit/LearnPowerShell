<#
.SYNOPSIS
    Службы с автозапуском, которые сейчас остановлены.

.DESCRIPTION
    (Раньше тут по ошибке была копия 03_security\01_processes.ps1.)

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\02_system\02_services.ps1

    Права админа: не нужны.
    Справка:  Get-Help .\02_system\02_services.ps1 -Full
#>
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Section 'Автозапуск, но остановлены'

# Эти службы стартуют по событию и потом сами останавливаются — это нормально
$ignore = 'gupdate', 'gupdatem', 'edgeupdate', 'MapsBroker', 'sppsvc', 'RemoteRegistry', 'TrustedInstaller',
          'UsoSvc', 'BITS', 'wuauserv', 'DoSvc', 'ShellHWDetection', 'CDPSvc', 'WbioSrvc', 'GoogleUpdater*', 'MicrosoftEdgeElevationService'

$stopped = Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State<>'Running'" |
    Where-Object { $n = $_.Name; -not ($ignore | Where-Object { $n -like $_ }) } |
    Sort-Object DisplayName

if ($stopped) {
    foreach ($s in $stopped) { Write-Status WARN ("{0,-30} {1}" -f $s.Name, $s.DisplayName) }
    Write-Host "`n  Запустить: Start-Service <имя>   ·   Почему упала: 07_logs\01_errors.ps1" -ForegroundColor DarkGray
} else {
    Write-Status OK 'Все автоматические службы работают'
}
