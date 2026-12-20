<#
.SYNOPSIS
    Проверка базовой защиты ПК: антивирус, BitLocker, брандмауэр, SMBv1, RDP, UAC, учётки, админы.

.DESCRIPTION
    Только чтение, ничего не меняет. Лучше запускать от администратора:
    без прав BitLocker, Secure Boot и SMB помечаются SKIP.
    Разрешённые локальные админы задаются в config.psd1 → Security.AllowedAdmins.

.EXAMPLE
    .\Invoke-SecurityBaseline.ps1 -Open
.EXAMPLE
    .\Invoke-SecurityBaseline.ps1 -ListPath ..\computers.txt -Credential (Get-Credential)

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\10_security\Invoke-SecurityBaseline.ps1 -Open
        .\10_security\Invoke-SecurityBaseline.ps1 -PassThru | Where-Object Status -eq FAIL

    Права админа: НУЖНЫ для BitLocker, Secure Boot, SMB.
    Справка:  Get-Help .\10_security\Invoke-SecurityBaseline.ps1 -Full
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName,
    [string]$ListPath,
    [pscredential]$Credential,
    [switch]$Open,
    [switch]$NoReport,
    [switch]$Quiet,
    [switch]$PassThru
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

$cfg = (Get-KitConfig).Security
$allowedAdmins = if ($cfg -and $cfg.AllowedAdmins) { $cfg.AllowedAdmins } else { @('Administrator', 'Администратор', 'Domain Admins', 'Администраторы домена') }
$sigWarnDays = if ($cfg -and $cfg.DefenderSignatureMaxDays) { $cfg.DefenderSignatureMaxDays } else { 3 }

$targets = Get-TargetComputers -ComputerName $ComputerName -ListPath $ListPath
if (-not $Quiet) {
    Write-Banner 'SECURITY BASELINE' "Базовая защита ПК · ПК: $(@($targets).Count)"
    Assert-Admin | Out-Null
}

# ── Сбор (выполняется на проверяемом ПК) ─────────────────────────────────────
$collector = {
    function Get-Reg($path, $name) { try { (Get-ItemProperty -Path $path -Name $name -ErrorAction Stop).$name } catch { $null } }
    $d = [ordered]@{}

    # Антивирус
    $d.Defender = $null
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $d.Defender = [pscustomobject]@{
            Enabled   = $mp.AntivirusEnabled
            RealTime  = $mp.RealTimeProtectionEnabled
            SigAge    = $mp.AntivirusSignatureAge
            QuickAge  = $mp.QuickScanAge
            Tamper    = $(try { $mp.IsTamperProtected } catch { $null })
        }
    } catch { }
    $d.AvProducts = @()
    try { $d.AvProducts = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop | Select-Object -ExpandProperty displayName) } catch { }

    # BitLocker (нужен админ)
    $d.BitLocker = $null
    try {
        $d.BitLocker = @(Get-BitLockerVolume -ErrorAction Stop | Where-Object VolumeType -eq 'OperatingSystem' |
            Select-Object MountPoint, ProtectionStatus, VolumeStatus, EncryptionPercentage)
    } catch { }
    $d.IsLaptop = [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)

    # Брандмауэр
    $d.Firewall = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue | Select-Object Name, Enabled)

    # SMBv1
    $d.Smb1 = $null
    try { $d.Smb1 = (Get-SmbServerConfiguration -ErrorAction Stop).EnableSMB1Protocol } catch { }

    # RDP и NLA
    $d.RdpDeny = Get-Reg 'HKLM:\System\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections'
    $d.RdpNla  = Get-Reg 'HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' 'UserAuthentication'

    # UAC
    $d.UacLua     = Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA'
    $d.UacConsent = Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'ConsentPromptBehaviorAdmin'

    # Автовход с сохранённым паролем
    $d.AutoLogon   = Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' 'AutoAdminLogon'
    $d.AutoLogonPw = [bool](Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' 'DefaultPassword')

    # Secure Boot (нужен админ)
    $d.SecureBoot = $null
    try { $d.SecureBoot = Confirm-SecureBootUEFI -ErrorAction Stop } catch { }

    # Служба обновлений
    $d.WuStart = (Get-CimInstance Win32_Service -Filter "Name='wuauserv'" -ErrorAction SilentlyContinue).StartMode

    # Локальные учётки
    $d.Users = @(Get-LocalUser -ErrorAction SilentlyContinue | Select-Object Name, Enabled, PasswordRequired, PasswordExpires,
        @{ N = 'Rid'; E = { $_.SID.Value.Split('-')[-1] } }, LastLogon)

    # Состав локальных Администраторов (через ADSI — без бага Get-LocalGroupMember)
    $d.Admins = @()
    try {
        $grpName = (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
        $grp = [ADSI]"WinNT://./$grpName,group"
        $d.Admins = @($grp.psbase.Invoke('Members') | ForEach-Object {
            $path = $_.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $_, $null)
            ($path -replace '^WinNT://', '') -replace '/', '\'
        })
    } catch { }

    [pscustomobject]$d
}

# ── Оценка ───────────────────────────────────────────────────────────────────
$results = New-Object System.Collections.Generic.List[object]
foreach ($raw in (Invoke-Remote -ScriptBlock $collector -ComputerName $targets -Credential $Credential)) {
    if ($raw.PSObject.Properties['Status']) { $results.Add($raw); continue }
    $pc = $raw.Computer
    $add = { param($cat, $chk, $st, $val, $det = '', $fix = '')
        $results.Add((New-CheckResult -Computer $pc -Category $cat -Check $chk -Status $st -Value $val -Details $det -Fix $fix)) }

    # Антивирус
    $df = $raw.Defender
    if ($df -and $df.Enabled) {
        if ($df.RealTime) { & $add 'Антивирус' 'Defender: защита в реальном времени' OK 'включена' }
        else { & $add 'Антивирус' 'Defender: защита в реальном времени' FAIL 'ВЫКЛЮЧЕНА' '' 'Безопасность Windows → Защита от вирусов → Управление настройками' }
        $st = if ($df.SigAge -gt 7) { 'FAIL' } elseif ($df.SigAge -gt $sigWarnDays) { 'WARN' } else { 'OK' }
        & $add 'Антивирус' 'Defender: возраст баз' $st "$($df.SigAge) дн." '' 'Update-MpSignature'
        $st = if ($df.QuickAge -gt 14) { 'WARN' } else { 'OK' }
        & $add 'Антивирус' 'Defender: последняя быстрая проверка' $st "$($df.QuickAge) дн. назад" '' 'Start-MpScan -ScanType QuickScan'
        if ($df.Tamper -eq $false) { & $add 'Антивирус' 'Защита от подделки (Tamper)' WARN 'выключена' 'Вредонос может отключить Defender' 'Безопасность Windows → Защита от подделки → Вкл' }
        elseif ($df.Tamper) { & $add 'Антивирус' 'Защита от подделки (Tamper)' OK 'включена' }
    } elseif ($raw.AvProducts.Count) {
        & $add 'Антивирус' 'Антивирус' INFO ($raw.AvProducts -join ', ') 'Defender выключен, стоит сторонний антивирус'
    } else {
        & $add 'Антивирус' 'Антивирус' FAIL 'не найден' 'Нет ни Defender, ни стороннего AV' 'Включить Microsoft Defender'
    }

    # Шифрование
    if ($null -eq $raw.BitLocker) {
        & $add 'Шифрование' 'BitLocker системного диска' SKIP 'нужен админ'
    } else {
        $bl = $raw.BitLocker | Select-Object -First 1
        $on = $bl -and ("$($bl.ProtectionStatus)" -in 'On', '1')
        if ($on) { & $add 'Шифрование' 'BitLocker системного диска' OK "включён ($($bl.EncryptionPercentage)%)" }
        elseif ($raw.IsLaptop) { & $add 'Шифрование' 'BitLocker системного диска' FAIL 'выключен' 'Ноутбук: при краже все данные читаются' 'manage-bde -on C: -RecoveryPassword  (ключ сохранить в AD/Bitwarden!)' }
        else { & $add 'Шифрование' 'BitLocker системного диска' WARN 'выключен' 'Стационарный ПК' 'Включить BitLocker, ключ восстановления — в AD' }
    }
    if ($null -eq $raw.SecureBoot) { & $add 'Шифрование' 'Secure Boot' SKIP 'нужен админ / Legacy BIOS' }
    elseif ($raw.SecureBoot) { & $add 'Шифрование' 'Secure Boot' OK 'включён' }
    else { & $add 'Шифрование' 'Secure Boot' WARN 'выключен' '' 'Включить в UEFI/BIOS' }

    # Сеть
    foreach ($fp in $raw.Firewall) {
        $on = "$($fp.Enabled)" -in 'True', '1'
        if ($on) { & $add 'Сеть' "Брандмауэр: $($fp.Name)" OK 'включён' }
        else { & $add 'Сеть' "Брандмауэр: $($fp.Name)" FAIL 'ВЫКЛЮЧЕН' '' "Set-NetFirewallProfile -Name $($fp.Name) -Enabled True" }
    }
    if ($null -eq $raw.Smb1) { & $add 'Сеть' 'SMBv1 (WannaCry)' SKIP 'нужен админ' }
    elseif ($raw.Smb1) { & $add 'Сеть' 'SMBv1 (WannaCry)' FAIL 'включён' 'Устаревший протокол, им распространялся WannaCry' 'Set-SmbServerConfiguration -EnableSMB1Protocol $false' }
    else { & $add 'Сеть' 'SMBv1 (WannaCry)' OK 'выключен' }

    if ($raw.RdpDeny -eq 0) {
        if ($raw.RdpNla -eq 1) { & $add 'Сеть' 'Удалённый рабочий стол (RDP)' INFO 'включён, NLA есть' 'Убедись, что 3389 не открыт наружу на MikroTik' }
        else { & $add 'Сеть' 'Удалённый рабочий стол (RDP)' WARN 'включён БЕЗ NLA' 'Вход до проверки учётки — риск перебора' 'Свойства системы → Удалённый доступ → «только с NLA»' }
    } else { & $add 'Сеть' 'Удалённый рабочий стол (RDP)' OK 'выключен' }

    # Система
    if ($raw.UacLua -eq 0) { & $add 'Система' 'UAC' FAIL 'выключен' 'Любая программа сразу получает права админа' 'Включить UAC (EnableLUA=1) и перезагрузить' }
    elseif ($raw.UacConsent -eq 0) { & $add 'Система' 'UAC' WARN 'без запроса для админов' '' 'Поднять ползунок UAC' }
    else { & $add 'Система' 'UAC' OK 'включён' }

    if ($raw.AutoLogon -eq '1' -and $raw.AutoLogonPw) { & $add 'Система' 'Автовход' FAIL 'пароль в реестре открытым текстом' 'Winlogon\DefaultPassword' 'Отключить автовход, удалить DefaultPassword' }
    elseif ($raw.AutoLogon -eq '1') { & $add 'Система' 'Автовход' WARN 'включён' }
    else { & $add 'Система' 'Автовход' OK 'выключен' }

    if ($raw.WuStart -eq 'Disabled') { & $add 'Система' 'Служба Windows Update' FAIL 'отключена' '' 'Set-Service wuauserv -StartupType Manual' }
    else { & $add 'Система' 'Служба Windows Update' OK "$($raw.WuStart)" }

    # Учётки
    $guest = $raw.Users | Where-Object Rid -eq '501'
    if ($guest -and $guest.Enabled) { & $add 'Учётные записи' "Гость ($($guest.Name))" FAIL 'включён' '' "Disable-LocalUser -Name '$($guest.Name)'" }
    else { & $add 'Учётные записи' 'Гость' OK 'выключен' }

    $builtin = $raw.Users | Where-Object Rid -eq '500'
    if ($builtin -and $builtin.Enabled) { & $add 'Учётные записи' "Встроенный админ ($($builtin.Name))" WARN 'включён' 'Его имя знают все — цель №1 для перебора' 'Отключить или использовать LAPS' }
    else { & $add 'Учётные записи' 'Встроенный админ' OK 'выключен' }

    $noPw = @($raw.Users | Where-Object { $_.Enabled -and -not $_.PasswordRequired })
    if ($noPw.Count) { & $add 'Учётные записи' 'Учётки без обязательного пароля' WARN "$($noPw.Count) шт." (($noPw.Name) -join ', ') 'net user <имя> /passwordreq:yes' }
    else { & $add 'Учётные записи' 'Учётки без обязательного пароля' OK 'нет' }

    $stale = @($raw.Users | Where-Object { $_.Enabled -and $_.Rid -notin '500', '501', '503', '504' -and $_.LastLogon -and ([datetime]$_.LastLogon) -lt (Get-Date).AddDays(-90) })
    if ($stale.Count) { & $add 'Учётные записи' 'Включены, но не входили 90+ дней' WARN "$($stale.Count) шт." (($stale.Name) -join ', ') 'Disable-LocalUser, если не нужна' }

    if ($raw.Admins.Count) {
        $extra = @($raw.Admins | Where-Object {
            $leaf = $_.Split('\')[-1]; -not ($allowedAdmins | Where-Object { $leaf -like $_ })
        })
        if ($extra.Count) { & $add 'Учётные записи' 'Лишние локальные админы' WARN "$($extra.Count) шт." ($extra -join ', ') 'Убрать лишних или добавить в Security.AllowedAdmins в config.psd1' }
        else { & $add 'Учётные записи' 'Локальные админы' OK (($raw.Admins | ForEach-Object { $_.Split('\')[-1] }) -join ', ') }
    }
}

if (-not $Quiet) {
    $results | Write-CheckResult -GroupByComputer:(@($targets).Count -gt 1)
    Write-CheckSummary $results
}
if (-not $NoReport) {
    Export-CheckReport -Results $results -Name 'security' -Title 'Базовая защита ПК' -Subtitle 'EHOSS · Security Baseline' -Open:$Open | Out-Null
}
if ($PassThru) { $results }
