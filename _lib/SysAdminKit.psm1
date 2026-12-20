<#
.SYNOPSIS
    SysAdminKit — общая библиотека для всех скриптов в LearnPowerShell.

.DESCRIPTION
    Единый формат результата проверки (New-CheckResult) + красивый вывод в консоль,
    HTML/CSV-отчёты, отправка в Telegram, загрузка config.psd1.

    Подключение в скрипте:
        Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

    Совместимо с Windows PowerShell 5.1 и PowerShell 7+.
#>

Set-StrictMode -Version 2.0

$script:KitRoot = Split-Path -Parent $PSScriptRoot   # ...\LearnPowerShell

$script:StatusStyle = @{
    OK   = @{ Tag = '  OK  '; Color = 'Green';    Html = '#1f9d55'; Weight = 0 }
    INFO = @{ Tag = ' INFO '; Color = 'Cyan';     Html = '#2b7bb9'; Weight = 1 }
    SKIP = @{ Tag = ' SKIP '; Color = 'DarkGray'; Html = '#8a8f98'; Weight = 1 }
    WARN = @{ Tag = ' WARN '; Color = 'Yellow';   Html = '#d69e00'; Weight = 2 }
    FAIL = @{ Tag = ' FAIL '; Color = 'Red';      Html = '#d64545'; Weight = 3 }
}

# ─────────────────────────────────────────────────────────────────────────────
#  Консоль
# ─────────────────────────────────────────────────────────────────────────────

function Write-Banner {
    <# Большой заголовок в рамке в начале скрипта. #>
    param(
        [Parameter(Mandatory)][string]$Title,
        [string]$Subtitle
    )
    $lines = @($Title)
    if ($Subtitle) { $lines += $Subtitle }
    $lines += ('{0}  ·  {1}  ·  {2}' -f $env:COMPUTERNAME, $env:USERNAME, (Get-Date -Format 'dd.MM.yyyy HH:mm'))
    $width = ($lines | Measure-Object -Property Length -Maximum).Maximum + 4

    Write-Host ''
    Write-Host ('╔' + ('═' * $width) + '╗') -ForegroundColor DarkCyan
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $color = if ($i -eq 0) { 'White' } elseif ($i -eq $lines.Count - 1) { 'DarkGray' } else { 'Gray' }
        Write-Host '║  ' -ForegroundColor DarkCyan -NoNewline
        Write-Host $lines[$i].PadRight($width - 2) -ForegroundColor $color -NoNewline
        Write-Host '║' -ForegroundColor DarkCyan
    }
    Write-Host ('╚' + ('═' * $width) + '╝') -ForegroundColor DarkCyan
}

function Write-Section {
    <# Подзаголовок раздела:  ── Диски ──────────── #>
    param([Parameter(Mandatory)][string]$Title)
    $line = '─' * [Math]::Max(3, 60 - $Title.Length)
    Write-Host ''
    Write-Host '── ' -ForegroundColor DarkCyan -NoNewline
    Write-Host $Title -ForegroundColor White -NoNewline
    Write-Host " $line" -ForegroundColor DarkCyan
}

function Write-Status {
    <# Одна строка статуса без объекта: Write-Status OK 'Брандмауэр включён' #>
    param(
        [Parameter(Mandatory, Position = 0)][ValidateSet('OK', 'INFO', 'SKIP', 'WARN', 'FAIL')][string]$Status,
        [Parameter(Mandatory, Position = 1)][string]$Message
    )
    $s = $script:StatusStyle[$Status]
    Write-Host '  [' -ForegroundColor DarkGray -NoNewline
    Write-Host $s.Tag -ForegroundColor $s.Color -NoNewline
    Write-Host '] ' -ForegroundColor DarkGray -NoNewline
    Write-Host $Message
}

# ─────────────────────────────────────────────────────────────────────────────
#  Результат проверки — единый объект для всех скриптов
# ─────────────────────────────────────────────────────────────────────────────

function New-CheckResult {
    <#
    .SYNOPSIS  Создаёт объект результата проверки.
    .EXAMPLE   New-CheckResult -Category 'Диски' -Check 'C:' -Status WARN -Value '9% свободно'
    #>
    param(
        [string]$Computer = $env:COMPUTERNAME,
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$Check,
        [Parameter(Mandatory)][ValidateSet('OK', 'INFO', 'SKIP', 'WARN', 'FAIL')][string]$Status,
        [string]$Value = '',
        [string]$Details = '',
        [string]$Fix = ''
    )
    [pscustomobject]@{
        PSTypeName = 'SysAdminKit.CheckResult'
        Computer   = $Computer
        Category   = $Category
        Check      = $Check
        Status     = $Status
        Value      = $Value
        Details    = $Details
        Fix        = $Fix
        Time       = Get-Date
    }
}

function Write-CheckResult {
    <#
    .SYNOPSIS  Красиво печатает результаты и пропускает их дальше по конвейеру.
    .EXAMPLE   $results | Write-CheckResult | Export-Csv ...
    #>
    param(
        [Parameter(ValueFromPipeline)]$InputObject,
        [switch]$PassThru,
        [switch]$GroupByComputer
    )
    begin { $lastGroup = $null; $lastComputer = $null }
    process {
        if (-not $InputObject) { return }
        $r = $InputObject
        if ($GroupByComputer -and $r.Computer -ne $lastComputer) {
            Write-Host ''
            Write-Host "▌ $($r.Computer)" -ForegroundColor Magenta
            $lastComputer = $r.Computer; $lastGroup = $null
        }
        if ($r.Category -ne $lastGroup) {
            Write-Section $r.Category
            $lastGroup = $r.Category
        }
        $s = $script:StatusStyle[$r.Status]
        $name = $r.Check
        if ($name.Length -gt 38) { $name = $name.Substring(0, 37) + '…' }

        Write-Host '  [' -ForegroundColor DarkGray -NoNewline
        Write-Host $s.Tag -ForegroundColor $s.Color -NoNewline
        Write-Host '] ' -ForegroundColor DarkGray -NoNewline
        Write-Host $name.PadRight(40, ' ') -NoNewline
        Write-Host $r.Value -ForegroundColor $(if ($r.Status -in 'WARN', 'FAIL') { $s.Color } else { 'Gray' })
        if ($r.Details -and $r.Status -in 'WARN', 'FAIL') {
            Write-Host ("           └ {0}" -f $r.Details) -ForegroundColor DarkGray
        }
        if ($r.Fix -and $r.Status -in 'WARN', 'FAIL') {
            Write-Host ("           ➜ {0}" -f $r.Fix) -ForegroundColor DarkYellow
        }
        if ($PassThru) { $r }
    }
}

function Write-CheckSummary {
    <# Итоговая плашка: 12 OK · 3 WARN · 1 FAIL #>
    param([Parameter(Mandatory)][AllowEmptyCollection()]$Results)
    $c = Get-StatusCounts $Results
    Write-Host ''
    Write-Host ('═' * 64) -ForegroundColor DarkCyan
    Write-Host '  ИТОГ: ' -ForegroundColor White -NoNewline
    foreach ($st in 'OK', 'INFO', 'WARN', 'FAIL', 'SKIP') {
        if ($c[$st] -gt 0) {
            Write-Host ("{0} {1}" -f $c[$st], $st) -ForegroundColor $script:StatusStyle[$st].Color -NoNewline
            Write-Host '   ' -NoNewline
        }
    }
    Write-Host ''
    $verdict = if ($c.FAIL) { @('Есть критичные проблемы', 'Red') }
               elseif ($c.WARN) { @('Есть на что посмотреть', 'Yellow') }
               else { @('Всё в порядке', 'Green') }
    Write-Host "  $($verdict[0])" -ForegroundColor $verdict[1]
    Write-Host ('═' * 64) -ForegroundColor DarkCyan
}

function Get-StatusCounts {
    param([AllowEmptyCollection()]$Results)
    $c = @{ OK = 0; INFO = 0; SKIP = 0; WARN = 0; FAIL = 0 }
    foreach ($r in @($Results)) { if ($r -and $c.ContainsKey($r.Status)) { $c[$r.Status]++ } }
    $c
}

# ─────────────────────────────────────────────────────────────────────────────
#  Утилиты
# ─────────────────────────────────────────────────────────────────────────────

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Admin {
    <# Предупреждает (или останавливает с -Require), если окно не от админа. #>
    param([switch]$Require)
    if (Test-IsAdmin) { return $true }
    if ($Require) { throw 'Нужен запуск от администратора (ПКМ по PowerShell → «Запуск от имени администратора»).' }
    Write-Status WARN 'Окно НЕ от администратора — часть проверок будет помечена SKIP.'
    return $false
}

function Format-Bytes {
    param([double]$Bytes)
    if ($Bytes -ge 1TB) { '{0:N2} TB' -f ($Bytes / 1TB) }
    elseif ($Bytes -ge 1GB) { '{0:N1} GB' -f ($Bytes / 1GB) }
    elseif ($Bytes -ge 1MB) { '{0:N0} MB' -f ($Bytes / 1MB) }
    elseif ($Bytes -ge 1KB) { '{0:N0} KB' -f ($Bytes / 1KB) }
    else { "$Bytes B" }
}

function Get-TargetComputers {
    <#
    .SYNOPSIS  Список ПК: из параметра, из файла или локальный.
    .DESCRIPTION
        Файл по умолчанию — computers.txt в корне LearnPowerShell (одно имя/IP в строке, # — комментарий).
    #>
    param([string[]]$ComputerName, [string]$ListPath)
    if ($ComputerName) { return $ComputerName }
    if (-not $ListPath) { $ListPath = Join-Path $script:KitRoot 'computers.txt' }
    if ($ListPath -and (Test-Path $ListPath)) {
        return Get-Content $ListPath | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^#' }
    }
    return @($env:COMPUTERNAME)
}

function Get-KitConfig {
    <# Загружает config.psd1 (если нет — config.example.psd1) из корня LearnPowerShell. #>
    foreach ($n in 'config.psd1', 'config.example.psd1') {
        $p = Join-Path $script:KitRoot $n
        if (Test-Path $p) { return Import-PowerShellDataFile $p }
    }
    return @{}
}

function Get-ReportDir {
    param([Parameter(Mandatory)][string]$Name)
    $d = Join-Path (Join-Path $script:KitRoot 'reports') $Name
    [IO.Directory]::CreateDirectory($d) | Out-Null
    $d
}

function Invoke-Remote {
    <#
    .SYNOPSIS  Выполняет блок кода локально или на удалённых ПК (WinRM) и не падает на недоступных.
    .OUTPUTS   Объекты из блока + свойство Computer. Ошибки подключения → CheckResult FAIL.
    #>
    param(
        [Parameter(Mandatory)][scriptblock]$ScriptBlock,
        [string[]]$ComputerName = @($env:COMPUTERNAME),
        [pscredential]$Credential,
        [object[]]$ArgumentList = @(),
        [string]$Category = 'Подключение'
    )
    foreach ($pc in $ComputerName) {
        $isLocal = $pc -in @($env:COMPUTERNAME, 'localhost', '.', '127.0.0.1')
        try {
            if ($isLocal) {
                $out = & $ScriptBlock @ArgumentList
            } else {
                $p = @{ ComputerName = $pc; ScriptBlock = $ScriptBlock; ArgumentList = $ArgumentList; ErrorAction = 'Stop' }
                if ($Credential) { $p.Credential = $Credential }
                $out = Invoke-Command @p
            }
            foreach ($o in @($out)) {
                if ($null -eq $o) { continue }
                $o | Add-Member -NotePropertyName Computer -NotePropertyValue ($(if ($isLocal) { $env:COMPUTERNAME } else { $pc })) -Force
                $o
            }
        } catch {
            New-CheckResult -Computer $pc -Category $Category -Check 'WinRM' -Status FAIL `
                -Value 'нет связи' -Details $_.Exception.Message `
                -Fix 'Проверь, что ПК включён; на нём от админа: Enable-PSRemoting -Force'
        }
    }
}

# ─────────────────────────────────────────────────────────────────────────────
#  Отчёты: CSV + красивый HTML
# ─────────────────────────────────────────────────────────────────────────────

function ConvertTo-HtmlReport {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()]$Results,
        [Parameter(Mandatory)][string]$Title,
        [string]$Subtitle = ''
    )
    $enc = { param($t) [System.Net.WebUtility]::HtmlEncode([string]$t) }
    $c = Get-StatusCounts $Results
    $all = @($Results | Where-Object { $_ })
    $computers = @($all | Select-Object -ExpandProperty Computer -Unique)

    $cards = foreach ($st in 'FAIL', 'WARN', 'OK', 'INFO', 'SKIP') {
        '<div class="card" style="--c:{0}"><div class="num">{1}</div><div class="lbl">{2}</div></div>' -f `
            $script:StatusStyle[$st].Html, $c[$st], $st
    }

    $sections = foreach ($pcGroup in ($all | Group-Object Computer)) {
        $pcWorst = ($pcGroup.Group | ForEach-Object { $script:StatusStyle[$_.Status].Weight } | Measure-Object -Maximum).Maximum
        $pcColor = ($script:StatusStyle.Values | Where-Object { $_.Weight -eq $pcWorst } | Select-Object -First 1).Html
        $rows = foreach ($catGroup in ($pcGroup.Group | Group-Object Category)) {
            '<tr class="cat"><td colspan="4">{0}</td></tr>' -f (& $enc $catGroup.Name)
            foreach ($r in ($catGroup.Group | Sort-Object { - $script:StatusStyle[$_.Status].Weight })) {
                $extra = ''
                if ($r.Details) { $extra += '<div class="det">{0}</div>' -f (& $enc $r.Details) }
                if ($r.Fix -and $r.Status -in 'WARN', 'FAIL') { $extra += '<div class="fix">➜ {0}</div>' -f (& $enc $r.Fix) }
                '<tr><td><span class="pill" style="--c:{0}">{1}</span></td><td>{2}</td><td class="val">{3}</td><td>{4}</td></tr>' -f `
                    $script:StatusStyle[$r.Status].Html, $r.Status, (& $enc $r.Check), (& $enc $r.Value), $extra
            }
        }
        @"
<section>
  <h2><span class="dot" style="background:$pcColor"></span>$(& $enc $pcGroup.Name)</h2>
  <table><thead><tr><th>Статус</th><th>Проверка</th><th>Значение</th><th>Подробности</th></tr></thead>
  <tbody>$($rows -join "`n")</tbody></table>
</section>
"@
    }

    @"
<!DOCTYPE html>
<html lang="ru"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$(& $enc $Title)</title>
<style>
  :root{--bg:#f5f6f8;--fg:#1d2330;--muted:#6b7280;--panel:#fff;--line:#e6e8ec;--cat:#f0f2f5}
  @media (prefers-color-scheme:dark){:root{--bg:#12151b;--fg:#e6e8ec;--muted:#9aa1ad;--panel:#1b1f27;--line:#2a303b;--cat:#222833}}
  *{box-sizing:border-box} body{margin:0;font:14px/1.5 "Segoe UI",system-ui,sans-serif;background:var(--bg);color:var(--fg)}
  header{padding:28px 32px 8px} h1{margin:0;font-size:26px;font-weight:650} .sub{color:var(--muted);margin-top:4px}
  .cards{display:flex;gap:12px;flex-wrap:wrap;padding:16px 32px}
  .card{background:var(--panel);border:1px solid var(--line);border-left:5px solid var(--c);border-radius:10px;padding:12px 18px;min-width:110px}
  .num{font-size:26px;font-weight:700;color:var(--c)} .lbl{color:var(--muted);font-size:12px;letter-spacing:.06em}
  section{background:var(--panel);border:1px solid var(--line);border-radius:12px;margin:16px 32px;overflow:hidden}
  h2{margin:0;padding:14px 18px;font-size:17px;border-bottom:1px solid var(--line);display:flex;align-items:center;gap:10px}
  .dot{width:11px;height:11px;border-radius:50%;display:inline-block}
  table{width:100%;border-collapse:collapse} th{text-align:left;font-weight:600;color:var(--muted);font-size:12px;padding:8px 18px;border-bottom:1px solid var(--line)}
  td{padding:8px 18px;border-bottom:1px solid var(--line);vertical-align:top} tr:last-child td{border-bottom:0}
  tr.cat td{background:var(--cat);font-weight:600;font-size:13px;padding:6px 18px}
  .pill{display:inline-block;min-width:52px;text-align:center;padding:2px 8px;border-radius:999px;font-size:11px;font-weight:700;color:#fff;background:var(--c)}
  .val{font-variant-numeric:tabular-nums;white-space:nowrap} .det{color:var(--muted);font-size:12.5px} .fix{color:#b7791f;font-size:12.5px;margin-top:2px}
  footer{color:var(--muted);font-size:12px;padding:8px 32px 32px}
</style></head><body>
<header><h1>$(& $enc $Title)</h1>
<div class="sub">$(& $enc $Subtitle) · ПК: $($computers.Count) · $(Get-Date -Format 'dd.MM.yyyy HH:mm') · собрал $(& $enc $env:USERNAME)@$(& $enc $env:COMPUTERNAME)</div></header>
<div class="cards">$($cards -join '')</div>
$($sections -join "`n")
<footer>SysAdminKit · LearnPowerShell</footer>
</body></html>
"@
}

function Export-CheckReport {
    <#
    .SYNOPSIS  Сохраняет результаты в CSV (для Excel) и HTML (для глаз). Возвращает путь к HTML.
    #>
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()]$Results,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Title,
        [string]$Subtitle = '',
        [switch]$Open
    )
    $dir = Get-ReportDir $Name
    $stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
    $csv = Join-Path $dir "$Name`_$stamp.csv"
    $html = Join-Path $dir "$Name`_$stamp.html"

    @($Results | Where-Object { $_ }) |
        Select-Object Computer, Category, Check, Status, Value, Details, Fix, Time |
        Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8 -Delimiter ';'
    ConvertTo-HtmlReport -Results $Results -Title $Title -Subtitle $Subtitle |
        Out-File -FilePath $html -Encoding utf8

    Write-Host ''
    Write-Host '  Отчёт: ' -ForegroundColor DarkGray -NoNewline; Write-Host $html -ForegroundColor Cyan
    Write-Host '  CSV:   ' -ForegroundColor DarkGray -NoNewline; Write-Host $csv -ForegroundColor DarkCyan
    if ($Open) { Invoke-Item $html }
    $html
}

# ─────────────────────────────────────────────────────────────────────────────
#  Telegram
# ─────────────────────────────────────────────────────────────────────────────

function Send-TelegramMessage {
    <#
    .SYNOPSIS  Отправляет сообщение (HTML-разметка Telegram) в чат.
    .DESCRIPTION
        Токен — от @BotFather, ChatId — свой id (узнать: написать боту, открыть
        https://api.telegram.org/bot<TOKEN>/getUpdates). Храни токен в config.psd1, не в git.
    #>
    param(
        [Parameter(Mandatory)][string]$Token,
        [Parameter(Mandatory)][string]$ChatId,
        [Parameter(Mandatory)][string]$Text,
        [string]$DocumentPath
    )
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $base = "https://api.telegram.org/bot$Token"
    if ($Text.Length -gt 4000) { $Text = $Text.Substring(0, 3990) + "`n…" }
    $body = @{ chat_id = $ChatId; text = $Text; parse_mode = 'HTML'; disable_web_page_preview = $true }
    Invoke-RestMethod -Uri "$base/sendMessage" -Method Post -ContentType 'application/json; charset=utf-8' `
        -Body ([Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json))) | Out-Null

    if ($DocumentPath -and (Test-Path $DocumentPath)) {
        # multipart вручную — работает и в PS 5.1
        $boundary = [guid]::NewGuid().ToString()
        $fileName = Split-Path $DocumentPath -Leaf
        $fileBytes = [IO.File]::ReadAllBytes($DocumentPath)
        $enc = [Text.Encoding]::UTF8
        $head = $enc.GetBytes("--$boundary`r`nContent-Disposition: form-data; name=`"chat_id`"`r`n`r`n$ChatId`r`n--$boundary`r`nContent-Disposition: form-data; name=`"document`"; filename=`"$fileName`"`r`nContent-Type: application/octet-stream`r`n`r`n")
        $tail = $enc.GetBytes("`r`n--$boundary--`r`n")
        $ms = New-Object IO.MemoryStream
        $ms.Write($head, 0, $head.Length); $ms.Write($fileBytes, 0, $fileBytes.Length); $ms.Write($tail, 0, $tail.Length)
        Invoke-RestMethod -Uri "$base/sendDocument" -Method Post -ContentType "multipart/form-data; boundary=$boundary" -Body $ms.ToArray() | Out-Null
    }
}

function Format-TelegramSummary {
    <# Короткая сводка для Telegram: счётчики + список WARN/FAIL. #>
    param([Parameter(Mandatory)][AllowEmptyCollection()]$Results, [Parameter(Mandatory)][string]$Title, [int]$MaxLines = 25)
    $enc = { param($t) [System.Net.WebUtility]::HtmlEncode([string]$t) }
    $c = Get-StatusCounts $Results
    $icon = if ($c.FAIL) { '🔴' } elseif ($c.WARN) { '🟡' } else { '🟢' }
    $lines = @("$icon <b>$(& $enc $Title)</b>", "✅ $($c.OK)   ⚠️ $($c.WARN)   ❌ $($c.FAIL)", '')
    $bad = @($Results | Where-Object { $_ -and $_.Status -in 'FAIL', 'WARN' } |
        Sort-Object { - $script:StatusStyle[$_.Status].Weight }, Computer)
    foreach ($r in ($bad | Select-Object -First $MaxLines)) {
        $i = if ($r.Status -eq 'FAIL') { '❌' } else { '⚠️' }
        $lines += "$i <b>$(& $enc $r.Computer)</b> · $(& $enc $r.Check): $(& $enc $r.Value)"
    }
    if ($bad.Count -gt $MaxLines) { $lines += "… и ещё $($bad.Count - $MaxLines)" }
    if (-not $bad) { $lines += 'Проблем не найдено.' }
    $lines -join "`n"
}

# ─────────────────────────────────────────────────────────────────────────────
#  Журналы событий
# ─────────────────────────────────────────────────────────────────────────────

function Get-EventData {
    <#
    .SYNOPSIS  Достаёт поля события (EventData / UserData) в хэш-таблицу: $d.TargetUserName, $d.IpAddress …
    .DESCRIPTION
        У каждого события Windows есть «скрытые» именованные поля. В Message они склеены в текст
        на языке системы, а через XML доступны по именам — это надёжнее, чем парсить текст.
    #>
    param([Parameter(Mandatory, ValueFromPipeline)]$Event)
    process {
        $x = [xml]$Event.ToXml()
        $d = @{}
        # local-name() — чтобы не возиться с пространствами имён XML
        foreach ($n in $x.SelectNodes("//*[local-name()='EventData']/*[local-name()='Data']")) {
            $name = $n.GetAttribute('Name'); if ($name) { $d[$name] = $n.InnerText }
        }
        foreach ($n in $x.SelectNodes("//*[local-name()='UserData']/*/*")) { $d[$n.LocalName] = $n.InnerText }
        $d
    }
}

function Get-WinEventSafe {
    <#
    .SYNOPSIS  Get-WinEvent, который не падает: «нет событий» → пустой результат, «нет доступа»/«нет журнала» → предупреждение.
    #>
    param([Parameter(Mandatory)][hashtable]$Filter, [int]$MaxEvents = 0, [string]$ComputerName)
    $p = @{ FilterHashtable = $Filter; ErrorAction = 'Stop' }
    if ($MaxEvents) { $p.MaxEvents = $MaxEvents }
    if ($ComputerName) { $p.ComputerName = $ComputerName }
    try { @(Get-WinEvent @p) }
    catch {
        $id = $_.FullyQualifiedErrorId
        if ($id -match 'NoMatchingEventsFound') { return @() }
        if ($id -match 'UnauthorizedAccess' -or $_.Exception -is [UnauthorizedAccessException]) {
            Write-Status SKIP "Журнал $($Filter.LogName): нет доступа — запусти от администратора"
        } elseif ($_.Exception.Message -match 'не найден|not found|There is not an event log') {
            Write-Status SKIP "Журнал $($Filter.LogName) отсутствует или выключен"
        } else {
            Write-Status WARN "Журнал $($Filter.LogName): $($_.Exception.Message)"
        }
        @()
    }
}

Export-ModuleMember -Function *
