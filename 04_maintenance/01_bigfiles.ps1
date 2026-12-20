<#
.SYNOPSIS
    Что занимает место в папке: по типам файлов (с полосками) + топ самых больших файлов.

.DESCRIPTION
    Group-Object собирает файлы с одинаковым расширением в группы, потом для каждой группы
    считаем количество и суммарный размер. Плюс отдельный список самых крупных файлов —
    обычно 3–5 файлов (ISO, видео, архивы) и есть ответ на «куда делось место».

.PARAMETER Path
    Какую папку смотреть (по умолчанию «Загрузки»).

.PARAMETER Top
    Сколько самых больших файлов показать.

.EXAMPLE
    .\04_maintenance\01_bigfiles.ps1
.EXAMPLE
    .\04_maintenance\01_bigfiles.ps1 -Path C:\Users -Top 30

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\04_maintenance\01_bigfiles.ps1
        .\04_maintenance\01_bigfiles.ps1 -Path "$env:USERPROFILE\Desktop"
        .\04_maintenance\01_bigfiles.ps1 -Path C:\ -Top 30          # весь диск — долго

    Права админа: для C:\ целиком — желательно.
#>
param(
    [string]$Path = "$env:USERPROFILE\Downloads",
    [int]$Top = 15
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'BIG FILES' $Path
Write-Host '  Считаю…' -ForegroundColor DarkGray

# Все файлы; -ErrorAction SilentlyContinue — молча пропускаем папки без доступа
$files = @(Get-ChildItem $Path -Recurse -File -Force -ErrorAction SilentlyContinue)
$total = ($files | Measure-Object Length -Sum).Sum
if (-not $files) { Write-Status INFO 'Папка пуста'; return }

# ── По типам ────────────────────────────────────────────────────────────────
Write-Section 'По типам файлов'
$byExt = $files | Group-Object { if ($_.Extension) { $_.Extension.ToLower() } else { '(без)' } } |
    ForEach-Object { [pscustomobject]@{ Ext = $_.Name; Count = $_.Count; Size = ($_.Group | Measure-Object Length -Sum).Sum } } |
    Sort-Object Size -Descending | Select-Object -First 12
$max = $byExt[0].Size
foreach ($e in $byExt) {
    $bar = '█' * [math]::Max(1, [math]::Round($e.Size / $max * 25))
    Write-Host ('  {0,-8} {1,6} шт. {2,10}  ' -f $e.Ext, $e.Count, (Format-Bytes $e.Size)) -NoNewline
    Write-Host $bar -ForegroundColor Cyan -NoNewline
    Write-Host (' {0:N0}%' -f ($e.Size / $total * 100)) -ForegroundColor DarkGray
}

# ── Самые большие ───────────────────────────────────────────────────────────
Write-Section "Топ-$Top самых больших файлов"
foreach ($f in ($files | Sort-Object Length -Descending | Select-Object -First $Top)) {
    $age = [int]((Get-Date) - $f.LastWriteTime).TotalDays
    $color = if ($f.Length -ge 1GB) { 'Red' } elseif ($f.Length -ge 200MB) { 'Yellow' } else { 'Gray' }
    Write-Host ('  {0,10}  ' -f (Format-Bytes $f.Length)) -ForegroundColor $color -NoNewline
    Write-Host ('{0,5} дн.  ' -f $age) -ForegroundColor DarkGray -NoNewline
    Write-Host $f.FullName.Replace($Path, '…')
}

Write-Host ''
Write-Status INFO ("Всего: {0} в {1:N0} файлах" -f (Format-Bytes $total), $files.Count)
Write-Host '  Старые файлы: .\04_maintenance\04_oldfiles.ps1' -ForegroundColor DarkGray
