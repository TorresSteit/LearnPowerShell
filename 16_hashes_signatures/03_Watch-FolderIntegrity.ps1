<#
.SYNOPSIS
    Контроль целостности папки: сохранить «слепок» (хэши всех файлов), а потом сравнить —
    какие файлы ИЗМЕНЕНЫ, ДОБАВЛЕНЫ, УДАЛЕНЫ.

.DESCRIPTION
    ИДЕЯ
      Хэш меняется при изменении хотя бы 1 байта. Значит, если сохранить хэши всех файлов сейчас
      (базовая линия, baseline), то позже можно точно узнать, что поменялось — даже если дату
      изменения файла подделали.

    ГДЕ ПРИМЕНЯТЬ
      • Папка со скриптами/конфигами сервера — никто не должен менять без тебя.
      • Сайт на nginx (/var/www — через общую папку или копию) — подмена страниц.
      • Папка с программой на ПК бухгалтерии — после «странного поведения».
      • Перед/после обновления — увидеть, что именно поменялось.
      Так работают серьёзные системы (Tripwire, Wazuh FIM) — это их упрощённая версия.

.PARAMETER Path
    Папка для контроля.

.PARAMETER Create
    Создать/пересоздать слепок.

.PARAMETER Compare
    Сравнить текущее состояние со слепком (по умолчанию).

.PARAMETER Exclude
    Маски файлов, которые не учитывать (логи, кэш).

.EXAMPLE
    .\16_hashes_signatures\03_Watch-FolderIntegrity.ps1 -Path C:\Scripts -Create
.EXAMPLE
    .\16_hashes_signatures\03_Watch-FolderIntegrity.ps1 -Path C:\Scripts

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\16_hashes_signatures\03_Watch-FolderIntegrity.ps1 -Path .\09_healthcheck -Create     # сделать слепок
        .\16_hashes_signatures\03_Watch-FolderIntegrity.ps1 -Path .\09_healthcheck             # проверить позже

    Права админа: не нужны (нужен доступ на чтение к папке).
    Слепки хранятся в reports\integrity\ — их тоже стоит беречь (иначе злоумышленник обновит и слепок).
#>
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ ═════════════════════════════════════════════════════
#   ИЗМЕНЁН   — содержимое файла другое. Если ты его не трогал и не было обновления — разбираться.
#   ДОБАВЛЕН  — новый файл. Новый .exe/.dll/.ps1 в папке программы или скриптов — ⚠ подозрительно.
#   УДАЛЁН    — файла больше нет.
#   Без изменений — папка в том же состоянии, что при создании слепка.
#   Нормальные изменения: логи, кэш, временные файлы — исключай их через -Exclude '*.log','*.tmp'.
# ═══════════════════════════════════════════════════════════════════════════════
[CmdletBinding(DefaultParameterSetName = 'Compare')]
param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(ParameterSetName = 'Create')][switch]$Create,
    [Parameter(ParameterSetName = 'Compare')][switch]$Compare,
    [string[]]$Exclude = @('*.log', '*.tmp', 'Thumbs.db', 'desktop.ini')
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

$root = (Resolve-Path -LiteralPath $Path).Path.TrimEnd('\')
# Имя файла слепка из пути папки: C:\Scripts → C__Scripts.json
$baselineFile = Join-Path (Get-ReportDir 'integrity') (($root -replace '[:\\/ ]', '_') + '.json')

function Get-Snapshot {
    $result = @{}
    Get-ChildItem -LiteralPath $root -File -Recurse -Force -ErrorAction SilentlyContinue | Where-Object {
        $n = $_.Name; -not ($Exclude | Where-Object { $n -like $_ })
    } | ForEach-Object {
        $rel = $_.FullName.Substring($root.Length + 1)          # путь относительно корня — чтобы слепок не зависел от буквы диска
        $h = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
        if ($h) { $result[$rel] = @{ Hash = $h; Size = $_.Length; Modified = $_.LastWriteTime.ToString('s') } }
    }
    $result
}

if ($Create) {
    Write-Banner 'INTEGRITY · СЛЕПОК' $root
    $snap = Get-Snapshot
    [pscustomobject]@{ Root = $root; Created = (Get-Date).ToString('s'); By = "$env:USERDOMAIN\$env:USERNAME"; Files = $snap } |
        ConvertTo-Json -Depth 5 | Out-File $baselineFile -Encoding utf8
    Write-Status OK "Слепок: $($snap.Count) файлов"
    Write-Status INFO "Сохранён: $baselineFile"
    Write-Host "`n  Проверить позже:  .\16_hashes_signatures\03_Watch-FolderIntegrity.ps1 -Path `"$root`"" -ForegroundColor DarkGray
    return
}

# ── Сравнение ───────────────────────────────────────────────────────────────
Write-Banner 'INTEGRITY · ПРОВЕРКА' $root
if (-not (Test-Path $baselineFile)) { Write-Status FAIL "Слепка нет. Сначала: -Create"; return }
$base = Get-Content $baselineFile -Raw -Encoding UTF8 | ConvertFrom-Json
Write-Status INFO "Слепок от $($base.Created) ($($base.By))"

$old = @{}; foreach ($p in $base.Files.PSObject.Properties) { $old[$p.Name] = $p.Value }
$new = Get-Snapshot

$changed = @(); $added = @(); $removed = @()
foreach ($k in $new.Keys) {
    if (-not $old.ContainsKey($k)) { $added += $k }
    elseif ($old[$k].Hash -ne $new[$k].Hash) { $changed += $k }
}
foreach ($k in $old.Keys) { if (-not $new.ContainsKey($k)) { $removed += $k } }

$risky = '\.(exe|dll|ps1|psm1|bat|cmd|vbs|js|scr|sys|msi)$'
function Show-List($title, $list, $color, $icon) {
    if (-not $list) { return }
    Write-Section "$title · $($list.Count)"
    foreach ($f in ($list | Sort-Object)) {
        $c = if ($f -match $risky) { 'Red' } else { $color }
        Write-Host "  $icon $f" -ForegroundColor $c
    }
}
Show-List 'ИЗМЕНЕНЫ' $changed 'Yellow' '✎'
Show-List 'ДОБАВЛЕНЫ' $added 'Cyan' '+'
Show-List 'УДАЛЕНЫ' $removed 'Magenta' '−'

Write-Host ''
if (-not ($changed + $added + $removed)) { Write-Status OK "Без изменений: $($new.Count) файлов совпадают со слепком" }
else {
    Write-Status WARN ("Изменено {0} · добавлено {1} · удалено {2}" -f $changed.Count, $added.Count, $removed.Count)
    Write-Host '  Красным — исполняемые файлы и скрипты: их изменение важнее всего.' -ForegroundColor DarkGray
    Write-Host '  Если изменения ожидаемые — обнови слепок: добавь -Create' -ForegroundColor DarkGray
}
