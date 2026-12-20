<#
.SYNOPSIS
    Учебный: Get-Member — из чего состоит объект (свойства и методы), красиво и по группам.

.DESCRIPTION
    В PowerShell команды возвращают ОБЪЕКТЫ, а не текст. Get-Member показывает,
    из чего объект состоит:
      • Property  — данные (Name, Id, WorkingSet…), их выводят и фильтруют;
      • Method    — действия (Kill(), Refresh()…), их вызывают:  $p.Kill()
    Это первое, что делают, когда не знают, какие поля можно вывести или отфильтровать.

.PARAMETER Command
    Какую команду исследовать. По умолчанию Get-Process.

.PARAMETER Name
    Показать только члены, в имени которых есть этот текст (например: Memory).

.EXAMPLE
    .\01_pipeline\01_members.ps1
.EXAMPLE
    .\01_pipeline\01_members.ps1 -Command 'Get-Service'
.EXAMPLE
    .\01_pipeline\01_members.ps1 -Command 'Get-Date' -Name Day

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\01_pipeline\01_members.ps1
        .\01_pipeline\01_members.ps1 -Command 'Get-Service'
        .\01_pipeline\01_members.ps1 -Command 'Get-ChildItem C:\Windows' -Name Time

    Права админа: не нужны.
    Классика без скрипта:  Get-Process | Get-Member
#>
param(
    [string]$Command = 'Get-Process',
    [string]$Name = '*'
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

# Invoke-Expression выполняет строку как команду; берём ПЕРВЫЙ объект — у всех одинаковое устройство
$sample = Invoke-Expression $Command | Select-Object -First 1
if (-not $sample) { Write-Status FAIL "Команда '$Command' ничего не вернула"; return }

$typeName = $sample.GetType().FullName                       # полное имя типа .NET
Write-Banner 'GET-MEMBER' "$Command  →  [$typeName]"

# Get-Member возвращает описание каждого члена: Name, MemberType, Definition
$members = $sample | Get-Member | Where-Object { $_.Name -like "*$($Name.Trim('*'))*" }

# Группируем: сначала свойства (это то, что чаще всего нужно), потом методы
$groups = [ordered]@{
    'Свойства (Property) — можно выводить и фильтровать' = 'Property', 'NoteProperty', 'ScriptProperty', 'AliasProperty', 'CodeProperty'
    'Методы (Method) — можно вызывать: $obj.Метод()'    = 'Method', 'ScriptMethod'
}
foreach ($g in $groups.GetEnumerator()) {
    $list = @($members | Where-Object { "$($_.MemberType)" -in $g.Value })
    if (-not $list) { continue }
    Write-Section "$($g.Key) · $($list.Count)"
    foreach ($m in $list) {
        # Definition выглядит как "long WorkingSet {get;}" — первое слово это тип значения
        $type = ($m.Definition -split ' ')[0]
        $value = ''
        if ("$($m.MemberType)" -notlike '*Method') {
            try { $value = "$($sample.($m.Name))" } catch { }      # текущее значение у примера
            if ($value.Length -gt 45) { $value = $value.Substring(0, 44) + '…' }
        }
        Write-Host ('  {0,-28}' -f $m.Name) -ForegroundColor White -NoNewline
        Write-Host ('{0,-22}' -f $type) -ForegroundColor DarkCyan -NoNewline
        Write-Host $value -ForegroundColor DarkGray
    }
}

Write-Host ''
Write-Host '  Как использовать:' -ForegroundColor Yellow
Write-Host "    $Command | Select-Object Name, <свойство>" -ForegroundColor Gray
Write-Host "    $Command | Where-Object { `$_.<свойство> -gt 100 }" -ForegroundColor Gray
Write-Host "    $Command | Sort-Object <свойство> -Descending" -ForegroundColor Gray
