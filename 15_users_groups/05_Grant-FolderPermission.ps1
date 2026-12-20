<#
.SYNOPSIS
    Выдать (или забрать) группе права на папку — с бэкапом старых прав перед изменением и
    показом результата. Поддерживает -WhatIf.

.DESCRIPTION
    ЧТО ДЕЛАЕТ
      1. Сохраняет текущие права в reports\acl_backup\<папка>_<дата>.txt (icacls /save) — можно откатить.
      2. Добавляет запись «Разрешить» для группы с наследованием на подпапки и файлы
         (ContainerInherit + ObjectInherit) — так новые файлы автоматически получат те же права.
      3. Показывает итоговые права.

    ПРАВИЛА, КОТОРЫЕ СТОИТ СОБЛЮДАТЬ
      • Давай права ГРУППЕ, а не человеку (скрипт предупредит, если указан пользователь).
      • Обычным сотрудникам — Modify («Изменение»), а не FullControl:
        с FullControl человек может сам поменять права и выдать доступ кому угодно.
      • Read — для тех, кому только смотреть (архив, шаблоны, инструкции).
      • Не используй Deny без крайней необходимости: запрет сложно отлаживать.
      • Права на шару (\\server\share) — отдельный слой. Итог = самое строгое из двух.

    ОТКАТ
      icacls "<РОДИТЕЛЬСКАЯ папка>" /restore "<файл бэкапа>"

.PARAMETER Path
    Папка.

.PARAMETER Identity
    Группа (или пользователь): 'Sklad-RW', 'EHOSS\GG_Buhgalteria', 'Пользователи'.

.PARAMETER Rights
    Read | ReadAndExecute | Modify | FullControl

.PARAMETER Remove
    Убрать ВСЕ явные записи этой группы с папки (унаследованные не трогает).

.EXAMPLE
    .\15_users_groups\05_Grant-FolderPermission.ps1 -Path D:\Sklad -Identity 'Sklad-RW' -Rights Modify -WhatIf
.EXAMPLE
    .\15_users_groups\05_Grant-FolderPermission.ps1 -Path D:\Sklad -Identity 'Sklad-RO' -Rights ReadAndExecute
.EXAMPLE
    .\15_users_groups\05_Grant-FolderPermission.ps1 -Path D:\Sklad -Identity 'Sklad-RW' -Remove

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\15_users_groups\05_Grant-FolderPermission.ps1 -Path C:\LabShare -Identity 'Lab-Readers' -Rights ReadAndExecute -WhatIf
        .\15_users_groups\05_Grant-FolderPermission.ps1 -Path C:\LabShare -Identity 'Lab-Readers' -Rights ReadAndExecute

    Права админа: НУЖНЫ (или быть владельцем папки).
    Классикой:  icacls "D:\Sklad" /grant "Sklad-RW:(OI)(CI)M"
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Grant')]
param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][string]$Identity,
    [Parameter(ParameterSetName = 'Grant')][ValidateSet('Read', 'ReadAndExecute', 'Modify', 'FullControl')][string]$Rights = 'Modify',
    [Parameter(ParameterSetName = 'Remove')][switch]$Remove
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'GRANT PERMISSION' $(if ($Remove) { "Забрать у $Identity · $Path" } else { "$Identity → $Rights · $Path" })

if (-not (Test-Path -LiteralPath $Path -PathType Container)) { Write-Status FAIL 'Папка не найдена'; return }

# ── Проверяем, что Identity существует, и что это группа ────────────────────
try {
    $sid = (New-Object Security.Principal.NTAccount $Identity).Translate([Security.Principal.SecurityIdentifier])
    Write-Status OK "Найдено: $Identity  (SID $($sid.Value))"
} catch { Write-Status FAIL "Не найдено: $Identity. Создай группу: .\15_users_groups\03_Manage-LocalGroup.ps1 -Action Create -Group '$Identity'"; return }
$isUser = [bool](Get-LocalUser -SID $sid -ErrorAction SilentlyContinue)
if (-not $isUser -and (Get-Module -ListAvailable ActiveDirectory) -and $Identity -match '\\') {
    try { $isUser = (Get-ADObject -Filter "objectSid -eq '$($sid.Value)'" -ErrorAction Stop).ObjectClass -eq 'user' } catch { }
}
if ($isUser) { Write-Status WARN 'Это ПОЛЬЗОВАТЕЛЬ, а не группа. Лучше дать права группе и добавить человека в неё.' }
if ($Rights -eq 'FullControl' -and -not $Remove) { Write-Status WARN 'FullControl позволяет менять права. Обычно достаточно Modify.' }

# ── Бэкап ───────────────────────────────────────────────────────────────────
$backupDir = Get-ReportDir 'acl_backup'
$leaf = (Split-Path $Path -Leaf) -replace '[^\w.-]', '_'
$backup = Join-Path $backupDir ("{0}_{1:yyyy-MM-dd_HHmmss}.txt" -f $leaf, (Get-Date))

if ($PSCmdlet.ShouldProcess($Path, $(if ($Remove) { "Убрать явные права для $Identity" } else { "Разрешить $Identity : $Rights (папка, подпапки, файлы)" }))) {
    icacls "$Path" /save "$backup" /c | Out-Null
    Write-Status OK "Бэкап прав: $backup"

    # GetAccessControl('Access') — берём только список доступа, без владельца (иначе Set-Acl может ругаться)
    $acl = (Get-Item -LiteralPath $Path).GetAccessControl('Access')
    if ($Remove) {
        $acl.PurgeAccessRules($sid)                     # удаляет все ЯВНЫЕ записи этого SID
        Write-Status OK "Явные права $Identity удалены (унаследованные остались — они задаются выше)"
    } else {
        # FileSystemAccessRule(кто, права, наследование, распространение, разрешить/запретить)
        $rule = New-Object Security.AccessControl.FileSystemAccessRule(
            $sid,
            [Security.AccessControl.FileSystemRights]$Rights,
            'ContainerInherit, ObjectInherit',          # (CI)(OI) — на подпапки и файлы
            'None',                                     # и на саму папку тоже
            'Allow')
        $acl.AddAccessRule($rule)
        Write-Status OK "Добавлено: $Identity → $Rights"
    }
    Set-Acl -LiteralPath $Path -AclObject $acl

    Write-Section 'Итог (icacls)'
    icacls "$Path" | Select-Object -SkipLast 2 | ForEach-Object { Write-Host "  $_" -ForegroundColor Gray }
    Write-Host ''
    Write-Host '  Расшифровка: (OI) на файлы · (CI) на подпапки · (IO) только вложенные · (I) унаследовано' -ForegroundColor DarkGray
    Write-Host '               F полный · M изменение · RX чтение+выполнение · R чтение · W запись' -ForegroundColor DarkGray
    Write-Host "  Откат:  icacls `"$(Split-Path $Path)`" /restore `"$backup`"" -ForegroundColor DarkYellow
}
