<#
.SYNOPSIS
    Аудит Windows: показать, что СЕЙЧАС записывается в журнал Security, и (с -Apply) включить
    рекомендованный набор: входы, учётки, группы, запуск процессов с командной строкой,
    логирование PowerShell, большие журналы. Перед изменением делает бэкап.

.DESCRIPTION
    ПОЧЕМУ ЭТО НУЖНО
      По умолчанию Windows пишет в журнал мало: не пишет запуск процессов, текст PowerShell-скриптов,
      работу с флешками, а журнал Security маленький (20 МБ) и перезаписывается за дни.
      В момент инцидента окажется, что данных нет. Аудит включают ЗАРАНЕЕ.

    ЧТО ВКЛЮЧАЕТ -Apply (рекомендации Microsoft / CIS, умеренный объём)
      • Вход/выход, блокировки, особые входы (админы)        → 4624, 4625, 4634, 4672, 4740
      • Проверка учётных данных, Kerberos                     → 4776, 4768, 4771
      • Управление пользователями, группами, компьютерами     → 4720–4767
      • Создание процессов + КОМАНДНАЯ СТРОКА                 → 4688 (видно, что именно запускали)
      • Изменение политик аудита и безопасности               → 4719, 4739
      • Задачи планировщика, съёмные носители                 → 4698, 4663
      • Использование особых привилегий                       → 4673 (неудачи)
      • Script Block Logging PowerShell                       → 4104 (текст всех скриптов)
      • Журнал Security 512 МБ, PowerShell 256 МБ, журнал задач планировщика включён
      Подкатегории указываются по GUID — работает на русской и английской Windows.

    ⚠ В ДОМЕНЕ правильнее включать аудит через GPO (Default Domain Policy / отдельная GPO
      «Advanced Audit Policy Configuration»): иначе GPO может перезаписать локальные настройки.

.PARAMETER Apply
    Применить рекомендованные настройки (без него — только показать).

.PARAMETER Restore
    Вернуть политику аудита из бэкапа (путь к .csv).

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\17_eventlogs\07_Set-AuditPolicy.ps1                    # посмотреть
        .\17_eventlogs\07_Set-AuditPolicy.ps1 -Apply -WhatIf     # что будет изменено
        .\17_eventlogs\07_Set-AuditPolicy.ps1 -Apply             # включить
        .\17_eventlogs\07_Set-AuditPolicy.ps1 -Restore .\reports\audit\auditpol_backup_<дата>.csv

    Права админа: НУЖНЫ.
    Вручную:  auditpol /get /category:*        secpol.msc → Конфигурация расширенной политики аудита
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   «Нет аудита / No Auditing» у входов, учёток и групп — плохо: в инциденте не будет данных.
#   «Успех и сбой / Success and Failure» у этих пунктов — хорошо.
#   Создание процессов (Process Creation) — самое полезное для расследований: видно каждую запущенную программу.
#   Объём: на обычном ПК после -Apply журнал Security растёт на 5–30 МБ/день; 512 МБ хватает на недели.
# ═══════════════════════════════════════════════════════════════════════════════
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [switch]$Apply,
    [string]$Restore
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'AUDIT POLICY' $(if ($Apply) { 'Включение рекомендованного аудита' } elseif ($Restore) { 'Восстановление из бэкапа' } else { 'Текущие настройки' })
Assert-Admin -Require | Out-Null

# GUID подкатегорий → (название по-русски, что включить: S = успех, F = сбой)
$recommended = [ordered]@{
    '{0CCE9215-69AE-11D9-BED3-505054503030}' = @('Вход в систему', 'SF')
    '{0CCE9216-69AE-11D9-BED3-505054503030}' = @('Выход из системы', 'S')
    '{0CCE9217-69AE-11D9-BED3-505054503030}' = @('Блокировка учётных записей', 'SF')
    '{0CCE921B-69AE-11D9-BED3-505054503030}' = @('Специальный вход (админы)', 'S')
    '{0CCE921C-69AE-11D9-BED3-505054503030}' = @('Другие события входа (RDP переподключение)', 'SF')
    '{0CCE923F-69AE-11D9-BED3-505054503030}' = @('Проверка учётных данных (NTLM)', 'SF')
    '{0CCE9242-69AE-11D9-BED3-505054503030}' = @('Служба проверки подлинности Kerberos', 'SF')
    '{0CCE9235-69AE-11D9-BED3-505054503030}' = @('Управление учётными записями пользователей', 'SF')
    '{0CCE9237-69AE-11D9-BED3-505054503030}' = @('Управление группами безопасности', 'SF')
    '{0CCE9236-69AE-11D9-BED3-505054503030}' = @('Управление учётными записями компьютеров', 'SF')
    '{0CCE922B-69AE-11D9-BED3-505054503030}' = @('Создание процессов', 'S')
    '{0CCE922F-69AE-11D9-BED3-505054503030}' = @('Изменение политики аудита', 'SF')
    '{0CCE9230-69AE-11D9-BED3-505054503030}' = @('Изменение политики проверки подлинности', 'S')
    '{0CCE9227-69AE-11D9-BED3-505054503030}' = @('Другие события доступа (задачи планировщика)', 'SF')
    '{0CCE9245-69AE-11D9-BED3-505054503030}' = @('Съёмные носители', 'SF')
    '{0CCE9228-69AE-11D9-BED3-505054503030}' = @('Использование особых привилегий', 'F')
    '{0CCE9211-69AE-11D9-BED3-505054503030}' = @('Расширение системы безопасности (службы)', 'S')
    '{0CCE9210-69AE-11D9-BED3-505054503030}' = @('Изменение состояния безопасности', 'S')
    '{0CCE9212-69AE-11D9-BED3-505054503030}' = @('Целостность системы', 'SF')
}

function Get-AuditState {
    # /r — вывод в CSV. Колонки: Машина, Цель, Подкатегория, GUID, Настройка, …
    $csv = auditpol /get /category:* /r | Where-Object { $_ } | ConvertFrom-Csv
    $map = @{}
    foreach ($row in $csv) {
        $v = @($row.PSObject.Properties.Value)
        if ($v.Count -ge 5) { $map[$v[3].ToUpper()] = @{ Name = $v[2]; Setting = $v[4] } }
    }
    $map
}
function Show-State($state) {
    Write-Section 'Аудит (рекомендованные пункты)'
    foreach ($g in $recommended.Keys) {
        $cur = $state[$g.ToUpper()]
        $setting = if ($cur) { $cur.Setting } else { '?' }
        $off = $setting -match 'No Auditing|Нет аудита|Без аудита|^$'
        $want = switch ($recommended[$g][1]) { 'SF' { 'успех+сбой' } 'S' { 'успех' } 'F' { 'сбой' } }
        Write-Host ('  {0} {1,-48}' -f $(if ($off) { '✖' } else { '✔' }), $recommended[$g][0]) -ForegroundColor $(if ($off) { 'Yellow' } else { 'Green' }) -NoNewline
        Write-Host ('{0,-26}' -f $setting) -ForegroundColor $(if ($off) { 'Yellow' } else { 'Gray' }) -NoNewline
        Write-Host "реком.: $want" -ForegroundColor DarkGray
    }
    Write-Section 'Дополнительно'
    $cmd = (Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\System\Audit' -ErrorAction SilentlyContinue).ProcessCreationIncludeCmdLine_Enabled
    Write-Status $(if ($cmd -eq 1) { 'OK' } else { 'WARN' }) "Командная строка в событиях 4688: $(if ($cmd -eq 1) { 'да' } else { 'нет' })"
    $sbl = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -ErrorAction SilentlyContinue).EnableScriptBlockLogging
    Write-Status $(if ($sbl -eq 1) { 'OK' } else { 'WARN' }) "PowerShell Script Block Logging: $(if ($sbl -eq 1) { 'включён' } else { 'выключен' })"
    foreach ($l in 'Security', 'Microsoft-Windows-PowerShell/Operational', 'Microsoft-Windows-TaskScheduler/Operational') {
        $li = Get-WinEvent -ListLog $l -ErrorAction SilentlyContinue
        if ($li) {
            $ok = $li.IsEnabled -and $li.MaximumSizeInBytes -ge 100MB
            Write-Status $(if ($ok) { 'OK' } else { 'WARN' }) ("Журнал {0}: {1}, макс. {2}, сейчас {3}, записей {4:N0}" -f $l, $(if ($li.IsEnabled) { 'вкл' } else { 'ВЫКЛ' }), (Format-Bytes $li.MaximumSizeInBytes), (Format-Bytes $li.FileSize), $li.RecordCount)
        }
    }
}

# ── Восстановление ──────────────────────────────────────────────────────────
if ($Restore) {
    if ($PSCmdlet.ShouldProcess($Restore, 'Восстановить политику аудита')) {
        auditpol /restore /file:"$Restore" | Out-Null
        Write-Status OK 'Политика аудита восстановлена'
    }
    Show-State (Get-AuditState); return
}

$state = Get-AuditState
Show-State $state
if (-not $Apply) {
    Write-Host "`n  Включить рекомендованное:  .\17_eventlogs\07_Set-AuditPolicy.ps1 -Apply -WhatIf   (потом без -WhatIf)" -ForegroundColor DarkYellow
    return
}

# ── Применение ──────────────────────────────────────────────────────────────
Write-Section 'Применяю'
$backup = Join-Path (Get-ReportDir 'audit') ("auditpol_backup_{0:yyyy-MM-dd_HHmm}.csv" -f (Get-Date))
if ($PSCmdlet.ShouldProcess('Политика аудита', "Бэкап в $backup и включение $($recommended.Count) подкатегорий")) {
    auditpol /backup /file:"$backup" | Out-Null
    Write-Status OK "Бэкап: $backup"

    # Чтобы подкатегории не перекрывались старой «базовой» политикой
    Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name SCENoApplyLegacyAuditPolicy -Value 1 -Type DWord

    foreach ($g in $recommended.Keys) {
        $w = $recommended[$g][1]
        $s = if ($w -match 'S') { 'enable' } else { 'disable' }
        $f = if ($w -match 'F') { 'enable' } else { 'disable' }
        # Не выключаем то, что уже включено сверх рекомендации
        $cur = "$($state[$g.ToUpper()].Setting)"
        if ($s -eq 'disable' -and $cur -match 'Success|Успех') { $s = 'enable' }
        if ($f -eq 'disable' -and $cur -match 'Failure|Сбой|Отказ') { $f = 'enable' }
        auditpol /set /subcategory:"$g" /success:$s /failure:$f | Out-Null
        Write-Status OK $recommended[$g][0]
    }
}
if ($PSCmdlet.ShouldProcess('Реестр', 'Командная строка в 4688 + Script Block Logging')) {
    $p1 = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\System\Audit'
    New-Item $p1 -Force | Out-Null; Set-ItemProperty $p1 -Name ProcessCreationIncludeCmdLine_Enabled -Value 1 -Type DWord
    $p2 = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging'
    New-Item $p2 -Force | Out-Null; Set-ItemProperty $p2 -Name EnableScriptBlockLogging -Value 1 -Type DWord
    Write-Status OK 'Командная строка процессов и Script Block Logging включены'
}
if ($PSCmdlet.ShouldProcess('Журналы', 'Security 512 МБ, PowerShell 256 МБ, включить журнал задач')) {
    wevtutil sl Security /ms:536870912
    wevtutil sl 'Microsoft-Windows-PowerShell/Operational' /ms:268435456
    wevtutil sl 'Microsoft-Windows-TaskScheduler/Operational' /e:true
    Write-Status OK 'Размеры журналов увеличены, журнал задач включён'
}
if (-not $WhatIfPreference) { Show-State (Get-AuditState) }
Write-Host "`n  Откат:  .\17_eventlogs\07_Set-AuditPolicy.ps1 -Restore `"$backup`"" -ForegroundColor DarkYellow
