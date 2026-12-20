# ─────────────────────────────────────────────────────────────────────────────
#  Настройки SysAdminKit.
#  Скопируй этот файл в config.psd1 и впиши свои значения.
#  config.psd1 НЕ коммить в git (там токен Telegram) — он уже в .gitignore.
# ─────────────────────────────────────────────────────────────────────────────
@{
    HealthCheck = @{
        DiskWarnPct    = 15      # меньше 15% свободно → WARN
        DiskFailPct    = 5       # меньше 5% → FAIL
        RamWarnPct     = 90
        CpuWarnPct     = 90
        UptimeWarnDays = 30
        UpdateWarnDays = 35
        UpdateFailDays = 60
        ErrorsWarn     = 10      # ошибок в журнале System за сутки
        # IgnoreServices = @('gupdate', 'MyVendorUpdater*')   # службы Auto, которые нормально стоят
    }

    Security = @{
        # Кто МОЖЕТ быть в локальных Администраторах (имя без домена, * — шаблон)
        AllowedAdmins = @('Administrator', 'Администратор', 'Domain Admins', 'Администраторы домена', 'adm-*')
        DefenderSignatureMaxDays = 3
        VirusTotalApiKey = ''    # бесплатный ключ с virustotal.com (профиль → API Key); отправляются только хэши
    }

    AD = @{
        DisabledOU = ''          # например 'OU=Disabled,OU=EHOSS,DC=ehoss,DC=local'
    }

    Certificates = @{
        Hosts = @('ehoss.fr', 'ehoss.be')
    }

    Hardware = @{
        IdracHost = ''           # IP iDRAC сервера Dell R760xs, например '10.10.10.20'
    }

    Telegram = @{
        Enabled = $false
        Token   = ''             # от @BotFather
        ChatId  = ''             # свой id или id группы (с минусом)
        OnlyOnProblems = $false  # $true — слать только при WARN/FAIL
    }

    DailyReport = @{
        Checks       = @('HealthCheck', 'Security', 'Disks', 'WebCerts', 'CertStore')   # + 'Idrac'
        UseComputerList = $false # $true — проверять все ПК из computers.txt, $false — только этот
        KeepDays     = 30        # сколько дней хранить отчёты и логи
    }
}
