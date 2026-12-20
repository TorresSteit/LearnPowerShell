<#
.SYNOPSIS
    Новый сотрудник в Active Directory: создать учётку с правильным логином, временным паролем,
    отделом и руководителем, добавить в группы (или скопировать группы коллеги) + чек-лист.
    Пара к Invoke-Offboarding.ps1.

.DESCRIPTION
    ЧТО ДЕЛАЕТ
      1. Логин строится из имени: Ivan Petrov → ivan.petrov (латиница, без диакритики: Štefan → stefan).
      2. New-ADUser создаёт учётку в нужной OU. AD выдаёт SID: S-1-5-21-<номер ДОМЕНА>-<RID>.
         Пользователь автоматически попадает в «Domain Users» (RID 513).
      3. Временный пароль + «сменить при первом входе».
      4. Группы: перечисленные в -Groups, и/или ВСЕ группы коллеги-«образца» (-CopyFrom) —
         самый удобный способ: «сделай как у Марии из бухгалтерии».
      5. Печатает карточку и чек-лист (Google Workspace, Bitwarden, VPN, ноутбук).

    ПОЧЕМУ ГРУППЫ, А НЕ ПРАВА НАПРЯМУЮ
      Права на папки/шары/принтеры даны группам (правило AGDLP — КАК_РАБОТАЕТ_WINDOWS.md, раздел 6).
      Новому сотруднику ничего не настраиваешь на папках — только кладёшь в нужные группы.

    ⚠ Изменяет AD. Сначала запусти с -WhatIf.

.EXAMPLE
    .\11_ad\Invoke-Onboarding.ps1 -FirstName Ivan -LastName Petrov -Department 'Sklad' -Title 'Skladnik' -CopyFrom maria.novak -WhatIf
.EXAMPLE
    .\11_ad\Invoke-Onboarding.ps1 -FirstName Štefan -LastName Kováč -Groups 'GG_Sklad','VPN-Users' -OU 'OU=Users,OU=EHOSS,DC=ehoss,DC=local'

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\11_ad\Invoke-Onboarding.ps1 -FirstName Ivan -LastName Petrov -CopyFrom maria.novak -WhatIf     # СНАЧАЛА проверить
        .\11_ad\Invoke-Onboarding.ps1 -FirstName Ivan -LastName Petrov -CopyFrom maria.novak             # выполнить

    Права: на создание пользователей в OU (Domain Admins или делегированные права). Нужен RSAT.
    Посмотреть результат:  Get-ADUser ivan.petrov -Properties * | Select-Object Name, SamAccountName, MemberOf, Enabled
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [Parameter(Mandatory)][string]$FirstName,
    [Parameter(Mandatory)][string]$LastName,
    [string]$Department,
    [string]$Title,
    [string]$Manager,              # логин руководителя
    [string[]]$Groups = @(),
    [string]$CopyFrom,             # логин коллеги, чьи группы скопировать
    [string]$OU,                   # куда положить; по умолчанию — туда же, где коллега, или контейнер Users
    [string]$EmailDomain,          # например ehoss.com — для поля E-mail
    [string]$Server
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'ONBOARDING' "Новый сотрудник · $FirstName $LastName$(if ($WhatIfPreference) { ' · РЕЖИМ ПРОВЕРКИ' })"
if (-not (Get-Module -ListAvailable ActiveDirectory)) { Write-Status FAIL 'Нет модуля ActiveDirectory: Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0'; return }
Import-Module ActiveDirectory
$ad = @{}; if ($Server) { $ad.Server = $Server }
$domain = Get-ADDomain @ad

# ── Логин: латиница без диакритики, имя.фамилия ─────────────────────────────
function ConvertTo-Ascii([string]$s) {
    # Normalize(FormD) раскладывает «š» на «s» + «ˇ», потом выбрасываем знаки-надстрочники
    $n = $s.Normalize([Text.NormalizationForm]::FormD)
    -join ($n.ToCharArray() | Where-Object { [Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark' })
}
$base = ((ConvertTo-Ascii $FirstName) + '.' + (ConvertTo-Ascii $LastName)).ToLower() -replace '[^a-z0-9.]', ''
if ($base.Length -gt 20) { $base = $base.Substring(0, 20) }        # sAMAccountName — максимум 20 символов
$sam = $base; $i = 2
while (Get-ADUser @ad -Filter "SamAccountName -eq '$sam'" -ErrorAction SilentlyContinue) { $sam = "$($base.Substring(0, [Math]::Min(18, $base.Length)))$i"; $i++ }
$upn = "$sam@$($domain.DNSRoot)"

# ── Образец ─────────────────────────────────────────────────────────────────
$template = $null
if ($CopyFrom) {
    try { $template = Get-ADUser @ad -Identity $CopyFrom -Properties MemberOf, Department, Manager, Company -ErrorAction Stop }
    catch { Write-Status FAIL "Образец $CopyFrom не найден"; return }
    if (-not $Department) { $Department = $template.Department }
    if (-not $Manager -and $template.Manager) { $Manager = (Get-ADUser @ad $template.Manager).SamAccountName }
    if (-not $OU) { $OU = $template.DistinguishedName -replace '^CN=[^,]+,', '' }
}
if (-not $OU) { $OU = $domain.UsersContainer }

$allGroups = @($Groups)
if ($template) { $allGroups += @($template.MemberOf | ForEach-Object { (Get-ADGroup @ad $_).Name }) }
$allGroups = $allGroups | Where-Object { $_ } | Sort-Object -Unique

# ── Карточка до создания ────────────────────────────────────────────────────
Write-Section 'Будет создано'
$card = [ordered]@{ 'Имя' = "$FirstName $LastName"; 'Логин' = $sam; 'UPN (вход)' = $upn; 'E-mail' = $(if ($EmailDomain) { "$sam@$EmailDomain" } else { '—' })
                    'Отдел' = $Department; 'Должность' = $Title; 'Руководитель' = $Manager; 'OU' = $OU; 'Группы' = $(if ($allGroups) { $allGroups -join ', ' } else { 'только Domain Users' }) }
foreach ($k in $card.Keys) { Write-Host ('  {0,-14} ' -f $k) -ForegroundColor DarkGray -NoNewline; Write-Host $card[$k] }

# ── Создание ────────────────────────────────────────────────────────────────
$rnd = New-Object byte[] 8; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($rnd)
$tempPw = 'Ehoss-' + (($rnd | ForEach-Object { '{0:x2}' -f $_ }) -join '').Substring(0, 8) + '!' + (Get-Random -Minimum 10 -Maximum 99)

if ($PSCmdlet.ShouldProcess($sam, "Создать пользователя AD в $OU")) {
    $p = @{
        Name = "$FirstName $LastName"; GivenName = $FirstName; Surname = $LastName; DisplayName = "$FirstName $LastName"
        SamAccountName = $sam; UserPrincipalName = $upn; Path = $OU
        AccountPassword = (ConvertTo-SecureString $tempPw -AsPlainText -Force)
        Enabled = $true; ChangePasswordAtLogon = $true
        Description = "Создан $(Get-Date -Format dd.MM.yyyy) · $env:USERNAME"
    }
    if ($Department) { $p.Department = $Department }
    if ($Title)      { $p.Title = $Title }
    if ($EmailDomain){ $p.EmailAddress = "$sam@$EmailDomain" }
    if ($Manager)    { $p.Manager = (Get-ADUser @ad $Manager).DistinguishedName }
    New-ADUser @ad @p
    $u = Get-ADUser @ad $sam
    Write-Status OK "Создан: $sam   SID $($u.SID.Value)"

    foreach ($g in $allGroups) {
        try { Add-ADGroupMember @ad -Identity $g -Members $sam -ErrorAction Stop; Write-Status OK "Группа: $g" }
        catch { Write-Status WARN "Группа $g : $($_.Exception.Message)" }
    }

    Write-Host ''
    Write-Host '  ┌──────────────────────────────────────────────────────┐' -ForegroundColor Yellow
    Write-Host ("  │  Логин:   {0,-43}│" -f $upn) -ForegroundColor Yellow
    Write-Host ("  │  Пароль:  {0,-43}│" -f $tempPw) -ForegroundColor Yellow
    Write-Host '  │  Временный. При первом входе Windows попросит сменить│' -ForegroundColor Yellow
    Write-Host '  │  Передай лично или по телефону, НЕ в общий чат.      │' -ForegroundColor Yellow
    Write-Host '  └──────────────────────────────────────────────────────┘' -ForegroundColor Yellow
}

Write-Section 'Сделать вручную'
foreach ($t in @(
    'Google Workspace: создать почту, добавить в группы/общие диски отдела'
    'Bitwarden: пригласить в организацию EHOSS, дать нужные коллекции'
    'VPN / MikroTik: создать пользователя или выдать сертификат'
    'Ноутбук: выдать, ввести в домен, записать в учёт (08_inventory\04_Add-Device.ps1)'
    'Первый вход вместе с сотрудником: смена пароля, проверка почты и шар'
)) { Write-Host '  ☐ ' -ForegroundColor Yellow -NoNewline; Write-Host $t }
