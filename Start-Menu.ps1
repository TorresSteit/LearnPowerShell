<#
.SYNOPSIS
    Главное меню SysAdminKit: все проверки в одном месте, запуск по номеру.

.EXAMPLE
    .\Start-Menu.ps1

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\Start-Menu.ps1

    Права админа: желательно (иначе часть проверок SKIP).
    Справка:  Get-Help .\Start-Menu.ps1 -Full
#>
Import-Module "$PSScriptRoot\_lib\SysAdminKit.psm1" -Force

$items = @(
    @{ Key = '1';  Group = 'Ежедневное';   Title = 'Проверка здоровья ПК';            Script = '09_healthcheck\Invoke-HealthCheck.ps1';           Args = '-Open' }
    @{ Key = '2';  Group = 'Ежедневное';   Title = 'Утренний отчёт (всё + Telegram)';  Script = '14_automation\Invoke-DailyReport.ps1';            Args = '-Open' }
    @{ Key = '3';  Group = 'Безопасность'; Title = 'Базовая защита ПК';               Script = '10_security\Invoke-SecurityBaseline.ps1';         Args = '-Open' }
    @{ Key = '4';  Group = 'Безопасность'; Title = 'Автозапуск и закладки';           Script = '10_security\Get-Persistence.ps1';                 Args = '-OnlySuspicious -Open' }
    @{ Key = '5';  Group = 'Безопасность'; Title = 'Неудачные входы';                 Script = '03_security\05_logins.ps1';                       Args = '' }
    @{ Key = '6';  Group = 'Active Directory'; Title = 'Аудит AD';                    Script = '11_ad\Get-ADAudit.ps1';                           Args = '-Open' }
    @{ Key = '7';  Group = 'Active Directory'; Title = 'Кто блокирует учётку';        Script = '11_ad\Get-LockoutSource.ps1';                     Args = 'ASK:UserName' }
    @{ Key = '8';  Group = 'Active Directory'; Title = 'Увольнение (сначала -WhatIf)'; Script = '11_ad\Invoke-Offboarding.ps1';                   Args = 'ASK:Identity -WhatIf' }
    @{ Key = '9';  Group = 'Железо';       Title = 'Здоровье дисков';                 Script = '12_hardware\Get-DiskHealth.ps1';                  Args = '-Open' }
    @{ Key = '10'; Group = 'Железо';       Title = 'Батарея ноутбука';                Script = '12_hardware\Get-BatteryHealth.ps1';               Args = '' }
    @{ Key = '11'; Group = 'Железо';       Title = 'Сервер Dell (iDRAC)';             Script = '12_hardware\Get-IdracHealth.ps1';                 Args = 'CRED -Open' }
    @{ Key = '12'; Group = 'Сертификаты';  Title = 'HTTPS-сертификаты сайтов';        Script = '13_certificates\Test-WebCertificate.ps1';         Args = '' }
    @{ Key = '13'; Group = 'Сертификаты';  Title = 'Сертификаты Windows';             Script = '13_certificates\Get-ExpiringCertificates.ps1';    Args = '' }
    @{ Key = '14'; Group = 'Сеть';         Title = 'Пинг подсети';                    Script = '05_network\04_subnet.ps1';                        Args = 'ASK:Subnet' }
    @{ Key = '15'; Group = 'Сеть';         Title = 'Сканер портов';                   Script = '05_network\02_portscan.ps1';                      Args = 'ASK:Target' }
    @{ Key = '16'; Group = 'Учёт';         Title = 'Инвентаризация ПК и UPS';         Script = '08_inventory\00_Run-Audit.ps1';                   Args = '' }
    @{ Key = '17'; Group = 'Журналы';      Title = 'Лента безопасности (72 ч)';       Script = '17_eventlogs\01_Get-SecurityTimeline.ps1';        Args = '' }
    @{ Key = '18'; Group = 'Журналы';      Title = 'Новые службы и задачи';           Script = '17_eventlogs\02_Get-NewServicesAndTasks.ps1';     Args = '' }
    @{ Key = '19'; Group = 'Журналы';      Title = 'История RDP';                     Script = '17_eventlogs\03_Get-RdpHistory.ps1';              Args = '' }
    @{ Key = '20'; Group = 'Журналы';      Title = 'Подозрительный PowerShell';       Script = '17_eventlogs\04_Get-PowerShellActivity.ps1';      Args = '' }
    @{ Key = '21'; Group = 'Журналы';      Title = 'История USB-флешек';              Script = '17_eventlogs\05_Get-UsbHistory.ps1';              Args = '' }
    @{ Key = '22'; Group = 'Журналы';      Title = 'События Defender';                Script = '17_eventlogs\06_Get-DefenderEvents.ps1';          Args = '' }
    @{ Key = '23'; Group = 'Журналы';      Title = 'Сохранить журналы (инцидент)';    Script = '17_eventlogs\08_Export-EventLogs.ps1';            Args = '' }
    @{ Key = '24'; Group = 'Хэши и подписи'; Title = 'Хэш и подпись файла';          Script = '16_hashes_signatures\01_Get-FileHashInfo.ps1';    Args = 'ASK:Path' }
    @{ Key = '25'; Group = 'Хэши и подписи'; Title = 'Охота: неподписанные exe (7 дн.)'; Script = '16_hashes_signatures\04_Find-UnsignedExecutables.ps1'; Args = '' }
    @{ Key = '26'; Group = 'Сертификаты';  Title = 'Разобрать сертификат сайта';      Script = '13_certificates\Show-CertificateDetails.ps1';     Args = 'ASK:Url' }
    @{ Key = '27'; Group = 'Пользователи'; Title = 'Права на папку';                  Script = '15_users_groups\04_Get-FolderPermissions.ps1';    Args = 'ASK:Path' }
    @{ Key = '28'; Group = 'Пользователи'; Title = 'Локальные группы';                Script = '15_users_groups\03_Manage-LocalGroup.ps1';        Args = '' }
    @{ Key = '29'; Group = 'Пользователи'; Title = 'Права на систему (RDP, бэкап…)';  Script = '15_users_groups\06_Get-UserRights.ps1';           Args = '' }
)

while ($true) {
    Clear-Host
    Write-Banner 'SYSADMIN KIT' 'EHOSS · главное меню'
    $isAdmin = Test-IsAdmin
    Write-Host ''
    Write-Host '  Права: ' -ForegroundColor DarkGray -NoNewline
    if ($isAdmin) { Write-Host 'администратор' -ForegroundColor Green } else { Write-Host 'обычный пользователь (часть проверок будет SKIP)' -ForegroundColor Yellow }

    foreach ($g in ($items | Group-Object { $_.Group })) {
        Write-Host ''
        Write-Host "  $($g.Name)" -ForegroundColor DarkCyan
        foreach ($i in $g.Group) {
            Write-Host ('   {0,3}  ' -f $i.Key) -ForegroundColor Yellow -NoNewline
            Write-Host $i.Title
        }
    }
    Write-Host ''
    Write-Host '     R  ' -ForegroundColor Yellow -NoNewline; Write-Host 'Открыть папку с отчётами'
    Write-Host '     Q  ' -ForegroundColor Yellow -NoNewline; Write-Host 'Выход'
    Write-Host ''
    $choice = Read-Host '  Выбор'
    if ($choice -match '^[QqЙй]$') { break }
    if ($choice -match '^[RrКк]$') { Invoke-Item (Split-Path (Get-ReportDir 'daily')); continue }

    $item = $items | Where-Object { $_.Key -eq $choice.Trim() }
    if (-not $item) { continue }

    $splat = @{}; $switches = @()
    foreach ($tok in ($item.Args -split ' ' | Where-Object { $_ })) {
        if ($tok -like 'ASK:*') {
            $p = $tok.Substring(4); $v = Read-Host "  $p (Enter — по умолчанию)"
            if ($v) { $splat[$p] = $v }
        }
        elseif ($tok -eq 'CRED') { $splat.Credential = Get-Credential -Message 'Учётка iDRAC' }
        elseif ($tok -like '-*') { $splat[$tok.TrimStart('-')] = $true }
    }
    try { & (Join-Path $PSScriptRoot $item.Script) @splat }
    catch { Write-Status FAIL $_.Exception.Message }
    Write-Host ''
    Read-Host '  Enter — назад в меню' | Out-Null
}
