<#
.SYNOPSIS
    Всё, что стартует само: реестр Run/RunOnce, папки «Автозагрузка», задачи планировщика,
    службы вне системных папок, WMI-подписки, подмена Winlogon. С проверкой цифровой подписи.

.DESCRIPTION
    Именно здесь прячется большинство вредоносов. Неподписанные файлы и файлы из
    AppData/Temp/ProgramData помечаются WARN, отсутствующие файлы — FAIL.
    От администратора видно больше (WMI-подписки, задачи других пользователей).

.EXAMPLE
    .\Get-Persistence.ps1 -Open
.EXAMPLE
    .\Get-Persistence.ps1 -OnlySuspicious

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        Set-ExecutionPolicy -Scope Process Bypass -Force
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\10_security\Get-Persistence.ps1 -OnlySuspicious -Open
        .\10_security\Get-Persistence.ps1 -Open      # всё, включая нормальное

    Права админа: желательно (WMI-подписки только от админа).
    Справка:  Get-Help .\10_security\Get-Persistence.ps1 -Full
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАК ПОНЯТЬ РЕЗУЛЬТАТ
#   OK (зелёный)  — файл есть, подписан, лежит в нормальном месте. Обычно не трогать.
#   WARN (жёлтый) — не подписан, ИЛИ лежит в AppData/Temp/ProgramData, ИЛИ запускает скрипт.
#                   Большинство WARN — это нормальные программы (Telegram, утилиты), но проверь каждую.
#   FAIL (красный) — файла нет (мусор) ИЛИ WMI-подписка/подмена Winlogon — это почти всегда вредонос.
#
#   ПРИЗНАКИ ВРЕДОНОСА В ЗАДАЧАХ ПЛАНИРОВЩИКА
#     ✖ Действие: powershell.exe -NoP -W Hidden -Enc <длинная строка base64>
#     ✖ Задача с именем, похожим на системное (GoogleUpdateTaskMachineCore1 — дубль), но путь в AppData
#     ✖ Запуск каждые 1–5 минут непонятного exe
#   НОРМАЛЬНО: Google/Edge/Adobe/OneDrive обновлялки, задачи производителя ноутбука.
# ═══════════════════════════════════════════════════════════════════════════
[CmdletBinding()]
param(
    [string[]]$ComputerName,
    [string]$ListPath,
    [pscredential]$Credential,
    [switch]$OnlySuspicious,
    [switch]$Open,
    [switch]$NoReport,
    [switch]$PassThru
)

Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

$targets = Get-TargetComputers -ComputerName $ComputerName -ListPath $ListPath
Write-Banner 'PERSISTENCE AUDIT' "Что запускается автоматически · ПК: $(@($targets).Count)"
Assert-Admin | Out-Null

$collector = {
    $items = New-Object System.Collections.Generic.List[object]

    function Get-ExePath([string]$cmd) {
        if (-not $cmd) { return $null }
        $c = [Environment]::ExpandEnvironmentVariables($cmd.Trim())
        if ($c -match '^"([^"]+)"') { return $Matches[1] }
        if ($c -match '^(.+?\.(exe|dll|bat|cmd|ps1|vbs|js|com|scr))(\s|,|$)') { return $Matches[1] }
        return ($c -split ' ')[0]
    }
    function Add-Item($source, $name, $command) {
        $exe = Get-ExePath $command
        if ($exe -and $exe -notmatch '\\' ) {
            $found = Get-Command $exe -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { $exe = $found.Source }
        }
        $exists = [bool]($exe -and (Test-Path -LiteralPath $exe -ErrorAction SilentlyContinue))
        $sig = 'нет файла'; $signer = ''
        if ($exists) {
            $s = Get-AuthenticodeSignature -LiteralPath $exe -ErrorAction SilentlyContinue
            $sig = "$($s.Status)"
            if ($s.SignerCertificate) { $signer = ($s.SignerCertificate.Subject -replace '^CN="?([^",]+).*', '$1') }
        }
        $items.Add([pscustomobject]@{ Source = $source; Name = $name; Command = $command; Exe = $exe; Exists = $exists; Signature = $sig; Signer = $signer })
    }

    # 1. Реестр
    $runKeys = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run'
    )
    foreach ($k in $runKeys) {
        if (-not (Test-Path $k)) { continue }
        $props = (Get-ItemProperty $k).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS(Path|ParentPath|ChildName|Drive|Provider)$' }
        foreach ($p in $props) { Add-Item ("Реестр: " + ($k -replace 'Software\\|Microsoft\\Windows\\CurrentVersion\\', '')) $p.Name "$($p.Value)" }
    }

    # 2. Winlogon — подмена оболочки
    $wl = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -ErrorAction SilentlyContinue
    if ($wl.Shell -and $wl.Shell -ne 'explorer.exe') { Add-Item 'Winlogon (подмена!)' 'Shell' $wl.Shell }
    if ($wl.Userinit -and $wl.Userinit.TrimEnd(',') -notmatch '\\system32\\userinit\.exe$') { Add-Item 'Winlogon (подмена!)' 'Userinit' $wl.Userinit }

    # 3. Папки «Автозагрузка»
    $startup = @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))
    $shell = New-Object -ComObject WScript.Shell
    foreach ($f in $startup) {
        if (-not $f -or -not (Test-Path $f)) { continue }
        Get-ChildItem $f -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini' | ForEach-Object {
            $target = if ($_.Extension -eq '.lnk') { $shell.CreateShortcut($_.FullName).TargetPath } else { $_.FullName }
            Add-Item 'Папка «Автозагрузка»' $_.Name "`"$target`""
        }
    }

    # 4. Задачи планировщика (не Microsoft)
    Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' } | ForEach-Object {
        foreach ($a in @($_.Actions)) {
            if ($a.Execute) { Add-Item 'Планировщик задач' ($_.TaskPath + $_.TaskName) ("`"$($a.Execute)`" $($a.Arguments)") }
        }
    }

    # 5. Службы с автозапуском вне Windows / Program Files
    Get-CimInstance Win32_Service -Filter "StartMode='Auto'" -ErrorAction SilentlyContinue | Where-Object {
        $_.PathName -and $_.PathName -notmatch '(?i)\\Windows\\|\\Program Files( \(x86\))?\\'
    } | ForEach-Object { Add-Item 'Служба' "$($_.Name) ($($_.DisplayName))" $_.PathName }

    # 6. WMI-подписки (классическая скрытая закладка; нужен админ)
    try {
        Get-CimInstance -Namespace root/subscription -ClassName __EventConsumer -ErrorAction Stop | ForEach-Object {
            $cmd = if ($_.CommandLineTemplate) { $_.CommandLineTemplate } elseif ($_.ScriptText) { 'script: ' + $_.ScriptText.Substring(0, [Math]::Min(80, $_.ScriptText.Length)) } else { $_.CimClass.CimClassName }
            if ($_.Name -ne 'SCM Event Log Consumer') { Add-Item 'WMI-подписка' $_.Name $cmd }
        }
    } catch { }

    $items
}

$results = New-Object System.Collections.Generic.List[object]
foreach ($it in (Invoke-Remote -ScriptBlock $collector -ComputerName $targets -Credential $Credential -Category 'Подключение')) {
    if ($it.PSObject.Properties['Status']) { $results.Add($it); continue }

    $suspiciousPath = $it.Exe -match '(?i)\\AppData\\|\\Temp\\|\\ProgramData\\|\\Users\\Public\\|\\Downloads\\'
    $scriptHost = $it.Exe -match '(?i)(powershell|pwsh|wscript|cscript|mshta|rundll32|regsvr32|cmd)\.exe$'
    $status = 'OK'; $why = @()
    if (-not $it.Exists)                           { $status = 'FAIL'; $why += 'файл не найден' }
    elseif ($it.Signature -ne 'Valid')             { $status = 'WARN'; $why += "подпись: $($it.Signature)" }
    if ($suspiciousPath -and $status -eq 'OK')     { $status = 'WARN' }
    if ($suspiciousPath)                           { $why += 'запуск из пользовательской/временной папки' }
    if ($scriptHost)                               { if ($status -eq 'OK') { $status = 'WARN' }; $why += 'запускает скрипт — проверь аргументы' }
    if ($it.Source -like 'Winlogon*' -or $it.Source -eq 'WMI-подписка') { $status = 'FAIL'; $why += 'нетипичное место, почти всегда закладка' }
    if ($status -eq 'OK') { $why += "подписано: $($it.Signer)" }

    if ($OnlySuspicious -and $status -eq 'OK') { continue }
    $results.Add((New-CheckResult -Computer $it.Computer -Category $it.Source -Check $it.Name -Status $status `
        -Value $(if ($it.Exe) { $it.Exe } else { $it.Command }) -Details (($why -join '; ') + " · $($it.Command)") `
        -Fix 'Погугли имя файла, проверь на virustotal.com; если чужое — отключи в Autoruns (Sysinternals)'))
}

$results | Sort-Object Computer, Category | Write-CheckResult -GroupByComputer:(@($targets).Count -gt 1)
Write-CheckSummary $results
if (-not $NoReport) {
    Export-CheckReport -Results $results -Name 'persistence' -Title 'Автозапуск и закладки' -Subtitle 'EHOSS · Persistence Audit' -Open:$Open | Out-Null
}
if ($PassThru) { $results }
