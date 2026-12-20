<#
.SYNOPSIS
    Очищали ли журналы Security/System — признак заметания следов.

.DESCRIPTION
    Важно: журнал перезаписывается по кругу, поэтому ответ верен только для периода, который он хранит.

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\07_logs\04_log_cleared.ps1

    Права админа: НУЖНЫ (журнал Security).
    Справка:  Get-Help .\07_logs\04_log_cleared.ps1 -Full
#>
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Section 'Очистка журналов'

foreach ($chk in @(@{ Log = 'Security'; Id = 1102 }, @{ Log = 'System'; Id = 104 })) {
    try {
        $oldest = Get-WinEvent -LogName $chk.Log -Oldest -MaxEvents 1 -ErrorAction Stop
    } catch { Write-Status SKIP "$($chk.Log): нет доступа (нужен админ)"; continue }

    $since = '{0:dd.MM.yyyy}' -f $oldest.TimeCreated
    $cleared = @(Get-WinEvent -FilterHashtable @{ LogName = $chk.Log; Id = $chk.Id } -MaxEvents 5 -ErrorAction SilentlyContinue)
    if ($cleared.Count) {
        foreach ($e in $cleared) {
            $who = ([xml]$e.ToXml()).SelectNodes('//*[local-name()="SubjectUserName"]') | Select-Object -First 1 -ExpandProperty '#text'
            Write-Status FAIL ("{0}: ОЧИЩЕН {1:dd.MM.yyyy HH:mm}, кто: {2}" -f $chk.Log, $e.TimeCreated, $(if ($who) { $who } else { '?' }))
        }
    } else {
        Write-Status OK "$($chk.Log): очисток не было с $since (старше журнал не хранит)"
    }
}
