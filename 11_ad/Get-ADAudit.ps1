<#
.SYNOPSIS
    Аудит Active Directory: мёртвые учётки, вечные пароли, старые ПК, привилегированные группы,
    устаревшие ОС, опасные флаги (без пароля, AS-REP, Kerberoast), политика паролей, krbtgt.

.DESCRIPTION
    Только чтение. Достаточно обычной доменной учётки (читать AD могут все пользователи домена).
    Нужен модуль ActiveDirectory (RSAT). Установка на Windows 10/11 (от админа):
        Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0

.EXAMPLE
    .\Get-ADAudit.ps1 -Open
.EXAMPLE
    .\Get-ADAudit.ps1 -InactiveDays 60 -Server dc01.ehoss.local

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\11_ad\Get-ADAudit.ps1 -Open
        .\11_ad\Get-ADAudit.ps1 -InactiveDays 60 -Open

    Права админа: не нужны (достаточно доменной учётки + RSAT).
    Справка:  Get-Help .\11_ad\Get-ADAudit.ps1 -Full
#>
[CmdletBinding()]
param(
    [int]$InactiveDays = 90,
    [int]$PasswordMaxAgeDays = 365,
    [string]$Server,
    [switch]$Open,
    [switch]$NoReport,
    [switch]$PassThru
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'ACTIVE DIRECTORY AUDIT' "Неактивность > $InactiveDays дн. · пароль старше $PasswordMaxAgeDays дн."

if (-not (Get-Module -ListAvailable ActiveDirectory)) {
    Write-Status FAIL 'Нет модуля ActiveDirectory (RSAT).'
    Write-Host '  Установка (от админа):' -ForegroundColor DarkGray
    Write-Host '  Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0' -ForegroundColor Yellow
    return
}
Import-Module ActiveDirectory -ErrorAction Stop

$ad = @{}
if ($Server) { $ad.Server = $Server }

try { $domain = Get-ADDomain @ad -ErrorAction Stop }
catch { Write-Status FAIL "Не удалось подключиться к домену: $($_.Exception.Message)"; return }

$dn = $domain.DNSRoot
$results = New-Object System.Collections.Generic.List[object]
$details = New-Object System.Collections.Generic.List[object]   # полный список найденных объектов → отдельный CSV
$cutoff = (Get-Date).AddDays(-$InactiveDays)

function Add-Finding {
    param($Category, $Check, $Status, $Objects, $Fix = '', [string]$OkText = 'нет', [string]$NameProp = 'SamAccountName')
    $list = @($Objects | Where-Object { $_ })
    if ($list.Count) {
        $names = ($list | Select-Object -First 15 | ForEach-Object { $_.$NameProp }) -join ', '
        if ($list.Count -gt 15) { $names += " … (+$($list.Count - 15))" }
        $results.Add((New-CheckResult -Computer $dn -Category $Category -Check $Check -Status $Status -Value "$($list.Count) шт." -Details $names -Fix $Fix))
        foreach ($o in $list) {
            $details.Add([pscustomobject]@{
                Check = $Check; Name = $o.$NameProp; DisplayName = $o.Name; Enabled = $o.Enabled
                LastLogon = $o.LastLogonDate; PasswordLastSet = $o.PasswordLastSet; OS = $o.OperatingSystem; DN = $o.DistinguishedName
            })
        }
    } else {
        $results.Add((New-CheckResult -Computer $dn -Category $Category -Check $Check -Status OK -Value $OkText))
    }
}

Write-Status INFO "Домен: $dn  ·  PDC: $($domain.PDCEmulator)  ·  уровень: $($domain.DomainMode)"
Write-Host '  Собираю данные…' -ForegroundColor DarkGray

$userProps = 'LastLogonDate', 'PasswordLastSet', 'PasswordNeverExpires', 'PasswordNotRequired', 'DoesNotRequirePreAuth',
             'ServicePrincipalName', 'MemberOf', 'whenCreated', 'Enabled', 'LockedOut', 'adminCount'
$users = @(Get-ADUser @ad -Filter * -Properties $userProps)
$computers = @(Get-ADComputer @ad -Filter * -Properties LastLogonDate, OperatingSystem, OperatingSystemVersion, Enabled, whenCreated)
$enabledUsers = @($users | Where-Object Enabled)

# ── Обзор ────────────────────────────────────────────────────────────────────
$results.Add((New-CheckResult -Computer $dn -Category 'Обзор' -Check 'Пользователи' -Status INFO -Value "$($users.Count) (включено $($enabledUsers.Count))"))
$results.Add((New-CheckResult -Computer $dn -Category 'Обзор' -Check 'Компьютеры' -Status INFO -Value "$($computers.Count)"))
$dcs = @(Get-ADDomainController @ad -Filter *)
$results.Add((New-CheckResult -Computer $dn -Category 'Обзор' -Check 'Контроллеры домена' -Status INFO -Value "$($dcs.Count)" -Details (($dcs | ForEach-Object { "$($_.HostName) [$($_.OperatingSystem)]" }) -join '; ')))
if ($dcs.Count -eq 1) {
    $results.Add((New-CheckResult -Computer $dn -Category 'Обзор' -Check 'Отказоустойчивость DC' -Status WARN -Value 'один DC' -Details 'Упадёт DC — не будет входа, DNS, GPO' -Fix 'Поднять второй контроллер домена'))
}

# ── Пользователи ─────────────────────────────────────────────────────────────
$inactive = $enabledUsers | Where-Object {
    ($_.LastLogonDate -and $_.LastLogonDate -lt $cutoff) -or (-not $_.LastLogonDate -and $_.whenCreated -lt $cutoff)
}
Add-Finding 'Пользователи' "Включены, но не входили $InactiveDays+ дн." WARN $inactive 'Уволенные? → 11_ad\Invoke-Offboarding.ps1'

Add-Finding 'Пользователи' 'Пароль никогда не истекает' WARN ($enabledUsers | Where-Object PasswordNeverExpires) `
    'Set-ADUser <имя> -PasswordNeverExpires $false (кроме сервисных учёток с длинным паролем)'
Add-Finding 'Пользователи' "Пароль не менялся $PasswordMaxAgeDays+ дн." WARN `
    ($enabledUsers | Where-Object { $_.PasswordLastSet -and $_.PasswordLastSet -lt (Get-Date).AddDays(-$PasswordMaxAgeDays) }) `
    'Set-ADUser <имя> -ChangePasswordAtLogon $true'
Add-Finding 'Пользователи' 'Заблокированы сейчас' INFO ($enabledUsers | Where-Object LockedOut) `
    'Кто блокирует: 11_ad\Get-LockoutSource.ps1'
Add-Finding 'Пользователи' 'Отключены, но остались в группах' WARN ($users | Where-Object { -not $_.Enabled -and $_.MemberOf.Count -gt 0 }) `
    'Убрать из групп (Invoke-Offboarding.ps1 делает это сам)'

# ── Опасные настройки ────────────────────────────────────────────────────────
Add-Finding 'Опасные флаги' 'Пароль не обязателен (PASSWD_NOTREQD)' FAIL ($enabledUsers | Where-Object PasswordNotRequired) `
    'Set-ADUser <имя> -PasswordNotRequired $false'
Add-Finding 'Опасные флаги' 'Без Kerberos pre-auth (AS-REP roasting)' FAIL ($enabledUsers | Where-Object DoesNotRequirePreAuth) `
    'Set-ADAccountControl <имя> -DoesNotRequirePreAuth $false'
Add-Finding 'Опасные флаги' 'Пользователи с SPN (Kerberoasting)' WARN ($enabledUsers | Where-Object { $_.ServicePrincipalName.Count -gt 0 -and $_.SamAccountName -ne 'krbtgt' }) `
    'Пароль 25+ символов или заменить на gMSA'

$krbtgt = $users | Where-Object SamAccountName -eq 'krbtgt'
if ($krbtgt -and $krbtgt.PasswordLastSet) {
    $age = [int]((Get-Date) - $krbtgt.PasswordLastSet).TotalDays
    $st = if ($age -gt 365) { 'WARN' } else { 'OK' }
    $results.Add((New-CheckResult -Computer $dn -Category 'Опасные флаги' -Check 'Пароль krbtgt' -Status $st -Value "$age дн." `
        -Details 'Старый пароль krbtgt продлевает жизнь «золотым билетам»' -Fix 'Сменить дважды с интервалом (скрипт New-KrbtgtKeys от Microsoft)'))
}

# ── Политика паролей ─────────────────────────────────────────────────────────
$pol = Get-ADDefaultDomainPasswordPolicy @ad
$st = if ($pol.MinPasswordLength -lt 8) { 'FAIL' } elseif ($pol.MinPasswordLength -lt 12) { 'WARN' } else { 'OK' }
$results.Add((New-CheckResult -Computer $dn -Category 'Политика паролей' -Check 'Минимальная длина' -Status $st -Value "$($pol.MinPasswordLength)" -Fix 'Рекомендуется 12+ (GPO Default Domain Policy)'))
$st = if ($pol.LockoutThreshold -eq 0) { 'WARN' } else { 'OK' }
$results.Add((New-CheckResult -Computer $dn -Category 'Политика паролей' -Check 'Блокировка после N ошибок' -Status $st `
    -Value $(if ($pol.LockoutThreshold) { "$($pol.LockoutThreshold) попыток / $($pol.LockoutDuration)" } else { 'выключена' }) -Fix 'Обычно 5–10 попыток на 15 мин'))
$st = if ($pol.ComplexityEnabled) { 'OK' } else { 'WARN' }
$results.Add((New-CheckResult -Computer $dn -Category 'Политика паролей' -Check 'Сложность пароля' -Status $st -Value $(if ($pol.ComplexityEnabled) { 'включена' } else { 'выключена' })))

# ── Привилегированные группы (по SID — работает и в русской AD) ──────────────
$sid = $domain.DomainSID.Value
$priv = [ordered]@{
    'Domain Admins'     = "$sid-512"
    'Enterprise Admins' = "$sid-519"
    'Schema Admins'     = "$sid-518"
    'Administrators'    = 'S-1-5-32-544'
    'Account Operators' = 'S-1-5-32-548'
    'Backup Operators'  = 'S-1-5-32-551'
}
foreach ($g in $priv.GetEnumerator()) {
    try {
        $grp = Get-ADGroup @ad -Identity $g.Value -ErrorAction Stop
        $members = @(Get-ADGroupMember @ad -Identity $grp -Recursive -ErrorAction Stop | Where-Object objectClass -eq 'user')
        $st = if ($g.Key -eq 'Schema Admins' -and $members.Count) { 'WARN' }
              elseif ($g.Key -in 'Account Operators', 'Backup Operators' -and $members.Count) { 'WARN' }
              elseif ($g.Key -eq 'Domain Admins' -and $members.Count -gt 3) { 'WARN' }
              else { 'INFO' }
        $results.Add((New-CheckResult -Computer $dn -Category 'Привилегированные группы' -Check $grp.Name -Status $st -Value "$($members.Count) чел." `
            -Details (($members | ForEach-Object SamAccountName) -join ', ') -Fix 'Держать минимум людей; для админства — отдельная учётка adm-<имя>'))
    } catch { }
}

# ── Компьютеры ───────────────────────────────────────────────────────────────
$stalePc = $computers | Where-Object { $_.Enabled -and (($_.LastLogonDate -and $_.LastLogonDate -lt $cutoff) -or (-not $_.LastLogonDate -and $_.whenCreated -lt $cutoff)) }
Add-Finding 'Компьютеры' "Не выходили в домен $InactiveDays+ дн." WARN $stalePc 'Сверить с учётом ПК (08_inventory); списанные — Disable-ADComputer' -NameProp 'Name'

$oldOs = $computers | Where-Object { $_.Enabled -and $_.OperatingSystem -match 'Windows (XP|Vista|7|8)|Server 200[0-8]|Server 2012|Windows 10' }
Add-Finding 'Компьютеры' 'ОС без поддержки (Win 7/8/10, Server ≤2012)' WARN $oldOs 'Windows 10 без поддержки с 14.10.2025 — обновить до Windows 11 или купить ESU' -NameProp 'Name'

$osStats = ($computers | Where-Object Enabled | Group-Object OperatingSystem | Sort-Object Count -Descending |
    ForEach-Object { "$(if ($_.Name) { $_.Name } else { '(пусто)' }): $($_.Count)" }) -join '; '
$results.Add((New-CheckResult -Computer $dn -Category 'Компьютеры' -Check 'Распределение ОС' -Status INFO -Value '' -Details $osStats))

# ── Вывод ────────────────────────────────────────────────────────────────────
$results | Write-CheckResult
Write-CheckSummary $results
if (-not $NoReport) {
    $html = Export-CheckReport -Results $results -Name 'ad' -Title "Аудит Active Directory · $dn" -Subtitle 'EHOSS · AD Audit' -Open:$Open
    $detCsv = $html -replace '\.html$', '_objects.csv'
    $details | Export-Csv $detCsv -NoTypeInformation -Encoding UTF8 -Delimiter ';'
    Write-Host '  Объекты: ' -ForegroundColor DarkGray -NoNewline; Write-Host $detCsv -ForegroundColor DarkCyan
}
if ($PassThru) { $results }
