<#
.SYNOPSIS
    Увольнение сотрудника в AD за одну команду: бэкап → отключение → смена пароля → снятие групп →
    пометка → перенос в OU «Disabled» + чек-лист того, что делается вручную (Google, Bitwarden, VPN, ноутбук).

.DESCRIPTION
    ⚠ Изменяет AD. Перед каждым шагом спрашивает подтверждение.
    Сначала прогони с -WhatIf — покажет, что будет сделано, ничего не меняя.
    Группы и атрибуты сохраняются в reports\offboarding\<логин>_<дата>.json — по нему можно всё вернуть
    (Restore-Offboarding.ps1).

.EXAMPLE
    .\Invoke-Offboarding.ps1 -Identity ivanov -WhatIf
.EXAMPLE
    .\Invoke-Offboarding.ps1 -Identity ivanov -DisabledOU 'OU=Disabled,DC=ehoss,DC=local' -ResetPassword

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\11_ad\Invoke-Offboarding.ps1 -Identity ivanov -WhatIf          # СНАЧАЛА: только показать
        .\11_ad\Invoke-Offboarding.ps1 -Identity ivanov -ResetPassword   # выполнить (спросит на каждом шаге)

    Права админа: права на изменение пользователей в AD.
    Справка:  Get-Help .\11_ad\Invoke-Offboarding.ps1 -Full
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][string]$Identity,
    [string]$DisabledOU,
    [switch]$ResetPassword,
    [string]$Ticket,
    [string]$Server
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'OFFBOARDING' "Увольнение сотрудника · $Identity$(if ($WhatIfPreference) { ' · РЕЖИМ ПРОВЕРКИ (-WhatIf)' })"

if (-not (Get-Module -ListAvailable ActiveDirectory)) { Write-Status FAIL 'Нет модуля ActiveDirectory (RSAT).'; return }
Import-Module ActiveDirectory
$ad = @{}; if ($Server) { $ad.Server = $Server }
if (-not $DisabledOU) { $DisabledOU = (Get-KitConfig).AD.DisabledOU }

try {
    $u = Get-ADUser @ad -Identity $Identity -Properties * -ErrorAction Stop
} catch { Write-Status FAIL "Пользователь '$Identity' не найден."; return }

# ── Карточка ─────────────────────────────────────────────────────────────────
Write-Section 'Сотрудник'
$card = [ordered]@{
    'Имя'          = $u.Name
    'Логин'        = $u.SamAccountName
    'E-mail'       = $u.EmailAddress
    'Должность'    = $u.Title
    'Отдел'        = $u.Department
    'Руководитель' = $(if ($u.Manager) { (Get-ADUser @ad $u.Manager).Name })
    'Последний вход' = $u.LastLogonDate
    'Включён'      = $u.Enabled
    'OU'           = ($u.DistinguishedName -replace '^CN=[^,]+,', '')
}
foreach ($k in $card.Keys) { Write-Host ('  {0,-15} ' -f $k) -ForegroundColor DarkGray -NoNewline; Write-Host $card[$k] }

$domainUsersSid = "$((Get-ADDomain @ad).DomainSID.Value)-513"
$groups = @($u.MemberOf | ForEach-Object { Get-ADGroup @ad $_ } | Where-Object { $_.SID.Value -ne $domainUsersSid })
Write-Host ('  {0,-15} ' -f 'Группы') -ForegroundColor DarkGray -NoNewline
Write-Host $(if ($groups) { ($groups.Name -join ', ') } else { '—' })

# ── 1. Бэкап ─────────────────────────────────────────────────────────────────
Write-Section 'Шаги'
$backupDir = Get-ReportDir 'offboarding'
$backup = Join-Path $backupDir ("{0}_{1:yyyy-MM-dd_HHmm}.json" -f $u.SamAccountName, (Get-Date))
[pscustomobject]@{
    SamAccountName    = $u.SamAccountName
    DistinguishedName = $u.DistinguishedName
    Groups            = @($groups | ForEach-Object DistinguishedName)
    Description       = $u.Description
    Manager           = $u.Manager
    Enabled           = $u.Enabled
    Date              = Get-Date -Format 's'
    By                = "$env:USERDOMAIN\$env:USERNAME"
    Ticket            = $Ticket
} | ConvertTo-Json | ForEach-Object { [IO.File]::WriteAllText($backup, $_, [Text.Encoding]::UTF8) }   # пишется всегда, даже при -WhatIf
Write-Status OK "Бэкап сохранён: $backup"

$done = @()

# ── 2. Отключить ─────────────────────────────────────────────────────────────
if ($u.Enabled -and $PSCmdlet.ShouldProcess($u.SamAccountName, 'Отключить учётную запись')) {
    Disable-ADAccount @ad -Identity $u
    Write-Status OK 'Учётка отключена'; $done += 'отключена'
} elseif (-not $u.Enabled) { Write-Status INFO 'Уже отключена' }

# ── 3. Сменить пароль на случайный ───────────────────────────────────────────
if ($ResetPassword -and $PSCmdlet.ShouldProcess($u.SamAccountName, 'Сменить пароль на случайный')) {
    $bytes = New-Object byte[] 24
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $pw = ConvertTo-SecureString ([Convert]::ToBase64String($bytes) + 'aA1!') -AsPlainText -Force
    Set-ADAccountPassword @ad -Identity $u -Reset -NewPassword $pw
    Write-Status OK 'Пароль заменён случайным (никому не известен)'; $done += 'пароль сброшен'
}

# ── 4. Снять группы ──────────────────────────────────────────────────────────
foreach ($g in $groups) {
    if ($PSCmdlet.ShouldProcess("$($u.SamAccountName) из $($g.Name)", 'Удалить из группы')) {
        try { Remove-ADGroupMember @ad -Identity $g -Members $u -Confirm:$false -ErrorAction Stop; Write-Status OK "Удалён из группы: $($g.Name)" }
        catch { Write-Status WARN "Не удалось убрать из $($g.Name): $($_.Exception.Message)" }
    }
}
if ($groups) { $done += "снято групп: $($groups.Count)" }

# ── 5. Пометка ───────────────────────────────────────────────────────────────
$note = "Уволен {0:dd.MM.yyyy} · {1}{2}" -f (Get-Date), $env:USERNAME, $(if ($Ticket) { " · $Ticket" })
if ($PSCmdlet.ShouldProcess($u.SamAccountName, "Описание = '$note'")) {
    Set-ADUser @ad -Identity $u -Description $note
    Write-Status OK "Описание: $note"
}

# ── 6. Перенос в OU ──────────────────────────────────────────────────────────
if ($DisabledOU) {
    if ($PSCmdlet.ShouldProcess($u.SamAccountName, "Перенести в $DisabledOU")) {
        try { Move-ADObject @ad -Identity $u.DistinguishedName -TargetPath $DisabledOU -ErrorAction Stop; Write-Status OK "Перенесён в $DisabledOU"; $done += 'перенесён в Disabled' }
        catch { Write-Status WARN "Перенос не удался: $($_.Exception.Message)" }
    }
} else {
    Write-Status SKIP 'OU для отключённых не задан (-DisabledOU или AD.DisabledOU в config.psd1)'
}

# ── 7. Ручной чек-лист ───────────────────────────────────────────────────────
Write-Section 'Сделать вручную'
$todo = @(
    "Google Workspace: Admin Console → $($u.EmailAddress) → передать Drive (в «EHOSS Product»), почта → алиас руководителю, затем Suspend/Delete"
    'Bitwarden: удалить из организации EHOSS, сменить пароли общих учёток, которые он знал'
    'VPN / MikroTik: удалить VPN-пользователя и его сертификат'
    'Ноутбук: забрать, отметить в учёте (08_inventory), сбросить или переустановить'
    'Пропуск, ключи, телефон, SIM'
    'Telegram/рабочие чаты: удалить из групп'
)
foreach ($t in $todo) { Write-Host '  ☐ ' -ForegroundColor Yellow -NoNewline; Write-Host $t }

Write-Host ''
Write-Host ('═' * 64) -ForegroundColor DarkCyan
Write-Host ("  Готово: {0}" -f $(if ($done) { $done -join ' · ' } else { 'ничего не менялось' })) -ForegroundColor Green
Write-Host "  Откат:  .\Restore-Offboarding.ps1 -BackupFile '$backup'" -ForegroundColor DarkGray
Write-Host ('═' * 64) -ForegroundColor DarkCyan
