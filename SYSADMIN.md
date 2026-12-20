# SysAdminKit: набор PowerShell-скриптов сисадмина

Всё запускается из одного меню:

```powershell
cd C:\Users\taras\PycharmProjects\LearnPowerShell
Set-ExecutionPolicy -Scope Process Bypass      # разрешить скрипты в этом окне
Get-ChildItem -Recurse -Filter *.ps*1 | Unblock-File   # один раз, если ругается «файл из интернета»
.\Start-Menu.ps1
```

Лучше запускать PowerShell **от администратора**: без прав часть проверок (BitLocker, журнал Security, SMART) будет помечена `SKIP`.

## Первая настройка

1. `copy config.example.psd1 config.psd1` и заполни: сайты, IP iDRAC, Telegram, разрешённых админов.
2. (по желанию) `copy computers.example.txt computers.txt` и впиши ПК для проверок по сети.
3. Telegram: создай бота у @BotFather, вставь токен и свой chat id, затем `.\14_automation\Invoke-DailyReport.ps1 -TestTelegram`.
4. Автозапуск каждое утро: `.\14_automation\Register-DailyReport.ps1` (от админа).

## Что есть

| Папка | Скрипт | Что делает | Меняет систему? |
|---|---|---|---|
| `_lib` | `SysAdminKit.psm1` | Общая библиотека: цветной вывод, HTML/CSV-отчёты, Telegram, удалённый запуск | — |
| `09_healthcheck` | `Invoke-HealthCheck.ps1` | Диски, RAM, CPU, аптайм, ожидание перезагрузки, обновления, службы, ошибки журнала, связь с доменом | нет |
| `10_security` | `Invoke-SecurityBaseline.ps1` | Defender, BitLocker, Secure Boot, брандмауэр, SMBv1, RDP/NLA, UAC, автовход, Гость, лишние админы | нет |
| | `Get-Persistence.ps1` | Автозапуск: реестр, папки, планировщик, службы, WMI, Winlogon + проверка подписи | нет |
| `11_ad` | `Get-ADAudit.ps1` | Мёртвые учётки, вечные пароли, старые ПК и ОС, привилегированные группы, AS-REP/Kerberoast, krbtgt, политика паролей | нет |
| | `Get-LockoutSource.ps1` | С какого ПК блокируют учётку (4740/4771/4625 на PDC) | только с `-Unlock` |
| | `Invoke-Offboarding.ps1` | Увольнение: бэкап → отключение → группы → OU + чек-лист Google/Bitwarden/VPN | **да**, с подтверждением, есть `-WhatIf` |
| | `Restore-Offboarding.ps1` | Откат увольнения по бэкапу | **да** |
| | `Invoke-Onboarding.ps1` | Новый сотрудник: логин, временный пароль, группы (можно скопировать у коллеги), чек-лист | **да**, есть `-WhatIf` |
| `15_users_groups` | `КАК_РАБОТАЕТ_WINDOWS.md` | Теория: SID, токен, UAC, NTFS, привилегии, AGDLP | — |
| | `01_Explain-SID.ps1` | Разбор SID, известные SID, перевод SID ↔ имя | нет |
| | `02_New-LocalUserAccount.ps1` | Создать локального пользователя | **да** |
| | `03_Manage-LocalGroup.ps1` | Группы: список, создать, добавить/убрать, удалить | **да** (кроме List/Show) |
| | `04_Get-FolderPermissions.ps1` | Права на папку по-русски + проблемы | нет |
| | `05_Grant-FolderPermission.ps1` | Выдать/забрать права группе (с бэкапом ACL) | **да** |
| | `06_Get-UserRights.ps1` | Кто может RDP, бэкап, отладку… опасные права подсвечены | нет |
| | `07_Lab-Practice.ps1` | Учебный стенд с пошаговым сценарием и очисткой | **да** (только lab-объекты) |
| `12_hardware` | `Get-DiskHealth.ps1` | Состояние, SMART, износ SSD, температура, ошибки, наработка | нет |
| | `Get-BatteryHealth.ps1` | Износ батареи ноутбука, циклы | нет |
| | `Get-IdracHealth.ps1` | Dell R760xs через Redfish: CPU, RAM, RAID-диски, БП, вентиляторы, температуры, SEL | нет |
| `13_certificates` | `Test-WebCertificate.ps1` | Срок/имя/цепочка HTTPS на ehoss.fr, ehoss.be… | нет |
| | `Get-ExpiringCertificates.ps1` | Истекающие сертификаты в хранилищах Windows | нет |
| | `Show-CertificateDetails.ps1` | Разбор любого сертификата: файл, хранилище, сайт + цепочка | нет |
| | `New-InternalCertificate.ps1` | Самоподписанный сертификат или свой корневой CA, экспорт .pfx/.cer | **да** |
| | `Request-DomainCertificate.ps1` | Найти AD CS, шаблоны, запросить сертификат | **да** (запрос) |
| | `Sign-MyScripts.ps1` | Подписать свои скрипты, доверие сертификату | **да** |
| `16_hashes_signatures` | `01_Get-FileHashInfo.ps1` | Хэш, подпись, VirusTotal, сравнение с ожидаемым, дубликаты | нет |
| | `02_Test-FileSignature.ps1` | Проверка подписи с цепочкой доверия | нет |
| | `03_Watch-FolderIntegrity.ps1` | Слепок хэшей папки и поиск изменений | нет |
| | `04_Find-UnsignedExecutables.ps1` | Неподписанные exe/скрипты в рискованных папках + VirusTotal API | нет |
| `17_eventlogs` | `01`–`11` | Лента безопасности, новые службы/задачи, RDP, PowerShell, USB, Defender, аудит, экспорт, сбои, обновления, загрузка | только `07 -Apply` |
| `14_automation` | `Invoke-DailyReport.ps1` | Все проверки → один HTML → сводка + файл в Telegram, лог, уборка старого | нет |
| | `Register-DailyReport.ps1` | Задача в Планировщике (будни 08:00) | создаёт задачу |
| `tools` | `Invoke-Lint.ps1` | PSScriptAnalyzer + тесты Pester | нет |

**Исправлены старые скрипты:** `02_system\02_services`, `03_security\02_autorun`, `04_connections`, `05_logins`, `04_maintenance\03_backup`, `05_network\02_portscan`, `04_subnet`, `07_logs\02_logins`, `04_log_cleared`.

## Как устроены новые скрипты (полезно для учёбы)

- **Единый объект результата** `New-CheckResult` (Computer, Category, Check, Status, Value, Details, Fix). Любой скрипт выдаёт такие объекты, поэтому вывод, HTML, CSV и Telegram у всех одинаковые.
- **Сбор и оценка разделены.** Блок `$collector` выполняется на проверяемом ПК (локально или через `Invoke-Command`) и возвращает сырые данные, а оценка OK/WARN/FAIL идёт уже у тебя. Пороги лежат в `config.psd1`.
- **Общие параметры:** `-ComputerName`, `-ListPath`, `-Credential`, `-Open` (открыть HTML), `-NoReport`, `-Quiet`, `-PassThru` (вернуть объекты в конвейер).
- **Опасные действия** через `SupportsShouldProcess`, поэтому работают `-WhatIf` и `-Confirm`.

Примеры:

```powershell
.\09_healthcheck\Invoke-HealthCheck.ps1 -ListPath .\computers.txt -Credential (Get-Credential) -Open
.\10_security\Invoke-SecurityBaseline.ps1 -PassThru | Where-Object Status -eq 'FAIL'
.\11_ad\Invoke-Offboarding.ps1 -Identity ivanov -WhatIf
.\13_certificates\Test-WebCertificate.ps1 -HostName ehoss.fr, ehoss.be
```

## Удалённые проверки

На целевом ПК должен работать WinRM (`Enable-PSRemoting -Force` от админа; в домене удобнее включить через GPO).
Отчёты складываются в `reports\<тип>\`, и в git они не попадают.
