<#
.SYNOPSIS
    Учебный стенд: безопасно потренироваться с пользователями, группами и правами.
    Создаёт тестового пользователя, две группы и папку C:\LabShare, раздаёт права по правилам,
    объясняет каждый шаг и показывает результат. Потом всё убирается одной командой -Cleanup.

.DESCRIPTION
    ЧТО СОЗДАЁТСЯ (всё с префиксом lab, чтобы не перепутать с настоящим)
      Пользователь  lab.user          — обычный, НЕ админ, временный пароль
      Группа        Lab-Readers       — будет только ЧИТАТЬ папку
      Группа        Lab-Editors       — будет ИЗМЕНЯТЬ папку
      Папка         C:\LabShare       — с подпапками Public и Secret и тестовыми файлами

    СЦЕНАРИЙ (так раздают права в настоящей компании)
      1. Создаём группы по ролям.
      2. Даём права ГРУППАМ на папку (не людям!).
      3. lab.user кладём в Lab-Readers → он может только читать.
      4. На подпапке Secret отключаем наследование и оставляем доступ только Lab-Editors и админам.
      5. Переводим lab.user в Lab-Editors → теперь может изменять (после повторного входа!).
      6. Смотрим итоговые права — как Windows их видит.

    КАК ПРОВЕРИТЬ ВЖИВУЮ
      Выйди из системы и войди как lab.user (пароль покажет скрипт) — или открой от его имени
      PowerShell:  runas /user:lab.user powershell   — и попробуй создать файл в C:\LabShare.

.PARAMETER Cleanup
    Удалить всё, что создал стенд.

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\15_users_groups\07_Lab-Practice.ps1               # построить стенд
        runas /user:lab.user powershell                     # проверить от имени тестового пользователя
        .\15_users_groups\07_Lab-Practice.ps1 -Cleanup      # убрать всё

    Права админа: НУЖНЫ.
    ⚠ Запускай на СВОЁМ ноутбуке/виртуалке, а не на рабочих ПК сотрудников и не на сервере.
#>
[CmdletBinding()]
param([switch]$Cleanup)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Assert-Admin -Require | Out-Null

$user = 'lab.user'; $gRead = 'Lab-Readers'; $gEdit = 'Lab-Editors'; $root = 'C:\LabShare'

function Step($n, $title, $why) {
    Write-Host ''
    Write-Host " ШАГ $n " -BackgroundColor DarkCyan -ForegroundColor White -NoNewline
    Write-Host " $title" -ForegroundColor White
    if ($why) { Write-Host "        $why" -ForegroundColor DarkGray }
}
function Pause-Lab { Write-Host ''; Read-Host '  Enter — следующий шаг' | Out-Null }

# ── Очистка ─────────────────────────────────────────────────────────────────
if ($Cleanup) {
    Write-Banner 'LAB CLEANUP' 'Удаляю учебный стенд'
    if (Get-LocalUser $user -ErrorAction SilentlyContinue) { Remove-LocalUser $user; Write-Status OK "Пользователь $user удалён" }
    foreach ($g in $gRead, $gEdit) { if (Get-LocalGroup $g -ErrorAction SilentlyContinue) { Remove-LocalGroup $g; Write-Status OK "Группа $g удалена" } }
    if (Test-Path $root) { Remove-Item $root -Recurse -Force; Write-Status OK "Папка $root удалена" }
    $prof = Get-CimInstance Win32_UserProfile | Where-Object { $_.LocalPath -like "*\$user" }
    if ($prof) { $prof | Remove-CimInstance; Write-Status OK "Профиль C:\Users\$user удалён" }
    Write-Status INFO 'Готово. Стенд можно построить заново в любой момент.'
    return
}

Write-Banner 'LAB: USERS · GROUPS · PERMISSIONS' 'Учебный стенд — всё можно удалить командой -Cleanup'
if (Get-LocalUser $user -ErrorAction SilentlyContinue) { Write-Status WARN 'Стенд уже есть. Сначала: .\15_users_groups\07_Lab-Practice.ps1 -Cleanup'; return }

# ── 1. Пользователь ─────────────────────────────────────────────────────────
Step 1 "Создаём пользователя $user" 'Новая запись в базе SAM. Windows выдаёт ему SID с RID 1000+.'
$rnd = New-Object byte[] 6; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($rnd)
$pwPlain = 'Lab-' + (($rnd | ForEach-Object { '{0:x2}' -f $_ }) -join '') + '!1'
$u = New-LocalUser -Name $user -Password (ConvertTo-SecureString $pwPlain -AsPlainText -Force) -FullName 'Учебный пользователь' -Description 'LearnPowerShell lab'
Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $user
Write-Status OK "Создан. SID: $($u.SID.Value)"
Write-Status OK 'Добавлен в «Пользователи» (S-1-5-32-545) — иначе не сможет войти'
Write-Host "        Пароль для проверки: $pwPlain" -ForegroundColor Yellow
Pause-Lab

# ── 2. Группы ───────────────────────────────────────────────────────────────
Step 2 'Создаём группы по ролям' 'Права будем давать ГРУППАМ. Людей потом только переставляем между группами.'
New-LocalGroup -Name $gRead -Description 'Lab: только чтение C:\LabShare' | Out-Null
New-LocalGroup -Name $gEdit -Description 'Lab: изменение C:\LabShare' | Out-Null
Write-Status OK "$gRead — будет читать"
Write-Status OK "$gEdit — будет изменять"
Pause-Lab

# ── 3. Папка и права ────────────────────────────────────────────────────────
Step 3 "Создаём $root и раздаём права" 'Отключаем наследование от C:\ (там «Пользователи» могут создавать файлы) и задаём свои права с нуля.'
New-Item "$root\Public", "$root\Secret" -ItemType Directory -Force | Out-Null
'Это общий документ' | Out-File "$root\Public\readme.txt" -Encoding utf8
'Секретные данные'  | Out-File "$root\Secret\salary.txt" -Encoding utf8

$acl = (Get-Item $root).GetAccessControl('Access')
$acl.SetAccessRuleProtection($true, $false)         # true = выключить наследование, false = НЕ копировать старые права
$sidAdmins = New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'
$sidSystem = New-Object Security.Principal.SecurityIdentifier 'S-1-5-18'
foreach ($r in @(
    @($sidAdmins, 'FullControl'),                   # админам и системе — всегда полный доступ, иначе сам себя заблокируешь
    @($sidSystem, 'FullControl'),
    @($gRead, 'ReadAndExecute'),
    @($gEdit, 'Modify')
)) {
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($r[0], $r[1], 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
}
Set-Acl $root $acl
Write-Status OK 'Наследование от C:\ выключено'
Write-Status OK 'Администраторы, SYSTEM → Полный доступ'
Write-Status OK "$gRead → Чтение и выполнение"
Write-Status OK "$gEdit → Изменение"
Write-Host '        Так выглядит в icacls:' -ForegroundColor DarkGray
icacls $root | Select-Object -SkipLast 2 | ForEach-Object { Write-Host "          $_" -ForegroundColor Gray }
Pause-Lab

# ── 4. Secret: только редакторы ─────────────────────────────────────────────
Step 4 "Закрываем $root\Secret от читателей" 'Отключаем наследование и копируем права, затем убираем Lab-Readers. Без Deny — просто нет записи = нет доступа.'
$acl = (Get-Item "$root\Secret").GetAccessControl('Access')
$acl.SetAccessRuleProtection($true, $true)          # выключить наследование, но СКОПИРОВАТЬ текущие права как явные
Set-Acl "$root\Secret" $acl
$acl = (Get-Item "$root\Secret").GetAccessControl('Access')
$readSid = (New-Object Security.Principal.NTAccount $gRead).Translate([Security.Principal.SecurityIdentifier])
$acl.PurgeAccessRules($readSid)
Set-Acl "$root\Secret" $acl
Write-Status OK "$gRead убраны с папки Secret"
Pause-Lab

# ── 5. Пользователь в группе ────────────────────────────────────────────────
Step 5 "Кладём $user в $gRead" 'Теперь он может читать Public, но не видит Secret и ничего не может изменить.'
Add-LocalGroupMember -Group $gRead -Member $user
Write-Status OK "$user ∈ $gRead"
Write-Host '        Проверь:  runas /user:lab.user powershell' -ForegroundColor Yellow
Write-Host "                  Get-Content $root\Public\readme.txt        # получится" -ForegroundColor Gray
Write-Host "                  Get-Content $root\Secret\salary.txt        # Отказано в доступе" -ForegroundColor Gray
Write-Host "                  'x' > $root\Public\new.txt                 # Отказано в доступе" -ForegroundColor Gray
Pause-Lab

# ── 6. Повышаем до редактора ────────────────────────────────────────────────
Step 6 "Переводим $user в $gEdit" 'Права на папки НЕ трогаем — только членство в группе. Заработает после НОВОГО входа (новый токен).'
Remove-LocalGroupMember -Group $gRead -Member $user
Add-LocalGroupMember -Group $gEdit -Member $user
Write-Status OK "$user ∈ $gEdit (из $gRead убран)"
Write-Host '        Закрой старое окно runas и открой новое — теперь и Secret, и запись работают.' -ForegroundColor Yellow
Pause-Lab

# ── 7. Итог ─────────────────────────────────────────────────────────────────
Step 7 'Итоговые права — как их видит Windows' ''
& "$PSScriptRoot\04_Get-FolderPermissions.ps1" -Path $root -Recurse

Write-Host ''
Write-Host '  Что ты сейчас сделал руками — это и есть работа админа с доступами:' -ForegroundColor Green
Write-Host '   • права даны группам один раз; людей переставляешь между группами' -ForegroundColor Gray
Write-Host '   • наследование: подпапки получают права сверху, пока его не выключишь' -ForegroundColor Gray
Write-Host '   • «нет записи» = нет доступа; Deny почти никогда не нужен' -ForegroundColor Gray
Write-Host '   • новая группа работает после повторного входа' -ForegroundColor Gray
Write-Host ''
Write-Host '  Убрать стенд:  .\15_users_groups\07_Lab-Practice.ps1 -Cleanup' -ForegroundColor DarkYellow
