<#
.SYNOPSIS
    Права на папку/файл ПО-ЧЕЛОВЕЧЕСКИ: кто, что может, разрешено/запрещено, унаследовано или задано явно,
    на что распространяется. Плюс владелец, «осиротевшие» SID и типичные ошибки.

.DESCRIPTION
    КАК ЧИТАТЬ ПРАВА (подробно — КАК_РАБОТАЕТ_WINDOWS.md, раздел 4)
      Каждая строка = запись ACE: КТО + ЧТО + Разрешить/Запретить + откуда взялась.
      • Запрет сильнее разрешения.
      • Права из всех групп пользователя СКЛАДЫВАЮТСЯ.
      • Нет подходящей записи = доступа нет.
      • «Унаследовано» — пришло с папки выше; поменять можно только там (или отключив наследование).

    УРОВНИ ПРАВ
      Полный доступ       — всё + менять права. Только админам и SYSTEM.
      Изменение (Modify)  — читать, писать, УДАЛЯТЬ. Нормальное право для рабочих папок.
      Чтение и выполнение — открыть, скопировать, запустить.
      Запись (Write)      — создать/дописать, но НЕ удалить.

.PARAMETER Path
    Папка или файл.

.PARAMETER Recurse
    Показать подпапки, у которых права ОТЛИЧАЮТСЯ от родителя (явно заданы или наследование выключено).

.EXAMPLE
    .\15_users_groups\04_Get-FolderPermissions.ps1 -Path C:\Users\Public
.EXAMPLE
    .\15_users_groups\04_Get-FolderPermissions.ps1 -Path D:\Share -Recurse

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\15_users_groups\04_Get-FolderPermissions.ps1 -Path C:\Users\Public
        .\15_users_groups\04_Get-FolderPermissions.ps1 -Path $env:USERPROFILE
        .\15_users_groups\04_Get-FolderPermissions.ps1 -Path D:\Share -Recurse

    Права админа: желательно (иначе на чужие папки — «Отказано в доступе»).
    То же самое классикой:  icacls "D:\Share"
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [switch]$Recurse
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

# Переводим технические флаги .NET в понятный русский
function Get-RightsText($rights) {
    $r = "$rights"
    if ($r -match 'FullControl') { return 'Полный доступ' }
    if ($r -match 'Modify')      { return 'Изменение (читать, писать, удалять)' }
    if ($r -match 'ReadAndExecute' -and $r -match 'Write') { return 'Чтение + запись (без удаления)' }
    if ($r -match 'ReadAndExecute') { return 'Чтение и выполнение' }
    if ($r -match '^Read(, Synchronize)?$') { return 'Чтение' }
    if ($r -match 'Write')       { return 'Запись (без удаления)' }
    if ($r -match '268435456')   { return 'Полный доступ (для вложенных)' }        # GENERIC_ALL
    if ($r -match '-536805376')  { return 'Изменение (для вложенных)' }            # GENERIC_EXECUTE|WRITE|READ|DELETE
    if ($r -match '-1610612736') { return 'Чтение и выполнение (для вложенных)' }  # GENERIC_READ|EXECUTE
    return "особые: $r"
}
function Get-ScopeText($ace) {
    $i = "$($ace.InheritanceFlags)"; $p = "$($ace.PropagationFlags)"
    $s = if ($i -match 'ContainerInherit' -and $i -match 'ObjectInherit') { 'папка, подпапки и файлы' }
         elseif ($i -match 'ContainerInherit') { 'папка и подпапки' }
         elseif ($i -match 'ObjectInherit') { 'папка и файлы' }
         else { 'только эта папка' }
    if ($p -match 'InheritOnly') { $s = $s -replace '^папка, |^папка и ', 'только ' }
    $s
}
function Show-Acl($item, [switch]$Short) {
    $acl = Get-Acl -LiteralPath $item
    if (-not $Short) {
        Write-Section 'Владелец'
        Write-Host "  $($acl.Owner)" -ForegroundColor Cyan
        Write-Host '  (владелец ВСЕГДА может поменять права, даже если себе всё запретил)' -ForegroundColor DarkGray
        Write-Section 'Наследование'
        if ($acl.AreAccessRulesProtected) { Write-Status WARN 'ВЫКЛЮЧЕНО — права этой папки не зависят от родителя' }
        else { Write-Status OK 'включено — права приходят с папки выше' }
        Write-Section 'Кто что может'
    }
    foreach ($a in ($acl.Access | Sort-Object IsInherited, AccessControlType -Descending)) {
        $who = "$($a.IdentityReference)"
        $orphan = $who -match '^S-1-5-21-'                 # SID без имени → учётку удалили
        $deny = "$($a.AccessControlType)" -eq 'Deny'
        $color = if ($deny) { 'Red' } elseif ($orphan) { 'DarkYellow' } elseif ($a.IsInherited) { 'Gray' } else { 'White' }
        $type = if ($deny) { 'ЗАПРЕТ' } else { 'разреш.' }
        $src = if ($a.IsInherited) { 'унасл.' } else { 'ЯВНО' }
        Write-Host ('  {0,-7} {1,-6} {2,-36} ' -f $type, $src, $(if ($who.Length -gt 36) { $who.Substring(0, 35) + '…' } else { $who })) -ForegroundColor $color -NoNewline
        Write-Host ('{0,-38}' -f (Get-RightsText $a.FileSystemRights)) -ForegroundColor $color -NoNewline
        Write-Host (Get-ScopeText $a) -ForegroundColor DarkGray
    }
    return $acl
}

Write-Banner 'NTFS PERMISSIONS' $Path
if (-not (Test-Path -LiteralPath $Path)) { Write-Status FAIL 'Путь не найден'; return }
$acl = Show-Acl $Path

# ── Подсказки по типичным проблемам ─────────────────────────────────────────
Write-Section 'Проверка'
$explicitUsers = @($acl.Access | Where-Object { -not $_.IsInherited -and "$($_.IdentityReference)" -notmatch 'BUILTIN|NT AUTHORITY|СИСТЕМА|SYSTEM|Admins|Администр|CREATOR|СОЗДАТЕЛЬ|Users$|Пользователи$' })
$orphans = @($acl.Access | Where-Object { "$($_.IdentityReference)" -match '^S-1-5-21-' })
$everyone = @($acl.Access | Where-Object { "$($_.IdentityReference)" -match 'Everyone|^Все$' -and "$($_.FileSystemRights)" -match 'FullControl|Modify' })
if ($everyone)  { Write-Status WARN '«Все» могут изменять/удалять — слишком широко. Дай права конкретной группе.' }
if ($orphans)   { Write-Status WARN "Осиротевших SID: $($orphans.Count) — учётки удалены. Убери: icacls `"$Path`" /remove `"<SID>`"" }
if ($explicitUsers.Count -gt 3) { Write-Status INFO "Явных записей: $($explicitUsers.Count). Если это отдельные люди — лучше сделать группу (правило AGDLP)." }
if (@($acl.Access | Where-Object { "$($_.AccessControlType)" -eq 'Deny' })) { Write-Status INFO 'Есть ЗАПРЕТЫ. Запрет сильнее любого разрешения — проверь, что так и задумано.' }
if (-not ($everyone -or $orphans)) { Write-Status OK 'Явных проблем не видно' }

# ── Подпапки с отличающимися правами ────────────────────────────────────────
if ($Recurse) {
    Write-Section 'Подпапки, где права отличаются от родителя'
    $found = 0
    Get-ChildItem -LiteralPath $Path -Directory -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
        try { $a = Get-Acl -LiteralPath $_.FullName } catch { Write-Host "  ⛔ нет доступа: $($_.FullName)" -ForegroundColor DarkRed; return }
        $explicit = @($a.Access | Where-Object { -not $_.IsInherited })
        if ($a.AreAccessRulesProtected -or $explicit) {
            $found++
            Write-Host ''
            Write-Host "  📁 $($_.FullName)" -ForegroundColor Magenta -NoNewline
            Write-Host $(if ($a.AreAccessRulesProtected) { '   [наследование выключено]' } else { '' }) -ForegroundColor Yellow
            foreach ($e in $explicit) {
                Write-Host ('       {0,-36} {1}' -f $e.IdentityReference, (Get-RightsText $e.FileSystemRights)) -ForegroundColor Gray
            }
        }
    }
    if (-not $found) { Write-Status OK 'Все подпапки просто наследуют права — это идеально' }
}

Write-Host ''
Write-Host '  Белым — заданные явно, серым — унаследованные, красным — запреты, оранжевым — удалённые учётки.' -ForegroundColor DarkGray
