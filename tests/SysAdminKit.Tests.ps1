# Тесты общей библиотеки (Pester 5). Запуск: Invoke-Pester .\tests
BeforeAll {
    Import-Module "$PSScriptRoot\..\_lib\SysAdminKit.psm1" -Force
}

Describe 'Format-Bytes' {
    It 'форматирует <Bytes> как <Expected>' -TestCases @(
        @{ Bytes = 512;              Expected = '512 B' }
        @{ Bytes = 2048;             Expected = '2 KB' }
        @{ Bytes = 5MB;              Expected = '5 MB' }
        @{ Bytes = 1.5GB;            Expected = ('{0:N1} GB' -f 1.5) }
    ) {
        Format-Bytes $Bytes | Should -Be $Expected
    }
}

Describe 'New-CheckResult' {
    It 'создаёт объект с нужными полями' {
        $r = New-CheckResult -Category 'Диски' -Check 'C:' -Status WARN -Value '9%'
        $r.Status   | Should -Be 'WARN'
        $r.Computer | Should -Be $env:COMPUTERNAME
        $r.PSObject.Properties.Name | Should -Contain 'Fix'
    }
    It 'не принимает неизвестный статус' {
        { New-CheckResult -Category 'x' -Check 'y' -Status 'BAD' } | Should -Throw
    }
}

Describe 'Get-StatusCounts' {
    It 'считает статусы' {
        $list = @(
            New-CheckResult -Category a -Check 1 -Status OK
            New-CheckResult -Category a -Check 2 -Status OK
            New-CheckResult -Category a -Check 3 -Status FAIL
        )
        $c = Get-StatusCounts $list
        $c.OK   | Should -Be 2
        $c.FAIL | Should -Be 1
        $c.WARN | Should -Be 0
    }
}

Describe 'ConvertTo-HtmlReport' {
    It 'экранирует HTML и содержит карточки' {
        $r = New-CheckResult -Category 'Тест' -Check '<script>' -Status FAIL -Value 'x'
        $html = ConvertTo-HtmlReport -Results @($r) -Title 'T'
        $html | Should -Match '&lt;script&gt;'
        $html | Should -Not -Match '<script>'
        $html | Should -Match 'class="card"'
    }
}

Describe 'Format-TelegramSummary' {
    It 'показывает зелёный статус без проблем' {
        $t = Format-TelegramSummary -Results @(New-CheckResult -Category a -Check b -Status OK) -Title 'X'
        $t | Should -Match '🟢'
        $t | Should -Match 'Проблем не найдено'
    }
    It 'показывает красный при FAIL' {
        $t = Format-TelegramSummary -Results @(New-CheckResult -Category a -Check b -Status FAIL -Value v) -Title 'X'
        $t | Should -Match '🔴'
    }
}
