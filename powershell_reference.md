# PowerShell для сисадмина — наш справочник

Всё, что мы написали, в одном месте: что делает каждый скрипт, для чего, и
какие команды в нём. Для повторения и использования.

---

## 📂 Структура проекта

```
LearnPowerShell/
├── 01_pipeline/     — конвейер и объекты (= Java Streams)
├── 02_system/       — система (диск, память, службы)
├── 03_security/     — охота на угрозы (blue-team)
├── 04_maintenance/  — обслуживание (чистка, бэкап)
└── 05_network/      — сеть (ping, порты, IP)
```

---

## 🔑 Главные концепции PowerShell

### Pipeline (конвейер) = Java Streams
```powershell
Get-Process | Where-Object {...} | Sort-Object ... | Select-Object ...
```
| PowerShell | Java Stream |
|---|---|
| `Where-Object { $_.X -gt 5 }` | `.filter(p -> p.x > 5)` |
| `Sort-Object X` | `.sorted()` |
| `Select-Object -First 5` | `.limit(5)` |
| `ForEach-Object {...}` | `.forEach(...)` |
| `$_` | лямбда-параметр |
| `Measure-Object -Sum` | `.sum()` |
| `Group-Object` | `.groupingBy()` |

### Операторы сравнения
`-eq` равно · `-ne` не равно · `-gt` больше · `-lt` меньше · `-ge` ≥ · `-le` ≤
`-and` И · `-or` ИЛИ · `-not` НЕ

### Массив vs Хеш-таблица
```powershell
$arr = @("a", "b", "c")          # массив (список)     = List
$map = @{ 22="SSH"; 80="HTTP" }  # хеш-таблица (мап)   = HashMap
```
- `@(...)` круглые → массив
- `@{...}` фигурные → мап (ключ=значение)

### Вычисляемое свойство (= .map())
```powershell
@{N="RAM_MB"; E={[math]::Round($_.WorkingSet/1MB,1)}}
```
Создаёт свою колонку с преобразованием. `N`=Name, `E`=Expression.

### Множители памяти
`1KB` `1MB` `1GB` `1TB` — PowerShell сам знает (1GB = 1024³ байт).

### Переменные
```powershell
$x = 5          # создаёшь сразу со значением (НЕ объявляешь заранее как в Java)
"Value: $x"     # подстановка через $  (НЕ {x} как в Python f-строках!)
```

---

## 📘 Модуль 01 — Pipeline

**Для чего:** научиться работать с объектами через конвейер (ядро PowerShell).

### 01_members.ps1 — осмотреть объект
```powershell
Get-Process | Get-Member
```
Показывает все свойства и методы объекта (как «поля класса»).

### 02_top_memory.ps1 — топ-5 процессов по памяти
```powershell
Get-Process | Sort-Object WorkingSet -Descending |
    Select-Object -First 5 Name,
        @{N="RAM_MB"; E={[math]::Round($_.WorkingSet/1MB,1)}}
```

### 03_filter.ps1 — фильтр (процессы >200MB)
```powershell
Get-Process | Where-Object { $_.WorkingSet -gt 200MB } |
    Select-Object Name, @{N="RAM_MB"; E={[math]::Round($_.WorkingSet/1MB,0)}}
```

### 04_count.ps1 — посчитать запущенные службы
```powershell
$running = (Get-Service | Where-Object { $_.Status -eq "Running" }).Count
Write-Host "Running services: $running"
```

---

## 📗 Модуль 02 — System

**Для чего:** смотреть состояние системы (диск, память, службы) — ежедневная работа.

### 01_disk.ps1 — место на диске (в ГБ)
```powershell
Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" |
    Select-Object DeviceID,
        @{N="Size_GB"; E={[math]::Round($_.Size/1GB,1)}},
        @{N="Free_GB"; E={[math]::Round($_.FreeSpace/1GB,1)}}
```

### 02_services.ps1 — авто-службы, которые остановлены (проблема!)
```powershell
Get-Service | Where-Object {
    $_.StartType -eq "Automatic" -and $_.Status -eq "Stopped"
} | Select-Object Name, DisplayName
```

### 03_uptime.ps1 — аптайм (сколько работает без перезагрузки)
```powershell
$boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
$uptime = (Get-Date) - $boot
Write-Host "Uptime: $($uptime.Days)d $($uptime.Hours)h $($uptime.Minutes)m"
```

---

## 📙 Модуль 03 — Security (blue-team)

**Для чего:** находить подозрительное — где прячутся вирусы (автозапуск, задачи, сеть).
Всё только ЧТЕНИЕ. Малварь ищут в точках закрепления (где она «выживает»).

### 01_processes.ps1 — процессы не из системных папок
```powershell
Get-Process | Where-Object {
    $_.Path -and $_.Path -notlike "*\System32\*" -and
    $_.Path -notlike "*\Program Files*" -and $_.Path -notlike "*\WindowsApps\*"
} | Select-Object Name, Path | Sort-Object Name
```
🚩 Ищем пути в AppData/Temp.

### 02_autorun.ps1 — автозапуск (реестр Run)
```powershell
$keys = @(
    "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run",
    "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
)
foreach ($key in $keys) {
    Write-Host "`n[$key]"
    (Get-ItemProperty $key).PSObject.Properties |
        Where-Object { $_.Name -notlike "PS*" } |
        ForEach-Object { Write-Host "  $($_.Name) = $($_.Value)" }
}
```

### 03_tasks.ps1 — задачи планировщика (не от Microsoft)
```powershell
Get-ScheduledTask |
    Where-Object { $_.State -eq "Ready" -and $_.TaskPath -notlike "\Microsoft\*" } |
    Select-Object TaskName, TaskPath
```

### 04_connections.ps1 — куда стучатся процессы (внешние соединения)
```powershell
Get-NetTCPConnection -State Established |
    Where-Object { $_.RemoteAddress -notlike "127.*" -and $_.RemoteAddress -notlike "::*" } |
    Select-Object RemoteAddress, RemotePort,
        @{N="Process"; E={ (Get-Process -Id $_.OwningProcess).Name }} |
    Sort-Object Process
```

### 05_logins.ps1 — неудачные входы за неделю (брутфорс?)
```powershell
$week = (Get-Date).AddDays(-7)
$failed = Get-WinEvent -FilterHashtable @{ LogName='Security'; Id=4625; StartTime=$week } -ErrorAction SilentlyContinue
Write-Host "Failed logins (7 days): $($failed.Count)"
```
Нужен админ. Событие 4625 = неудачный вход.

### 06_mylisten.ps1 — что слушает мой комп (открытые порты)
```powershell
Get-NetTCPConnection -State Listen |
    Select-Object LocalAddress, LocalPort,
        @{N="Process"; E={ (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).Name }} |
    Sort-Object LocalPort
```

**Важные Event ID:** 4625 неудачный вход · 4624 успешный · 4720 создан юзер ·
1102 очистка лога (🚩) · 41/6008 неожиданное выключение.

---

## 🧹 Модуль 04 — Maintenance

**Для чего:** обслуживание — чистка, бэкапы. Тут есть ДЕЙСТВИЯ (не только чтение).

### 01_bigfiles.ps1 — найти большие файлы
```powershell
Get-ChildItem "$env:USERPROFILE\Downloads" -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Length -gt 100MB } |
    Sort-Object Length -Descending |
    Select-Object FullName, @{N="Size_MB"; E={[math]::Round($_.Length/1MB,0)}}
```

### ClearTemp.ps1 — чистка Temp (ОСВОБОДИЛ 536 MB!)
```powershell
$folders = @($env:TEMP, "C:\Windows\Temp")
$totalFreed = 0
foreach ($folder in $folders) {
    if (-not (Test-Path $folder)) { continue }
    $before = (Get-ChildItem $folder -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    Get-ChildItem $folder -Recurse -Force -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue   # -WhatIf для теста!
    $after = (Get-ChildItem $folder -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    $freed = ($before - $after) / 1MB
    $totalFreed += $freed
    Write-Host ("{0} -> freed {1:N1} MB" -f $folder, $freed)
}
Write-Host ("Total freed: {0:N1} MB" -f $totalFreed)
```
⚠️ Перед реальным удалением — `-WhatIf` (пробный прогон).

### backup.ps1 — бэкап папки с датой
```powershell
$date = Get-Date -Format "yyyy-MM-dd"
$source = "C:\Users\taras\PycharmProjects\LearnPowerShell"
$dest = "C:\Users\taras\Backups\learnps_$date.zip"
New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null
Compress-Archive -Path $source -DestinationPath $dest -Force
Write-Host "Backup done: $dest"
```

### oldfiles.ps1 — файлы старше 30 дней
```powershell
$cutoff = (Get-Date).AddDays(-30)
$old = Get-ChildItem "$env:USERPROFILE\Downloads" -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt $cutoff }
if ($old) { $old | Select-Object Name, LastWriteTime, @{N="MB";E={[math]::Round($_.Length/1MB,1)}} }
else { Write-Host "No old files found" }
```

---

## 🌐 Модуль 05 — Network

**Для чего:** проверка сети — доступность, порты, IP. Твоя тема (сети).

### 01_ping.ps1 — проверить хосты
```powershell
$hosts = @("8.8.8.8", "1.1.1.1", "google.com")
foreach ($h in $hosts) {
    if (Test-Connection -ComputerName $h -Count 1 -Quiet) { Write-Host "$h - UP" -ForegroundColor Green }
    else { Write-Host "$h - DOWN" -ForegroundColor Red }
}
```

### 02_portscan.ps1 — сканер портов (ТОЛЬКО своё!)
```powershell
$target = "10.10.10.1"
$ports = @{ 22="SSH"; 53="DNS"; 80="HTTP"; 443="HTTPS"; 3389="RDP"; 8291="WinBox" }
foreach ($port in $ports.Keys | Sort-Object) {
    $r = Test-NetConnection -ComputerName $target -Port $port -WarningAction SilentlyContinue
    $status = if ($r.TcpTestSucceeded) { "OPEN" } else { "closed" }
    Write-Host "$target : $port ($($ports[$port])) - $status"
}
```
⚠️ Сканировать можно ТОЛЬКО свои хосты (чужое = незаконно).

### 03_myip.ps1 — мой IP + страна (API)
```powershell
$info = Invoke-RestMethod "http://ip-api.com/json/"
Write-Host "IP: $($info.query), Country: $($info.country), ISP: $($info.isp)"
```

### 04_subnet.ps1 — живые хосты в подсети (ping-sweep)
```powershell
$subnet = "192.168.56"
1..254 | ForEach-Object {
    $ip = "$subnet.$_"
    if (Test-Connection -ComputerName $ip -Count 1 -Quiet) { Write-Host "$ip - ALIVE" -ForegroundColor Green }
}
```

**Порты:** 22 SSH · 80 HTTP · 443 HTTPS · 53 DNS · 3389 RDP · 3306 MySQL ·
5432 PostgreSQL · 8291 WinBox · 9090 Prometheus · 3000 Grafana · 9116 snmp_exporter.

---

## 🛠️ Полезные приёмы

### Проверка прав админа
```powershell
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
```

### Обработка ошибок
```powershell
try { ... } catch { Write-Host "Error: $($_.Exception.Message)" }
# или мягко:
Get-... -ErrorAction SilentlyContinue
```
`-WhatIf` — пробный прогон (показать, не делая) для опасных операций.

### Функция (переиспользуемая логика)
```powershell
function Format-Bytes($bytes) {
    if     ($bytes -ge 1GB) { "{0:N2} GB" -f ($bytes/1GB) }
    elseif ($bytes -ge 1MB) { "{0:N1} MB" -f ($bytes/1MB) }
    elseif ($bytes -ge 1KB) { "{0:N0} KB" -f ($bytes/1KB) }
    else                    { "$bytes B" }
}
```

### Автоматизация — задача в планировщике (= cron)
```powershell
$action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File C:\Users\Scripts\ClearTemp.ps1"
$trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday -At 8:30
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable
Register-ScheduledTask -TaskName "WeeklyTempCleanup" -Action $action -Trigger $trigger -Settings $settings -RunLevel Highest

# проверить:
Get-ScheduledTaskInfo -TaskName "WeeklyTempCleanup"   # NextRunTime, LastTaskResult
```

### Вывод объектов
```powershell
$obj                    # просто вывод → PowerShell сам форматирует (таблица)
$obj | Format-Table     # явно таблицей
$obj | Format-List *    # всё списком
Write-Host "text"       # ТОЛЬКО для текста (объекты не стрингифицируй!)
```

### Экспорт
```powershell
... | Export-Csv "out.csv" -NoTypeInformation   # в CSV (откроешь в Excel)
... | ConvertTo-Html | Out-File "report.html"    # в HTML
... | ConvertTo-Json                             # в JSON (для Python!)
```

---

## ✅ Что ты умеешь после этого

- **Pipeline** (Where/Sort/Select/ForEach) = Java Streams
- **Система**: диск, память, службы, аптайм
- **Безопасность**: процессы, автозапуск, задачи, сеть, логи (blue-team)
- **Обслуживание**: чистка Temp, бэкапы, поиск больших/старых файлов
- **Сеть**: ping, порты, IP-геолокация
- **Автоматизация**: скрипт → планировщик → работает сам
- **Приёмы**: функции, обработка ошибок, проверка прав, экспорт

Реальный набор сисадмина. 🎯
