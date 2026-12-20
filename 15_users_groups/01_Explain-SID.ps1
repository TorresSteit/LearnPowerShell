<#
.SYNOPSIS
    Учебный: что такое SID. Разбирает твой SID по частям и показывает известные SID с их именами
    на ЭТОМ компьютере (на русской Windows имена будут русскими, а SID — те же).

.DESCRIPTION
    ЗАЧЕМ ЭТО ЗНАТЬ
    Windows внутри не работает с именами. Права на папку, членство в группе, владелец файла —
    всё записано через SID. Имя — просто «подпись» для людей.

    КАК УСТРОЕН SID:   S-1-5-21-3623811015-3361044348-30300820-1013
        S            — это SID
        1            — версия формата
        5            — выдан «NT Authority» (самой Windows)
        21           — дальше идёт номер компьютера/домена
        3623…-30300820 — уникальный номер ЭТОГО ПК или ДОМЕНА
        1013         — RID: номер учётки внутри ПК/домена (500 = Administrator, 1000+ = обычные)

    Подробная теория: 15_users_groups\КАК_РАБОТАЕТ_WINDOWS.md (раздел 1).

.PARAMETER Sid
    Перевести конкретный SID в имя (например, «осиротевший» SID из свойств папки).

.PARAMETER Name
    Перевести имя в SID (например, 'EHOSS\ivan' или 'Администраторы').

.EXAMPLE
    .\15_users_groups\01_Explain-SID.ps1
.EXAMPLE
    .\15_users_groups\01_Explain-SID.ps1 -Sid S-1-5-32-555
.EXAMPLE
    .\15_users_groups\01_Explain-SID.ps1 -Name 'Пользователи'

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\15_users_groups\01_Explain-SID.ps1
        .\15_users_groups\01_Explain-SID.ps1 -Sid S-1-5-32-544
        .\15_users_groups\01_Explain-SID.ps1 -Name $env:USERNAME

    Права админа: не нужны.
#>
param(
    [string]$Sid,
    [string]$Name
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

# Перевод SID → имя через .NET. Если учётку удалили — перевод не удастся (это и есть «осиротевший» SID)
function Resolve-Sid([string]$s) {
    try { (New-Object Security.Principal.SecurityIdentifier $s).Translate([Security.Principal.NTAccount]).Value }
    catch { $null }
}

# ── Режим «перевести одно значение» ─────────────────────────────────────────
if ($Sid) {
    Write-Banner 'SID → ИМЯ' $Sid
    $n = Resolve-Sid $Sid
    if ($n) { Write-Status OK "$Sid  =  $n" }
    else { Write-Status WARN "Имя не найдено: учётку удалили или SID из другого домена/ПК («осиротевший»)" }
    return
}
if ($Name) {
    Write-Banner 'ИМЯ → SID' $Name
    try {
        $s = (New-Object Security.Principal.NTAccount $Name).Translate([Security.Principal.SecurityIdentifier]).Value
        Write-Status OK "$Name  =  $s"
    } catch { Write-Status FAIL "Не найдено: $Name" }
    return
}

Write-Banner 'SID' 'Как Windows узнаёт пользователей и группы'

# ── 1. Разбор твоего SID ────────────────────────────────────────────────────
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
$parts = $me.User.Value.Split('-')
Write-Section "Твой SID: $($me.Name)"
Write-Host "  $($me.User.Value)" -ForegroundColor Cyan
Write-Host ''
$explain = @(
    @($parts[0], 'буква S — «это SID»'),
    @($parts[1], 'версия формата (всегда 1)'),
    @($parts[2], 'кто выдал: 5 = NT Authority (Windows)'),
    @($parts[3], '21 = дальше номер компьютера или домена')
)
foreach ($e in $explain) { Write-Host ('    {0,-12} ← {1}' -f $e[0], $e[1]) -ForegroundColor Gray }
if ($parts.Count -ge 8) {
    $domainPart = ($parts[4..($parts.Count - 2)]) -join '-'
    $rid = $parts[-1]
    Write-Host ('    {0,-12} ← уникальный номер ' -f $domainPart) -ForegroundColor Yellow -NoNewline
    $domainSid = ($parts[0..($parts.Count - 2)]) -join '-'
    # Сравниваем с SID этого компьютера: если совпадает — учётка локальная, иначе доменная
    $localAdmin = Get-LocalUser | Where-Object { $_.SID.Value -like '*-500' } | Select-Object -First 1
    $machineSid = if ($localAdmin) { $localAdmin.SID.Value -replace '-500$', '' } else { '' }
    if ($domainSid -eq $machineSid) { Write-Host 'ЭТОГО КОМПЬЮТЕРА → ты ЛОКАЛЬНЫЙ пользователь' -ForegroundColor Yellow }
    else { Write-Host 'ДОМЕНА → ты ДОМЕННЫЙ пользователь' -ForegroundColor Yellow }
    Write-Host ('    {0,-12} ← RID: твой номер. 500 = Administrator, 1000+ = созданные людьми' -f $rid) -ForegroundColor Green
}

# ── 2. Известные SID ────────────────────────────────────────────────────────
Write-Section 'Известные SID (одинаковы на всех ПК мира, имена — на языке этой Windows)'
$known = [ordered]@{
    'S-1-1-0'      = 'Все — абсолютно все'
    'S-1-5-11'     = 'Все, кто вошёл с паролем'
    'S-1-5-18'     = 'SYSTEM — сама Windows, прав больше чем у админа'
    'S-1-5-19'     = 'LOCAL SERVICE — служба с минимумом прав'
    'S-1-5-20'     = 'NETWORK SERVICE — служба, в сети от имени ПК'
    'S-1-5-4'      = 'тот, кто сидит за клавиатурой / в RDP'
    'S-1-5-2'      = 'тот, кто зашёл по сети (на шару)'
    'S-1-3-0'      = 'создатель файла (подставляется автоматически)'
    'S-1-5-32-544' = 'локальные АДМИНИСТРАТОРЫ'
    'S-1-5-32-545' = 'обычные пользователи'
    'S-1-5-32-546' = 'гости'
    'S-1-5-32-551' = 'операторы архива: читают ЛЮБЫЕ файлы'
    'S-1-5-32-555' = 'могут входить по RDP'
    'S-1-5-32-573' = 'могут читать журналы событий'
    'S-1-5-32-580' = 'могут подключаться PowerShell Remoting (WinRM)'
    'S-1-5-113'    = 'любая локальная учётка'
    'S-1-5-114'    = 'локальная учётка, которая админ'
}
foreach ($k in $known.GetEnumerator()) {
    $n = Resolve-Sid $k.Key
    Write-Host ('  {0,-14}' -f $k.Key) -ForegroundColor Cyan -NoNewline
    Write-Host ('{0,-44}' -f $n) -ForegroundColor White -NoNewline
    Write-Host $k.Value -ForegroundColor DarkGray
}

# ── 3. Локальные учётки и их RID ────────────────────────────────────────────
Write-Section 'Локальные учётки этого ПК и их RID'
foreach ($u in (Get-LocalUser | Sort-Object { [int]($_.SID.Value.Split('-')[-1]) })) {
    $rid = $u.SID.Value.Split('-')[-1]
    $what = switch ($rid) { '500' { 'встроенный Администратор' } '501' { 'Гость' } '503' { 'служебная' } '504' { 'служебная (Defender)' } default { 'создана человеком' } }
    Write-Host ('  RID {0,-6} {1,-24} {2}' -f $rid, $u.Name, $what) -ForegroundColor $(if ($u.Enabled) { 'White' } else { 'DarkGray' })
}

# ── 4. Уровень целостности ──────────────────────────────────────────────────
Write-Section 'Уровень целостности этого окна (тоже SID!)'
$il = $me.Groups | Where-Object { $_.Value -like 'S-1-16-*' } | Select-Object -First 1
$ilName = switch ($il.Value) { 'S-1-16-4096' { 'Low — песочница (вкладка браузера)' } 'S-1-16-8192' { 'Medium — обычное окно' } 'S-1-16-12288' { 'High — окно ОТ АДМИНИСТРАТОРА' } 'S-1-16-16384' { 'System' } default { $il.Value } }
Write-Host "  $($il.Value)  →  $ilName" -ForegroundColor Yellow

Write-Host ''
Write-Host '  Перевести любой SID:  .\15_users_groups\01_Explain-SID.ps1 -Sid S-1-5-21-…-1013' -ForegroundColor DarkGray
Write-Host '  Теория:               15_users_groups\КАК_РАБОТАЕТ_WINDOWS.md' -ForegroundColor DarkGray
