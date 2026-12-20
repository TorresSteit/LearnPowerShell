<#
.SYNOPSIS
    Диагностика интернета по цепочке: шлюз (роутер) → интернет (8.8.8.8, 1.1.1.1) → DNS → сайт.
    С задержкой, потерями и готовым выводом «где сломалось».

.DESCRIPTION
    Логика: если не пингуется шлюз — проблема в локальной сети (кабель, Wi-Fi, MikroTik);
    шлюз есть, а 8.8.8.8 нет — нет интернета (Starlink/провайдер);
    IP пингуются, а имена нет — сломан DNS.
    Шлюз определяется автоматически.

.PARAMETER Extra
    Дополнительные адреса для проверки (сервер, iDRAC, принтер…).

.PARAMETER Count
    Сколько пакетов на каждый адрес (для подсчёта потерь).

.EXAMPLE
    .\05_network\01_ping.ps1
.EXAMPLE
    .\05_network\01_ping.ps1 -Extra 10.10.10.20, webehosscom -Count 10

.NOTES
    ЗАПУСК (скопируй и вставь в PowerShell):
        cd C:\Users\taras\PycharmProjects\LearnPowerShell
        .\05_network\01_ping.ps1
        .\05_network\01_ping.ps1 -Extra 10.10.10.20 -Count 10

    Права админа: не нужны.
    Маршрут до сайта:  tracert google.com      Сброс DNS-кэша:  Clear-DnsClientCache
#>
# ═══════════════════════════════════════════════════════════════════════════
# ═══ КАК ПОНЯТЬ РЕЗУЛЬТАТ: что норма, что опасно ═══════════════════════════
# КАКАЯ ЗАДЕРЖКА — НОРМА
#   До роутера (шлюза) по кабелю  < 1–2 мс; по Wi-Fi < 5–10 мс
#   До 8.8.8.8 через оптику        10–30 мс
#   Через Starlink                 25–60 мс, бывают скачки до 100+ мс — особенность спутника
#   Через мобильный интернет       30–80 мс
#   ПОТЕРИ: 0% — норма. 1–5% — Wi-Fi/кабель/спутник шалят. 10%+ — проблема, звонки будут рваться.
# ═══════════════════════════════════════════════════════════════════════════
param(
    [string[]]$Extra = @(),
    [int]$Count = 4
)
Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force

# Шлюз по умолчанию = маршрут 0.0.0.0/0 с наименьшей метрикой
$gw = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
    Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1 -ExpandProperty NextHop
$dns = (Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object ServerAddresses | Select-Object -First 1).ServerAddresses -join ', '

Write-Banner 'PING' "Шлюз: $gw  ·  DNS: $dns"

function Test-Target($label, $address) {
    $ping = New-Object Net.NetworkInformation.Ping
    $ok = 0; $times = @()
    for ($i = 0; $i -lt $Count; $i++) {
        try {
            $r = $ping.Send($address, 1000)                     # таймаут 1 с
            if ($r.Status -eq 'Success') { $ok++; $times += $r.RoundtripTime }
        } catch { }                                              # имя не разрешилось — тоже «нет ответа»
    }
    $loss = [math]::Round(($Count - $ok) / $Count * 100)
    $avg = if ($times) { [math]::Round(($times | Measure-Object -Average).Average) } else { $null }
    $st = if ($ok -eq 0) { 'FAIL' } elseif ($loss -gt 0 -or $avg -gt 150) { 'WARN' } else { 'OK' }
    $txt = if ($ok) { "{0,4} мс, потери {1}%" -f $avg, $loss } else { 'нет ответа' }
    Write-Status $st ('{0,-22} {1,-18} {2}' -f $label, $address, $txt)
    return ($ok -gt 0)
}

Write-Host ''
$r = [ordered]@{}
if ($gw) { $r.Gateway = Test-Target 'Шлюз (роутер)' $gw } else { Write-Status FAIL 'Шлюз не найден — нет сетевого подключения'; $r.Gateway = $false }
$r.Google    = Test-Target 'Интернет (Google DNS)' '8.8.8.8'
$r.Cloudfl   = Test-Target 'Интернет (Cloudflare)' '1.1.1.1'
$r.Name      = Test-Target 'DNS + сайт' 'google.com'
foreach ($e in $Extra) { Test-Target 'Доп. адрес' $e | Out-Null }

# ── Вывод: где сломалось ────────────────────────────────────────────────────
Write-Host ''
$internet = $r.Google -or $r.Cloudfl
if (-not $r.Gateway)        { Write-Host '  ➜ Нет связи с роутером: кабель / Wi-Fi / MikroTik / сетевая карта.' -ForegroundColor Red }
elseif (-not $internet)     { Write-Host '  ➜ Локальная сеть в порядке, но нет интернета: Starlink / провайдер. Проверь индикацию модема.' -ForegroundColor Red }
elseif (-not $r.Name)       { Write-Host '  ➜ Интернет есть, но не работают имена: DNS. Попробуй Clear-DnsClientCache или DNS 1.1.1.1.' -ForegroundColor Yellow }
else                        { Write-Host '  ✔ Всё работает: роутер, интернет и DNS.' -ForegroundColor Green }
