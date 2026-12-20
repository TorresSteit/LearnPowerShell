<#
.SYNOPSIS
    1) Запущено ли окно от администратора. 2) Под какими учётками работают процессы — сводка
    по владельцам и подсветка подозрительного (программа пользователя под SYSTEM, чужие сеансы).

.DESCRIPTION
    Процессы под SYSTEM / LOCAL SERVICE / NETWORK SERVICE — это службы Windows, норма.
    Под твоей учёткой — твои программы. Если видишь процессы ДРУГОГО пользователя —
    кто-то ещё вошёл на этот ПК (RDP или быстрая смена пользователя).

.PARAMETER Detailed
    Показать полный список процессов по каждому владельцу.

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\06_auth\check_elevation.ps1
        .\06_auth\check_elevation.ps1 -Detailed

    Права админа: НУЖНЫ для владельцев процессов (иначе колонка пустая).
    Открыть админское окно из обычного:  Start-Process powershell -Verb RunAs
    Кто сейчас вошёл на ПК:              quser
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАК ПОНЯТЬ РЕЗУЛЬТАТ
#   SYSTEM / LOCAL SERVICE / NETWORK SERVICE / DWM / UMFD — Windows и службы. Это 60–80% процессов — норма.
#   Твоя учётка — твои программы. Норма.
#   ДРУГОЙ пользователь — на ПК есть второй сеанс (RDP или быстрая смена пользователя). Проверь: quser
#   ✖ Под SYSTEM работает программа из C:\Users\... или Temp — так делают вредоносы, чтобы получить максимум прав.
# ═══════════════════════════════════════════════════════════════════════════
param([switch]$Detailed)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'ELEVATION' 'Права окна и владельцы процессов'

# ── 1. Я сейчас запущен от админа? ──────────────────────────────────────────
# Берём «удостоверение» текущего пользователя и проверяем, есть ли в нём роль Администратор
if (Test-IsAdmin) {
    Write-Status OK 'Это окно запущено ОТ АДМИНИСТРАТОРА'
} else {
    Write-Status WARN 'Это окно — обычный пользователь. Владельцев процессов не будет видно.'
    Write-Host '           ➜ Start-Process powershell -Verb RunAs' -ForegroundColor DarkYellow
    return
}

# ── 2. Кто владеет процессами ───────────────────────────────────────────────
$me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$system = '^NT AUTHORITY\\|^NT-AUTORIT|^NT AUTORITY|^Window Manager\\|^Font Driver Host\\'
$procs = Get-Process -IncludeUserName -ErrorAction SilentlyContinue | Where-Object Id -ne 0

Write-Section 'Владельцы процессов'
$byUser = $procs | Group-Object { if ($_.UserName) { $_.UserName } else { '(не определён)' } } | Sort-Object Count -Descending
foreach ($g in $byUser) {
    $kind, $color = if ($g.Name -eq $me) { 'это ты', 'Green' }
                    elseif ($g.Name -match $system) { 'система', 'DarkGray' }
                    elseif ($g.Name -eq '(не определён)') { '', 'DarkGray' }
                    else { 'ДРУГОЙ пользователь', 'Yellow' }
    Write-Host ('  {0,-40} {1,5} проц.  ' -f $g.Name, $g.Count) -ForegroundColor $color -NoNewline
    Write-Host $kind -ForegroundColor $color
    if ($Detailed) {
        $g.Group | Sort-Object ProcessName -Unique | ForEach-Object { Write-Host "        $($_.ProcessName)" -ForegroundColor DarkGray }
    }
}

# ── 3. Подозрительно: программы из папок пользователя, работающие под SYSTEM ─
$odd = @($procs | Where-Object { $_.UserName -match 'SYSTEM|СИСТЕМА' -and $_.Path -match '(?i)\\Users\\|\\Temp\\' })
Write-Host ''
if ($odd) {
    Write-Status WARN 'Под SYSTEM работают программы из папок пользователей:'
    $odd | ForEach-Object { Write-Host "           $($_.ProcessName)  $($_.Path)" -ForegroundColor Yellow }
} else { Write-Status OK 'Под SYSTEM нет программ из пользовательских папок' }

$others = @($byUser | Where-Object { $_.Name -ne $me -and $_.Name -notmatch $system -and $_.Name -ne '(не определён)' })
if ($others) { Write-Status INFO "На ПК есть сеансы других пользователей — проверь: quser" }
