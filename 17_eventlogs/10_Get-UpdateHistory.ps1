<#
.SYNOPSIS
    История Windows Update: что ставилось, когда, успешно или с ошибкой (с кодом и расшифровкой).
    С -CheckPending — что ещё НЕ установлено.

.DESCRIPTION
    ИСТОЧНИК
      COM-объект Microsoft.Update.Session — тот же, что использует «Параметры → Центр обновления».
      Это полнее, чем Get-HotFix (тот видит только часть обновлений и не видит драйверы/Defender).

    РЕЗУЛЬТАТ ОПЕРАЦИИ (ResultCode)
      2 — успешно · 3 — успешно с ошибками · 4 — ошибка · 5 — отменено

.PARAMETER Count
    Сколько последних записей показать (по умолчанию 40).

.PARAMETER CheckPending
    Проверить доступные, но не установленные обновления (обращается к серверу, 1–3 минуты).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\10_Get-UpdateHistory.ps1
        .\17_eventlogs\10_Get-UpdateHistory.ps1 -CheckPending

    Права админа: не нужны для истории.
    Починить Windows Update:  DISM /Online /Cleanup-Image /RestoreHealth   затем   sfc /scannow
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   Накопительное обновление («Cumulative Update for Windows 11…») должно ставиться КАЖДЫЙ МЕСЯЦ (второй вторник).
#   Последнее успешное старше 35 дней — ПК отстаёт по безопасности.
#   Одно и то же обновление падает снова и снова — Windows Update сломан, нужен DISM/sfc или сброс компонентов.
#   ЧАСТЫЕ КОДЫ:
#     0x80070002 / 0x80070003 — не найдены файлы (сброс кэша обновлений помогает)
#     0x800f0922 — не хватает места в разделе System Reserved или проблема с VPN/сетью
#     0x80070070 — мало места на диске
#     0x8024402c / 0x80072efd — нет связи с серверами обновлений (прокси, DNS, брандмауэр)
#     0x800f081f — повреждено хранилище компонентов → DISM /RestoreHealth
#   Определения Defender (KB2267602) ставятся несколько раз в день — это нормально.
# ═══════════════════════════════════════════════════════════════════════════════
param(
    [int]$Count = 40,
    [switch]$CheckPending
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'WINDOWS UPDATE' "История обновлений · $env:COMPUTERNAME"

$known = @{ '0x80070002' = 'файлы не найдены'; '0x80070003' = 'путь не найден'; '0x800F0922' = 'System Reserved/сеть'; '0x80070070' = 'мало места'
            '0x8024402C' = 'нет связи с сервером'; '0x80072EFD' = 'нет связи с сервером'; '0x800F081F' = 'повреждено хранилище компонентов'; '0x80240017' = 'не применимо к этой системе'; '0x8024200D' = 'нужна повторная загрузка' }

$session = New-Object -ComObject Microsoft.Update.Session
$searcher = $session.CreateUpdateSearcher()
$total = $searcher.GetTotalHistoryCount()
$hist = @($searcher.QueryHistory(0, [Math]::Min($Count * 3, $total)) | Where-Object { $_.Title })

# Скрываем шум: определения Defender показываем только последнее
$defShown = $false
$rows = foreach ($h in ($hist | Sort-Object Date -Descending)) {
    if ($h.Title -match 'KB2267602|Security Intelligence|Microsoft Defender Antivirus') { if ($defShown) { continue }; $defShown = $true }
    $h
}
$rows = @($rows | Select-Object -First $Count)

Write-Section "Последние $($rows.Count) записей (всего в истории: $total)"
foreach ($h in $rows) {
    $code = '0x{0:X8}' -f ($h.HResult -band 0xFFFFFFFF)
    $st, $color = switch ($h.ResultCode) { 2 { 'OK', 'Green' } 3 { 'OK*', 'Yellow' } 4 { 'ОШИБКА', 'Red' } 5 { 'отмена', 'DarkGray' } default { '…', 'Gray' } }
    $title = $h.Title; if ($title.Length -gt 95) { $title = $title.Substring(0, 94) + '…' }
    Write-Host ('  {0:dd.MM.yyyy}  ' -f $h.Date.ToLocalTime()) -ForegroundColor DarkGray -NoNewline
    Write-Host ('{0,-7}' -f $st) -ForegroundColor $color -NoNewline
    Write-Host $title -ForegroundColor $(if ($h.ResultCode -eq 4) { 'Red' } else { 'Gray' })
    if ($h.ResultCode -eq 4) { Write-Host "                   код $code $(if ($known[$code]) { "— $($known[$code])" })" -ForegroundColor DarkYellow }
}

# ── Итоги ───────────────────────────────────────────────────────────────────
Write-Host ''
$lastCU = $hist | Where-Object { $_.ResultCode -eq 2 -and $_.Title -match 'Cumulative|Накопительное' } | Sort-Object Date -Descending | Select-Object -First 1
if ($lastCU) {
    $age = [int]((Get-Date) - $lastCU.Date.ToLocalTime()).TotalDays
    Write-Status $(if ($age -gt 60) { 'FAIL' } elseif ($age -gt 35) { 'WARN' } else { 'OK' }) "Последнее накопительное обновление: $age дн. назад ($('{0:dd.MM.yyyy}' -f $lastCU.Date))"
} else { Write-Status WARN 'Накопительных обновлений в истории не найдено' }
$fails = @($hist | Where-Object ResultCode -eq 4)
if ($fails) {
    $rep = $fails | Group-Object Title | Where-Object Count -ge 2
    Write-Status WARN "Ошибок установки: $($fails.Count)$(if ($rep) { " · повторяются: $(@($rep).Count) обновл." })"
}

# ── Ожидающие ───────────────────────────────────────────────────────────────
if ($CheckPending) {
    Write-Section 'Доступно, но не установлено (запрос к серверу…)'
    try {
        $res = $searcher.Search("IsInstalled=0 and IsHidden=0")
        if ($res.Updates.Count -eq 0) { Write-Status OK 'Всё установлено' }
        foreach ($u in $res.Updates) {
            $sev = if ($u.MsrcSeverity) { "[$($u.MsrcSeverity)]" } else { '' }
            Write-Host ('  • {0} {1}' -f $u.Title, $sev) -ForegroundColor $(if ($u.MsrcSeverity -match 'Critical|Important') { 'Yellow' } else { 'Gray' })
        }
    } catch { Write-Status FAIL "Не удалось проверить: $($_.Exception.Message)" }
}
