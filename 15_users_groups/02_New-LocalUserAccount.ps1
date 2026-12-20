<#
.SYNOPSIS
    Создать ЛОКАЛЬНОГО пользователя на этом ПК: временный пароль, смена при первом входе,
    добавление в группы (по SID — работает и на русской Windows).

.DESCRIPTION
    ЧТО ПРОИСХОДИТ ВНУТРИ
      1. New-LocalUser создаёт запись в базе SAM этого ПК (C:\Windows\System32\config\SAM).
         Windows выдаёт новый SID: S-1-5-21-<номер этого ПК>-<RID 1000+>.
      2. Пользователь добавляется в группу «Пользователи» (S-1-5-32-545) — без этого он не сможет войти
         за клавиатурой (право «Локальный вход» есть у этой группы).
      3. Если указан -Admin — ещё и в «Администраторы» (S-1-5-32-544). Делай это ТОЛЬКО если правда нужно:
         локальный админ может всё на этом ПК, и любой вирус, запущенный им, — тоже.
      4. Пароль: либо вводишь сам (скрытый ввод), либо скрипт генерирует временный и требует
         сменить при первом входе (net user … /logonpasswordchg:yes).

    КОГДА НУЖНА ЛОКАЛЬНАЯ УЧЁТКА, А КОГДА ДОМЕННАЯ
      • В домене (EHOSS) сотрудникам создают ДОМЕННЫЕ учётки: ..\11_ad\Invoke-Onboarding.ps1
      • Локальная нужна для: ПК вне домена, сервисной учётки на одном ПК, тестов, аварийного входа.

.PARAMETER UserName
    Логин (латиницей, без пробелов, до 20 символов).

.PARAMETER FullName
    Полное имя для отображения.

.PARAMETER Groups
    Дополнительные группы (имена). «Пользователи» добавляются всегда.

.PARAMETER Admin
    Добавить в локальные Администраторы.

.PARAMETER AskPassword
    Ввести пароль самому, а не генерировать временный.

.EXAMPLE
    .\15_users_groups\02_New-LocalUserAccount.ps1 -UserName test.user -FullName 'Тестовый Пользователь' -WhatIf
.EXAMPLE
    .\15_users_groups\02_New-LocalUserAccount.ps1 -UserName sklad -FullName 'ПК склада' -Groups 'Remote Desktop Users'

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell ОТ АДМИНИСТРАТОРА):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\15_users_groups\02_New-LocalUserAccount.ps1 -UserName test.user -FullName 'Тест' -WhatIf
        .\15_users_groups\02_New-LocalUserAccount.ps1 -UserName test.user -FullName 'Тест'

    Права админа: НУЖНЫ.
    Посмотреть результат:   .\06_auth\01_users.ps1
    Удалить пользователя:   Remove-LocalUser -Name test.user     (его профиль C:\Users\test.user останется — удали вручную)
    Отключить, не удаляя:   Disable-LocalUser -Name test.user    (лучше, чем удалять: SID и права сохранятся)
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9._-]{1,20}$')][string]$UserName,
    [string]$FullName = '',
    [string]$Description = '',
    [string[]]$Groups = @(),
    [switch]$Admin,
    [switch]$AskPassword
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
Write-Banner 'NEW LOCAL USER' "$UserName · $env:COMPUTERNAME"
Assert-Admin -Require | Out-Null

if (Get-LocalUser -Name $UserName -ErrorAction SilentlyContinue) { Write-Status FAIL "Пользователь $UserName уже есть"; return }

# ── Пароль ──────────────────────────────────────────────────────────────────
# SecureString — пароль хранится в памяти зашифрованным и не попадает в историю команд
$tempPlain = $null
if ($AskPassword) {
    $pw = Read-Host "  Пароль для $UserName (ввод скрыт)" -AsSecureString
} else {
    # Временный пароль: 3 блока + цифры + символ — проходит требования сложности Windows
    $rnd = New-Object byte[] 9; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($rnd)
    $tempPlain = 'Tmp-' + (($rnd | ForEach-Object { '{0:x2}' -f $_ }) -join '').Substring(0, 10) + '!7'
    $pw = ConvertTo-SecureString $tempPlain -AsPlainText -Force
}

# ── Создание ────────────────────────────────────────────────────────────────
if ($PSCmdlet.ShouldProcess($UserName, 'Создать локального пользователя')) {
    $p = @{ Name = $UserName; Password = $pw; FullName = $FullName; Description = $(if ($Description) { $Description } else { "Создан $(Get-Date -Format dd.MM.yyyy) · $env:USERNAME" }) }
    $u = New-LocalUser @p
    Write-Status OK "Создан: $UserName   SID: $($u.SID.Value)"
    Write-Host "           └ RID $($u.SID.Value.Split('-')[-1]) — номер этой учётки на ПК (1000+ = созданные людьми)" -ForegroundColor DarkGray

    # Группы по SID → работает на любом языке Windows
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $UserName
    Write-Status OK 'Добавлен в «Пользователи» (S-1-5-32-545) — может входить за клавиатурой'
    if ($Admin) {
        Add-LocalGroupMember -SID 'S-1-5-32-544' -Member $UserName
        Write-Status WARN 'Добавлен в «Администраторы» (S-1-5-32-544) — полные права на этом ПК!'
    }
    foreach ($g in $Groups) {
        try { Add-LocalGroupMember -Group $g -Member $UserName -ErrorAction Stop; Write-Status OK "Добавлен в «$g»" }
        catch { Write-Status FAIL "Группа «$g»: $($_.Exception.Message)" }
    }

    if ($tempPlain) {
        net user $UserName /logonpasswordchg:yes | Out-Null          # сменить пароль при первом входе
        Write-Host ''
        Write-Host '  ┌──────────────────────────────────────────────┐' -ForegroundColor Yellow
        Write-Host ("  │  Временный пароль: {0,-26}│" -f $tempPlain) -ForegroundColor Yellow
        Write-Host '  │  Передай лично. При входе попросит сменить.  │' -ForegroundColor Yellow
        Write-Host '  └──────────────────────────────────────────────┘' -ForegroundColor Yellow
    }
}
