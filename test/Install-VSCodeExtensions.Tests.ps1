BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

    # Fake code.cmd and code-insiders.cmd: they log their arguments, list the extensions
    # of <command>.installed, and fail to install an extension when fail-<spec> exists
    $bin = Join-Path $TestDrive 'bin'
    New-Item -ItemType Directory -Path $bin | Out-Null
    foreach ($command in 'code', 'code-insiders') {
        $cmd = @(
            '@echo off'
            "echo %*>>`"%~dp0$command.log`""
            "if `"%~1`"==`"--list-extensions`" if exist `"%~dp0$command.installed`" type `"%~dp0$command.installed`""
            'if "%~1"=="--install-extension" if exist "%~dp0fail-%~2" exit /b 1'
            'exit /b 0'
        ) -join "`r`n"
        [IO.File]::WriteAllText((Join-Path $bin "$command.cmd"), $cmd + "`r`n", [Text.Encoding]::ASCII)
    }

    $data = Join-Path $TestDrive 'data'
    New-Item -ItemType Directory -Path $data | Out-Null
    [IO.File]::WriteAllText((Join-Path $data 'vscode-extensions.txt'),
        "# comment`n`nms-python.python@2026.14.0`nGolang.Go@0.58.0`n")
    [IO.File]::WriteAllText((Join-Path $data 'vscode-insiders-extensions.txt'),
        "anthropic.claude-code@2.1.353`nms-vscode.powershell@2026.1.2`n")

    # LOCALAPPDATA points to an empty folder: the script cannot fall back on a real
    # installation found there
    $environment = @{
        Path         = "$bin;$env:Path"
        LOCALAPPDATA = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'LocalAppData')).FullName
    }

    function Get-Install([string]$Command) {
        $log = Join-Path $bin "$Command.log"
        if (-not (Test-Path -LiteralPath $log)) { return @() }
        return @(Get-Content -LiteralPath $log | Where-Object { $_ -like '--install-extension *' } |
            ForEach-Object { $_.Substring('--install-extension '.Length).Trim() })
    }

    function Invoke-Install([string]$Exe, [string]$Arguments = '') {
        return Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Install-VSCodeExtensions.ps1' -Environment $environment `
            -Arguments "-DataPath $(ConvertTo-PSLiteral $data) $Arguments"
    }
}

Describe 'Install-VSCodeExtensions.ps1 under <HostName>' -ForEach $hosts {
    BeforeEach {
        Get-ChildItem -LiteralPath $bin -Exclude *.cmd | Remove-Item -Force
    }

    It 'installs the missing extensions of both editions, at their latest version' {
        # Already installed, with another case and version
        Set-Content -LiteralPath (Join-Path $bin 'code.installed') -Value 'golang.go@0.50.0'

        $result = Invoke-Install $Exe

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Install 'code' | Should -Be @('ms-python.python')
        Get-Install 'code-insiders' | Should -Be @('anthropic.claude-code', 'ms-vscode.powershell')
        $result.Text | Should -Match 'Installed: 3   Already present: 1   Failed: 0'
    }

    It 'installs the recorded versions with -ExactVersion' {
        $result = Invoke-Install $Exe '-ExactVersion -Edition Stable'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Install 'code' | Should -Be @('ms-python.python@2026.14.0', 'Golang.Go@0.58.0')
        Get-Install 'code-insiders' | Should -BeNullOrEmpty
    }

    It 'installs only the matching extensions with -Id' {
        $result = Invoke-Install $Exe "-Id 'ms-*'"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Install 'code' | Should -Be @('ms-python.python')
        Get-Install 'code-insiders' | Should -Be @('ms-vscode.powershell')
    }

    It 'goes on after a failed installation, then exits with 1' {
        Set-Content -LiteralPath (Join-Path $bin 'fail-anthropic.claude-code') -Value ''

        $result = Invoke-Install $Exe '-Edition Insiders'

        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'Failed to install anthropic.claude-code in VS Code Insiders'
        Get-Install 'code-insiders' | Should -Be @('anthropic.claude-code', 'ms-vscode.powershell')
    }

    It 'installs nothing with -WhatIf' {
        $result = Invoke-Install $Exe '-WhatIf'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Install 'code' | Should -BeNullOrEmpty
        Get-Install 'code-insiders' | Should -BeNullOrEmpty
    }
}

Describe 'Install-VSCodeExtensions.ps1 without VS Code' {
    It 'skips an edition that is not installed, with a warning' {
        if (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Microsoft VS Code\bin\code.cmd')) {
            Set-ItResult -Skipped -Because 'VS Code is installed for all users on this machine'
            return
        }
        # A PATH without the fake code.cmd
        $empty = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'empty-bin') -Force
        $noCode = @{ Path = "$($empty.FullName);$env:SystemRoot\System32"; LOCALAPPDATA = $environment.LOCALAPPDATA }

        $result = Invoke-RepositoryScript -Path 'scripts\Install-VSCodeExtensions.ps1' -Environment $noCode `
            -Arguments "-DataPath $(ConvertTo-PSLiteral $data) -Edition Stable"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'VS Code is not installed'
    }
}
