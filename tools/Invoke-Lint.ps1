<#
.SYNOPSIS
    Проверка качества кода: PSScriptAnalyzer (линтер) + тесты Pester.

.EXAMPLE
    .\tools\Invoke-Lint.ps1

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\tools\Invoke-Lint.ps1

    Права админа: не нужны.
    Справка:  Get-Help .\tools\Invoke-Lint.ps1 -Full
#>
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'LINT & TESTS' 'PSScriptAnalyzer + Pester'
$root = Split-Path -Parent $PSScriptRoot

foreach ($m in 'PSScriptAnalyzer', 'Pester') {
    if (-not (Get-Module -ListAvailable $m | Where-Object { $m -ne 'Pester' -or $_.Version.Major -ge 5 })) {
        Write-Status INFO "Ставлю $m (для текущего пользователя)…"
        Install-Module $m -Scope CurrentUser -Force -SkipPublisherCheck
    }
}

Write-Section 'PSScriptAnalyzer'
$exclude = 'PSAvoidUsingWriteHost', 'PSUseShouldProcessForStateChangingFunctions', 'PSUseApprovedVerbs', 'PSUseSingularNouns'
$issues = Invoke-ScriptAnalyzer -Path $root -Recurse -ExcludeRule $exclude |
    Where-Object { $_.ScriptPath -notmatch '\\\.venv\\' }
if ($issues) {
    foreach ($i in $issues | Sort-Object Severity -Descending) {
        $st = switch ("$($i.Severity)") { 'Error' { 'FAIL' } 'ParseError' { 'FAIL' } 'Warning' { 'WARN' } default { 'INFO' } }
        Write-Status $st ("{0}:{1}  {2}  {3}" -f ($i.ScriptPath.Replace($root, '').TrimStart('\')), $i.Line, $i.RuleName, $i.Message)
    }
} else { Write-Status OK 'Замечаний нет' }

Write-Section 'Pester'
Invoke-Pester -Path (Join-Path $root 'tests') -Output Detailed
