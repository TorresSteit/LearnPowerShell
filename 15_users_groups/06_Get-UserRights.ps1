<#
.SYNOPSIS
    Кто что может делать с СИСТЕМОЙ: входить локально и по RDP, выключать ПК, делать бэкап любых
    файлов, отлаживать процессы, менять время… С объяснением каждого права и пометкой опасных.

.DESCRIPTION
    ЧЕМ ЭТО ОТЛИЧАЕТСЯ ОТ ПРАВ НА ПАПКИ
      Права NTFS — «что можно с ЭТИМ файлом».
      Права пользователя (User Rights) — «что можно делать с СИСТЕМОЙ вообще».
      Настраиваются: secpol.msc → Локальные политики → Назначение прав пользователя,
      в домене — через GPO (Computer Configuration → Policies → Windows Settings → Security Settings).

    ОПАСНЫЕ ПРАВА (если они есть у кого-то кроме Администраторов — разбираться!)
      SeDebugPrivilege      — читать память любого процесса, включая пароли (LSASS). Mimikatz начинается с этого.
      SeBackupPrivilege     — читать ЛЮБОЙ файл, игнорируя права NTFS (в т.ч. базу SAM с хэшами паролей).
      SeRestorePrivilege    — писать ЛЮБОЙ файл (подменить системный).
      SeTakeOwnershipPrivilege — забрать владение чем угодно.
      SeLoadDriverPrivilege — загрузить драйвер = код в ядре.
      SeImpersonatePrivilege — «стать» другим пользователем; у служб это норма, у людей — нет.

    КАК СКРИПТ ПОЛУЧАЕТ ДАННЫЕ
      secedit /export выгружает локальную политику в текстовый файл (только от админа).
      Там права записаны как SeXxx = *S-1-5-32-544,*S-1-5-32-545 — переводим SID в имена.

.PARAMETER All
    Показать все права, а не только важные.

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\15_users_groups\06_Get-UserRights.ps1
        .\15_users_groups\06_Get-UserRights.ps1 -All

    Права админа: НУЖНЫ (secedit).
    Изменить права: secpol.msc (локально) или GPO в домене. Итог применённых GPO:  gpresult /h "$env:TEMP\gp.html"; start "$env:TEMP\gp.html"
#>
param([switch]$All)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'USER RIGHTS' "Назначение прав пользователя · $env:COMPUTERNAME"
Assert-Admin -Require | Out-Null

# Описание прав: имя → (по-русски, что даёт, опасное?)
$info = [ordered]@{
    SeInteractiveLogonRight           = @('Локальный вход', 'войти за клавиатурой этого ПК', $false)
    SeRemoteInteractiveLogonRight     = @('Вход через RDP', 'подключиться удалённым рабочим столом', $false)
    SeNetworkLogonRight               = @('Доступ из сети', 'открывать шары и ресурсы этого ПК по сети', $false)
    SeDenyInteractiveLogonRight       = @('ЗАПРЕТ локального входа', 'запреты сильнее разрешений', $false)
    SeDenyRemoteInteractiveLogonRight = @('ЗАПРЕТ входа через RDP', '', $false)
    SeDenyNetworkLogonRight           = @('ЗАПРЕТ доступа из сети', '', $false)
    SeBatchLogonRight                 = @('Вход как пакетное задание', 'запуск задач планировщика от этой учётки', $false)
    SeServiceLogonRight               = @('Вход как служба', 'работать службой Windows', $false)
    SeShutdownPrivilege               = @('Выключение ПК', 'выключить/перезагрузить локально', $false)
    SeRemoteShutdownPrivilege         = @('Удалённое выключение', 'выключить этот ПК по сети', $false)
    SeSystemtimePrivilege             = @('Смена системного времени', 'сдвиг > 5 мин ломает вход в домен (Kerberos)', $false)
    SeTimeZonePrivilege               = @('Смена часового пояса', '', $false)
    SeBackupPrivilege                 = @('Архивация файлов', 'ЧИТАТЬ ЛЮБЫЕ ФАЙЛЫ, игнорируя права', $true)
    SeRestorePrivilege                = @('Восстановление файлов', 'ПИСАТЬ ЛЮБЫЕ ФАЙЛЫ, игнорируя права', $true)
    SeDebugPrivilege                  = @('Отладка программ', 'читать память любого процесса, вкл. пароли', $true)
    SeTakeOwnershipPrivilege          = @('Смена владельца', 'забрать владение любым файлом', $true)
    SeLoadDriverPrivilege             = @('Загрузка драйверов', 'код в ядре Windows', $true)
    SeImpersonatePrivilege            = @('Олицетворение', 'действовать от имени другого пользователя', $true)
    SeSecurityPrivilege               = @('Управление аудитом и журналом безопасности', 'можно ОЧИСТИТЬ журнал Security', $true)
    SeAssignPrimaryTokenPrivilege     = @('Замена токена процесса', 'запуск процессов от другой учётки', $true)
    SeCreateTokenPrivilege            = @('Создание токена', 'нарисовать себе любые права. Не должно быть ни у кого', $true)
    SeTcbPrivilege                    = @('Работа как часть ОС', 'максимальное доверие. Только SYSTEM', $true)
    SeManageVolumePrivilege           = @('Обслуживание томов', 'дефрагментация, низкоуровневый доступ к диску', $true)
    SeCreateSymbolicLinkPrivilege     = @('Создание символических ссылок', '', $false)
    SeIncreaseQuotaPrivilege          = @('Квоты памяти процессов', '', $false)
    SeChangeNotifyPrivilege           = @('Обход перекрёстной проверки', 'нормальное право у всех', $false)
    SeUndockPrivilege                 = @('Извлечение из док-станции', '', $false)
    SeMachineAccountPrivilege         = @('Добавление ПК в домен', 'по умолчанию любой пользователь домена до 10 ПК', $false)
}

$cfg = Join-Path $env:TEMP "secpol_$([guid]::NewGuid().ToString('N')).inf"
secedit /export /cfg $cfg /areas USER_RIGHTS /quiet | Out-Null
if (-not (Test-Path $cfg)) { Write-Status FAIL 'secedit не смог выгрузить политику'; return }
$lines = Get-Content $cfg -Encoding Unicode | Where-Object { $_ -match '^Se\w+\s*=' }
Remove-Item $cfg -Force

# SID → имя. В файле SID начинаются со «*», а нераспознанные имена — без звёздочки
function Resolve-Entry([string]$e) {
    $e = $e.Trim()
    if ($e.StartsWith('*')) {
        $s = $e.Substring(1)
        try { return (New-Object Security.Principal.SecurityIdentifier $s).Translate([Security.Principal.NTAccount]).Value } catch { return "$s (удалена?)" }
    }
    return $e
}

$rights = @{}
foreach ($l in $lines) {
    $name, $val = $l -split '\s*=\s*', 2
    $rights[$name.Trim()] = @($val -split ',' | Where-Object { $_ } | ForEach-Object { Resolve-Entry $_ })
}

$adminLike = 'Administrators|Администраторы|SYSTEM|СИСТЕМА|LOCAL SERVICE|NETWORK SERVICE|NT SERVICE|Backup Operators|Операторы архива|IIS|Window Manager|SERVICE$|СЛУЖБА$'
foreach ($key in $info.Keys) {
    $who = $rights[$key]
    if (-not $All -and -not $who -and $key -notlike 'SeDeny*' -and -not $info[$key][2]) { continue }
    $ru, $what, $dangerous = $info[$key]
    $suspicious = $dangerous -and ($who | Where-Object { $_ -notmatch $adminLike })

    Write-Host ''
    $color = if ($suspicious) { 'Red' } elseif ($dangerous) { 'Yellow' } elseif ($key -like 'SeDeny*') { 'Magenta' } else { 'White' }
    Write-Host ('  {0}' -f $ru) -ForegroundColor $color -NoNewline
    Write-Host ("  ($key)") -ForegroundColor DarkGray
    if ($what) { Write-Host "    $what" -ForegroundColor DarkGray }
    if ($who) {
        foreach ($w in $who) {
            $wColor = if ($dangerous -and $w -notmatch $adminLike) { 'Red' } else { 'Gray' }
            Write-Host "      • $w" -ForegroundColor $wColor
        }
    } else { Write-Host '      (никто)' -ForegroundColor DarkGray }
    if ($suspicious) { Write-Host '    ⚠ Опасное право у учётки, которая не админ и не служба — разберись!' -ForegroundColor Red }
}

Write-Host ''
Write-Host '  Жёлтым — опасные права (норма, если только у Администраторов/служб).' -ForegroundColor DarkGray
Write-Host '  Красным — опасное право у обычной учётки. Фиолетовым — запреты.' -ForegroundColor DarkGray
