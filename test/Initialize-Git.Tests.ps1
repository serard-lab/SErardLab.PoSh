BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

    # Reads a value from a Git config file, as UTF-8 (git writes UTF-8)
    function Get-ConfigValue([string]$File, [string]$Section, [string]$Key) {
        $text = [IO.File]::ReadAllText($File, [Text.Encoding]::UTF8)
        $match = [regex]::Match($text, "(?ms)^\[$Section\][^\[]*?^\s*$Key\s*=\s*(.+?)\s*$")
        if ($match.Success) { return $match.Groups[1].Value }
        return $null
    }
}

Describe 'Initialize-Git.ps1 under <HostName>' -ForEach $hosts {
    BeforeEach {
        # GIT_CONFIG_GLOBAL redirects "git config --global" to a test file
        $config = Join-Path $TestDrive "gitconfig-$([guid]::NewGuid().ToString('N'))"
        $environment = @{ GIT_CONFIG_GLOBAL = $config; GIT_CONFIG_NOSYSTEM = '1' }
    }

    It 'sets the default identity, accented name included, and SHA-256 for new repositories' {
        # The name as PowerShell 7 reads it from the UTF-8 BOM file
        $expectedName = Get-ScriptParameterDefault -Path 'scripts\Initialize-Git.ps1' -Name 'UserName'
        $expectedEmail = Get-ScriptParameterDefault -Path 'scripts\Initialize-Git.ps1' -Name 'UserEmail'

        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Initialize-Git.ps1' -Environment $environment

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-ConfigValue $config 'user' 'name' | Should -BeExactly $expectedName
        Get-ConfigValue $config 'user' 'email' | Should -BeExactly $expectedEmail
        Get-ConfigValue $config 'init' 'defaultObjectFormat' | Should -Be 'sha256'
    }

    It 'sets another identity given as parameters' {
        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Initialize-Git.ps1' -Environment $environment `
            -Arguments "-UserName 'Test User' -UserEmail 'test@example.com'"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-ConfigValue $config 'user' 'name' | Should -BeExactly 'Test User'
        Get-ConfigValue $config 'user' 'email' | Should -BeExactly 'test@example.com'
    }
}

Describe 'Initialize-Git.ps1 encoding' {
    It 'is saved as UTF-8 with BOM, so that Windows PowerShell 5.1 reads the accented name' {
        $bytes = [IO.File]::ReadAllBytes((Join-Path (Get-RepositoryRoot) 'scripts\Initialize-Git.ps1'))
        $bytes[0..2] | Should -Be @(0xEF, 0xBB, 0xBF)
    }
}
