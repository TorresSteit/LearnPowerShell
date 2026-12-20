<#
.SYNOPSIS
    Какие программы падают и зависают: сгруппировано по программе, с модулем-виновником и кодом ошибки.
    Классика хелпдеска: «у меня Outlook вылетает».

.DESCRIPTION
    СОБЫТИЯ (журнал Application)
      1000 Application Error — программа упала. Поля: имя программы, версия, МОДУЛЬ-виновник, код исключения.
      1002 Application Hang  — программа зависла и была закрыта («Не отвечает» → «Закрыть»).
      1001 Windows Error Reporting — отчёт об ошибке отправлен.

    КАК ЧИТАТЬ «МОДУЛЬ»
      Модуль — DLL, внутри которой произошёл сбой. Он часто важнее самой программы:
        ntdll.dll / KERNELBASE.dll — общий сбой, смотри код ошибки
        чужая DLL (антивирус, плагин, драйвер принтера) — виновата она, а не программа
        mso*.dll / outlook — проблема Office, часто помогает «Восстановить» Office или безопасный режим

.PARAMETER Days
    За сколько дней (по умолчанию 14).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\09_Get-AppCrashes.ps1
        .\17_eventlogs\09_Get-AppCrashes.ps1 -Days 60

    Права админа: не нужны.
    Монитор стабильности (график сбоев):  perfmon /rel
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   1–2 сбоя программы за 2 недели — бывает. 5+ одной программы — разбираться.
#   ЧАСТЫЕ КОДЫ ИСКЛЮЧЕНИЙ:
#     0xc0000005 — нарушение доступа к памяти (баг программы, плагин, иногда неисправная RAM → mdsched)
#     0xc0000409 — переполнение буфера / программа сама аварийно завершилась (часто .NET/драйвер видео)
#     0xe0434352 — необработанная ошибка .NET (подробности — в событиях «.NET Runtime» рядом по времени)
#     0xc000001d — недопустимая инструкция (несовместимость CPU)
#     0x80000003 — точка останова (сборка программы с отладкой / сбой Chrome-подобных приложений)
#   Падают РАЗНЫЕ программы с 0xc0000005 — подозревай память (mdsched) или драйвер.
# ═══════════════════════════════════════════════════════════════════════════════
param([int]$Days = 14)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'APP CRASHES' "Сбои и зависания программ · $Days дн."

$ev = @(Get-WinEventSafe -Filter @{ LogName = 'Application'; Id = 1000, 1002; StartTime = (Get-Date).AddDays(-$Days) })
if (-not $ev) { Write-Status OK "За $Days дн. программы не падали"; return }

# У классических событий поля без имён — берём по номеру (Properties[N])
$rows = foreach ($e in $ev) {
    $p = $e.Properties
    if ($e.Id -eq 1000) {
        [pscustomobject]@{ Time = $e.TimeCreated; Kind = 'СБОЙ'; App = $p[0].Value; Version = $p[1].Value; Module = $p[3].Value; Code = "$($p[6].Value)" }
    } else {
        [pscustomobject]@{ Time = $e.TimeCreated; Kind = 'ЗАВИС'; App = $p[0].Value; Version = $p[1].Value; Module = ''; Code = '' }
    }
}

foreach ($g in ($rows | Group-Object App | Sort-Object Count -Descending)) {
    $crash = @($g.Group | Where-Object Kind -eq 'СБОЙ').Count
    $hang = @($g.Group | Where-Object Kind -eq 'ЗАВИС').Count
    $last = ($g.Group | Sort-Object Time -Descending | Select-Object -First 1)
    $color = if ($g.Count -ge 5) { 'Red' } elseif ($g.Count -ge 2) { 'Yellow' } else { 'Gray' }
    Write-Host ''
    Write-Host ('  {0,-34}' -f $g.Name) -ForegroundColor $color -NoNewline
    Write-Host ('сбоев {0,3} · зависаний {1,3} · последний {2:dd.MM HH:mm} · версия {3}' -f $crash, $hang, $last.Time, $last.Version) -ForegroundColor DarkGray
    $g.Group | Where-Object Module | Group-Object Module, Code | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object {
        $m, $c = $_.Name -split ', '
        $hint = switch -Regex ($c) {
            'c0000005' { 'ошибка доступа к памяти' } 'c0000409' { 'аварийное завершение/переполнение' }
            'e0434352' { 'ошибка .NET' } '80000003' { 'точка останова' } default { '' }
        }
        Write-Host ("      модуль {0,-28} код {1,-12} ×{2}  {3}" -f $m, $c, $_.Count, $hint) -ForegroundColor Gray
    }
}
Write-Host ''
Write-Status INFO ("Всего событий: {0} · программ: {1}" -f $rows.Count, @($rows | Select-Object -ExpandProperty App -Unique).Count)
$mem = @($rows | Where-Object Code -match 'c0000005' | Select-Object -ExpandProperty App -Unique)
if ($mem.Count -ge 3) { Write-Status WARN "0xc0000005 у $($mem.Count) разных программ — проверь память: mdsched (перезагрузит ПК для теста)" }
