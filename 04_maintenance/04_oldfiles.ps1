<#
.SYNOPSIS
    Старые файлы в папке (по умолчанию «Загрузки», старше 30 дней) — список, итог по размеру,
    и по желанию перенос в архивную папку (безопаснее, чем удаление).

.DESCRIPTION
    По умолчанию только показывает. С -MoveTo переносит найденное в указанную папку,
    сохраняя структуру подпапок. Поддерживает -WhatIf.

.EXAMPLE
    .\04_maintenance\04_oldfiles.ps1
.EXAMPLE
    .\04_maintenance\04_oldfiles.ps1 -Days 90 -MoveTo "$env:USERPROFILE\Downloads\_old" -WhatIf

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\04_maintenance\04_oldfiles.ps1
        .\04_maintenance\04_oldfiles.ps1 -Days 90
        .\04_maintenance\04_oldfiles.ps1 -MoveTo "$env:USERPROFILE\Downloads\_old" -WhatIf
        .\04_maintenance\04_oldfiles.ps1 -MoveTo "$env:USERPROFILE\Downloads\_old"

    Права админа: не нужны.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Path = "$env:USERPROFILE\Downloads",
    [int]$Days = 30,
    [string]$MoveTo
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'OLD FILES' "$Path · старше $Days дн."

$cutoff = (Get-Date).AddDays(-$Days)                       # дата «N дней назад»

$old = @(Get-ChildItem $Path -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt $cutoff -and (-not $MoveTo -or $_.FullName -notlike "$MoveTo*") } |   # -lt = меньше (то есть старше даты)
    Sort-Object LastWriteTime)                              # самые старые сверху

if (-not $old.Count) { Write-Status OK "Файлов старше $Days дн. нет"; return }

# Группы по возрасту — сразу видно, сколько там «совсем древнего»
Write-Section 'По возрасту'
$buckets = [ordered]@{ '1+ год' = 365; '6–12 мес.' = 180; '3–6 мес.' = 90; "$Days дн.–3 мес." = $Days }
$prev = [int]::MaxValue
foreach ($b in $buckets.GetEnumerator()) {
    $inBucket = @($old | Where-Object { $d = ((Get-Date) - $_.LastWriteTime).TotalDays; $d -ge $b.Value -and $d -lt $prev })
    $prev = $b.Value
    if (-not $inBucket.Count) { continue }
    $sz = ($inBucket | Measure-Object Length -Sum).Sum
    Write-Host ('  {0,-16} {1,5} шт. {2,10}' -f $b.Key, $inBucket.Count, (Format-Bytes $sz)) -ForegroundColor $(if ($b.Value -ge 365) { 'Yellow' } else { 'Gray' })
}

Write-Section 'Самые старые (первые 20)'
foreach ($f in ($old | Select-Object -First 20)) {
    Write-Host ('  {0:dd.MM.yyyy}  {1,10}  ' -f $f.LastWriteTime, (Format-Bytes $f.Length)) -ForegroundColor DarkGray -NoNewline
    Write-Host $f.FullName.Replace($Path, '…')
}

$total = ($old | Measure-Object Length -Sum).Sum
Write-Host ''
Write-Status INFO ("Итого: {0} файлов, {1}" -f $old.Count, (Format-Bytes $total))

if ($MoveTo) {
    $moved = 0
    foreach ($f in $old) {
        $dest = Join-Path $MoveTo $f.FullName.Substring($Path.TrimEnd('\').Length)    # сохраняем подпапки
        if ($PSCmdlet.ShouldProcess($f.FullName, "Перенести в $dest")) {
            New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null
            Move-Item -LiteralPath $f.FullName -Destination $dest -Force
            $moved++
        }
    }
    if ($moved) { Write-Status OK "Перенесено: $moved → $MoveTo" }
} else {
    Write-Host '  Перенести в архив: добавь  -MoveTo "$env:USERPROFILE\Downloads\_old" -WhatIf' -ForegroundColor DarkGray
}
