<#
.SYNOPSIS
    Топ процессов по памяти: с суммой по программе (все вкладки Chrome вместе), полосками и общим итогом.

.DESCRIPTION
    Пример конвейера: получить → сгруппировать → посчитать → отсортировать → взять первые N.
    Пригодится, когда пользователь жалуется «компьютер тормозит».
    Внизу видно, сколько всего RAM в ПК и сколько занято — на 8 ГБ это обычно и есть ответ.

.PARAMETER Top
    Сколько программ показать (по умолчанию 10).

.EXAMPLE
    .\01_pipeline\02_top_memory.ps1 -Top 15

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\01_pipeline\02_top_memory.ps1
        .\01_pipeline\02_top_memory.ps1 -Top 20

    Права админа: не нужны.
    Закрыть программу:  Stop-Process -Name chrome     (осторожно — без сохранения!)
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# СКОЛЬКО ОПЕРАТИВКИ — НОРМА (Windows 10/11)
#   Сама Windows без программ        2–3 ГБ
#   Браузер: 1 вкладка                 100–300 МБ; 20 вкладок Chrome — 2–4 ГБ (это нормально)
#   Teams / Zoom во время звонка       500 МБ – 1,5 ГБ
#   Outlook / Excel с большим файлом   300 МБ – 1 ГБ
#   Антивирус (MsMpEng)                100–300 МБ (во время сканирования — больше)
#
# ОБЩАЯ ЗАГРУЗКА ПАМЯТИ
#   до 70%   — всё хорошо
#   70–85%   — нормально под нагрузкой
#   85–95%   — ПК начинает тормозить: Windows скидывает память на диск (файл подкачки)
#   95%+     — сильные тормоза. Решение: закрыть лишнее или добавить RAM
#
# СКОЛЬКО RAM НУЖНО ПК
#   8 ГБ   — минимум: браузер + Office, но с Teams/Zoom уже тесно
#   16 ГБ  — норма для офиса в 2026
#   32 ГБ  — разработчик, виртуалки, тяжёлый Excel/CAD
#
# КОГДА ПРОЦЕСС ПОДОЗРИТЕЛЕН
#   • Незнакомое имя, похожее на системное: svch0st, scvhost, lsass без пути в System32
#   • Процесс держит 1+ ГБ и растёт без остановки (утечка памяти или майнер)
#   • Высокая загрузка CPU, когда за ПК никто не работает (майнер)
#   → проверь путь и подпись: .\03_security\01_processes.ps1
# ═══════════════════════════════════════════════════════════════════════════
param([int]$Top = 10)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'TOP MEMORY' "Кто съедает оперативную память · топ $Top"

$os = Get-CimInstance Win32_OperatingSystem
$total = [double]$os.TotalVisibleMemorySize * 1KB           # WMI отдаёт килобайты → переводим в байты
$used  = $total - [double]$os.FreePhysicalMemory * 1KB

# Group-Object Name — все процессы chrome.exe попадут в одну группу
$apps = Get-Process |
    Group-Object Name |
    ForEach-Object {
        [pscustomobject]@{
            Name  = $_.Name
            Count = $_.Count                                              # сколько процессов у программы
            RAM   = ($_.Group | Measure-Object WorkingSet64 -Sum).Sum     # сумма памяти всех процессов
            CPU   = [math]::Round(($_.Group | Measure-Object CPU -Sum).Sum, 0)   # сек. процессорного времени
        }
    } |
    Sort-Object RAM -Descending |
    Select-Object -First $Top

$max = ($apps | Measure-Object RAM -Maximum).Maximum
Write-Host ''
Write-Host ('  {0,-26}{1,10}  {2,-20} {3,6} {4,8}' -f 'Программа', 'Память', '', 'Проц.', 'CPU, с') -ForegroundColor DarkGray
foreach ($a in $apps) {
    $bar = '█' * [math]::Max(1, [math]::Round($a.RAM / $max * 20))          # полоска пропорционально максимуму
    $pctOfTotal = $a.RAM / $total * 100
    $color = if ($pctOfTotal -ge 15) { 'Red' } elseif ($pctOfTotal -ge 5) { 'Yellow' } else { 'Green' }
    Write-Host ('  {0,-26}' -f $a.Name) -NoNewline
    Write-Host ('{0,10}  ' -f (Format-Bytes $a.RAM)) -ForegroundColor White -NoNewline
    Write-Host ('{0,-20}' -f $bar) -ForegroundColor $color -NoNewline
    Write-Host (' {0,6} {1,8}' -f $a.Count, $a.CPU) -ForegroundColor DarkGray
}

$pct = [math]::Round($used / $total * 100)
Write-Host ''
$st = if ($pct -ge 90) { 'FAIL' } elseif ($pct -ge 75) { 'WARN' } else { 'OK' }
Write-Status $st ("Занято {0} из {1} ({2}%)" -f (Format-Bytes $used), (Format-Bytes $total), $pct)
if ($total -le 8.5GB -and $pct -ge 75) {
    Write-Host '           ➜ 8 ГБ мало для браузера + Office + Teams/Zoom. Решение — 16 ГБ.' -ForegroundColor DarkYellow
}
