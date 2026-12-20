<#
.SYNOPSIS
    Локальные группы: показать все (с SID и количеством участников), создать, добавить/убрать
    участника, удалить группу.

.DESCRIPTION
    ЗАЧЕМ ГРУППЫ
      Главное правило админа: ПРАВА ДАЮТСЯ ГРУППАМ, А НЕ ЛЮДЯМ.
      Сделал группу «Sklad-RW», дал ей права на папку D:\Sklad один раз — дальше только
      добавляешь/убираешь людей из группы. Папку больше не трогаешь.

    ЧТО ВАЖНО ПОМНИТЬ
      • Новое членство начинает работать ТОЛЬКО ПОСЛЕ НОВОГО ВХОДА пользователя:
        список групп «запекается» в токен (пропуск) в момент входа.
      • Локальные группы живут только на этом ПК. В домене — группы AD (Get-ADGroup).
      • В локальную группу можно добавить и доменного пользователя/группу: 'EHOSS\ivan'.
      • Встроенные группы (S-1-5-32-xxx) удалить нельзя — и не надо.

    ВСТРОЕННЫЕ ГРУППЫ, КОТОРЫЕ ПОЛЕЗНО ЗНАТЬ
      Администраторы        S-1-5-32-544  — всё
      Пользователи          S-1-5-32-545  — обычная работа
      Remote Desktop Users  S-1-5-32-555  — вход по RDP (без админских прав!)
      Event Log Readers     S-1-5-32-573  — читать журналы (например, для мониторинга)
      Remote Management Users S-1-5-32-580 — PowerShell Remoting без админа
      Backup Operators      S-1-5-32-551  — читать ЛЮБЫЕ файлы. Опасная группа, держи пустой.

.PARAMETER Action
    List (по умолчанию) | Show | Create | Add | Remove | Delete

.EXAMPLE
    .\15_users_groups\03_Manage-LocalGroup.ps1
.EXAMPLE
    .\15_users_groups\03_Manage-LocalGroup.ps1 -Action Create -Group 'Sklad-RW' -Description 'Склад: чтение и запись'
.EXAMPLE
    .\15_users_groups\03_Manage-LocalGroup.ps1 -Action Add -Group 'Sklad-RW' -Member 'test.user'
.EXAMPLE
    .\15_users_groups\03_Manage-LocalGroup.ps1 -Action Show -Group 'Remote Desktop Users'

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\15_users_groups\03_Manage-LocalGroup.ps1
        .\15_users_groups\03_Manage-LocalGroup.ps1 -Action Create -Group 'Sklad-RW' -Description 'Склад RW'
        .\15_users_groups\03_Manage-LocalGroup.ps1 -Action Add    -Group 'Sklad-RW' -Member test.user
        .\15_users_groups\03_Manage-LocalGroup.ps1 -Action Remove -Group 'Sklad-RW' -Member test.user
        .\15_users_groups\03_Manage-LocalGroup.ps1 -Action Delete -Group 'Sklad-RW' -WhatIf

    Права админа: для List/Show не нужны, для изменений — НУЖНЫ.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('List', 'Show', 'Create', 'Add', 'Remove', 'Delete')][string]$Action = 'List',
    [string]$Group,
    [string[]]$Member,
    [string]$Description = ''
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'LOCAL GROUPS' "$Action$(if ($Group) { " · $Group" })"

function Get-Members($g) {
    try { @(Get-LocalGroupMember -Group $g -ErrorAction Stop) }
    catch {
        # Запасной путь через ADSI — когда в группе есть «осиротевший» SID удалённой учётки
        $grp = [ADSI]"WinNT://./$g,group"
        @($grp.psbase.Invoke('Members') | ForEach-Object {
            [pscustomobject]@{ Name = (($_.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $_, $null)) -replace '^WinNT://', '' -replace '/', '\'); ObjectClass = '?'; PrincipalSource = '' }
        })
    }
}

if ($Action -ne 'List' -and -not $Group) { Write-Status FAIL 'Укажи -Group'; return }
if ($Action -in 'Create', 'Add', 'Remove', 'Delete') { Assert-Admin -Require | Out-Null }

switch ($Action) {
    'List' {
        $danger = 'S-1-5-32-544', 'S-1-5-32-551', 'S-1-5-32-555', 'S-1-5-32-580'
        Write-Host ''
        Write-Host ('  {0,-38} {1,-14} {2,5}  {3}' -f 'Группа', 'SID', 'Чел.', 'Описание') -ForegroundColor DarkGray
        foreach ($g in (Get-LocalGroup | Sort-Object { $_.SID.Value })) {
            $cnt = (Get-Members $g.Name).Count
            $sidShort = if ($g.SID.Value -like 'S-1-5-32-*') { $g.SID.Value } else { '…-' + $g.SID.Value.Split('-')[-1] }
            $color = if ($g.SID.Value -in $danger -and $cnt) { 'Yellow' } elseif ($cnt) { 'White' } else { 'DarkGray' }
            $desc = "$($g.Description)"; if ($desc.Length -gt 50) { $desc = $desc.Substring(0, 49) + '…' }
            Write-Host ('  {0,-38} {1,-14} {2,5}  {3}' -f $g.Name, $sidShort, $cnt, $desc) -ForegroundColor $color
        }
        Write-Host "`n  Жёлтым — «сильные» группы, в которых кто-то есть. Проверь: .\15_users_groups\03_Manage-LocalGroup.ps1 -Action Show -Group '<имя>'" -ForegroundColor DarkGray
    }
    'Show' {
        $g = Get-LocalGroup -Name $Group
        Write-Status INFO "SID: $($g.SID.Value)"
        Write-Status INFO "Описание: $($g.Description)"
        Write-Section 'Участники'
        $m = Get-Members $Group
        if (-not $m) { Write-Host '  (пусто)' -ForegroundColor DarkGray }
        foreach ($x in $m) { Write-Host ('  {0,-40} {1,-8} {2}' -f $x.Name, $x.ObjectClass, $x.PrincipalSource) }
    }
    'Create' {
        if (Get-LocalGroup -Name $Group -ErrorAction SilentlyContinue) { Write-Status FAIL "Группа $Group уже есть"; return }
        if ($PSCmdlet.ShouldProcess($Group, 'Создать локальную группу')) {
            $g = New-LocalGroup -Name $Group -Description $Description
            Write-Status OK "Создана «$Group», SID $($g.SID.Value)"
            Write-Host '           ➜ Дальше: дай группе права на папку — .\15_users_groups\05_Grant-FolderPermission.ps1' -ForegroundColor DarkYellow
        }
    }
    'Add' {
        foreach ($mbr in $Member) {
            if ($PSCmdlet.ShouldProcess("$mbr → $Group", 'Добавить в группу')) {
                try { Add-LocalGroupMember -Group $Group -Member $mbr -ErrorAction Stop; Write-Status OK "$mbr добавлен в «$Group»" }
                catch { Write-Status FAIL "$mbr : $($_.Exception.Message)" }
            }
        }
        Write-Host '           ➜ Заработает после того, как пользователь выйдет и зайдёт снова.' -ForegroundColor DarkYellow
    }
    'Remove' {
        foreach ($mbr in $Member) {
            if ($PSCmdlet.ShouldProcess("$mbr из $Group", 'Убрать из группы')) {
                try { Remove-LocalGroupMember -Group $Group -Member $mbr -ErrorAction Stop; Write-Status OK "$mbr убран из «$Group»" }
                catch { Write-Status FAIL "$mbr : $($_.Exception.Message)" }
            }
        }
    }
    'Delete' {
        $g = Get-LocalGroup -Name $Group
        if ($g.SID.Value -like 'S-1-5-32-*') { Write-Status FAIL 'Это встроенная группа Windows — удалять нельзя'; return }
        if ($PSCmdlet.ShouldProcess($Group, 'Удалить группу (права, выданные ей на папки, станут «осиротевшими» SID)')) {
            Remove-LocalGroup -Name $Group
            Write-Status OK "Группа «$Group» удалена"
        }
    }
}
