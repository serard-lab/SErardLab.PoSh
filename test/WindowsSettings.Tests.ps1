# Enable-WindowsLongPaths, Enable-WindowsPerformanceMode, Enable-WindowsHibernation and
# Fix-WindowsDefender: each script is a thin wrapper around its module in scripts\lib.
# The modules are tested with the system commands mocked; the 'System' tests apply the
# settings for real, on a GitHub Actions runner only.

BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $wrappers = @(
        @{ Name = 'Enable-WindowsLongPaths' }
        @{ Name = 'Enable-WindowsPerformanceMode' }
        @{ Name = 'Enable-WindowsHibernation' }
        @{ Name = 'Fix-WindowsDefender' }
    )
    $hasDefender = [bool](Get-Command Add-MpPreference -ErrorAction SilentlyContinue)
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $lib = Join-Path (Get-RepositoryRoot) 'scripts\lib'
}

Describe '<Name>.ps1' -ForEach $wrappers {
    It 'requires PowerShell 7.7, and shows what it would do with -WhatIf' {
        $result = Invoke-RepositoryScript -Path "scripts\$Name.ps1" -Arguments '-WhatIf'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'What if:'
        Get-Content -LiteralPath (Join-Path (Get-RepositoryRoot) "scripts\$Name.ps1") -TotalCount 1 |
            Should -Be '#requires -Version 7.7'
    }
}

Describe 'Enable-WindowsLongPaths module' {
    BeforeAll {
        Import-Module (Join-Path $lib 'Enable-WindowsLongPaths.psm1') -Force -DisableNameChecking
        Mock -ModuleName 'Enable-WindowsLongPaths' New-ItemProperty { }
        Mock -ModuleName 'Enable-WindowsLongPaths' Get-ItemPropertyValue { 1 }
    }
    AfterAll { Remove-Module 'Enable-WindowsLongPaths' -ErrorAction SilentlyContinue }

    It 'sets LongPathsEnabled to 1 (DWORD) and reads it back' {
        Invoke-QuietScriptEnableWindowsLongPaths | Should -Be 1

        Should -Invoke -ModuleName 'Enable-WindowsLongPaths' New-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $LiteralPath -eq 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -and
            $Name -eq 'LongPathsEnabled' -and $Value -eq 1 -and $PropertyType -eq 'DWord'
        }
    }

    It 'changes nothing with -WhatIf' {
        Invoke-QuietScriptEnableWindowsLongPaths -WhatIf
        Should -Invoke -ModuleName 'Enable-WindowsLongPaths' New-ItemProperty -Times 0 -Exactly
    }
}

Describe '<Module> module' -ForEach @(
    @{ Module = 'Enable-WindowsPerformanceMode'; Function = 'Invoke-QuietScriptEnableWindowsPerformanceMode'
        Helper = 'Invoke-QuietWindowsPerformanceModeCommand'; Arguments = @('/setactive', 'SCHEME_MIN')
        Success = 'High performance power plan is active'; Failure = 'WindowsPerformanceModeEnableFailed' }
    @{ Module = 'Enable-WindowsHibernation'; Function = 'Invoke-QuietScriptEnableWindowsHibernation'
        Helper = 'Invoke-QuietWindowsHibernationCommand'; Arguments = @('/hibernate', 'on')
        Success = 'hibernation is enabled'; Failure = 'WindowsHibernationEnableFailed' }
) {
    BeforeAll {
        Import-Module (Join-Path $lib "$Module.psm1") -Force -DisableNameChecking
        # In the parameter filter, $Arguments is the helper's own parameter
        $expected = $Arguments -join ' '
    }
    AfterAll { Remove-Module $Module -ErrorAction SilentlyContinue }

    It 'runs powercfg <Arguments>' {
        Mock -ModuleName $Module $Helper { 0 }

        & $Function | Should -Match $Success

        Should -Invoke -ModuleName $Module $Helper -Times 1 -Exactly -ParameterFilter {
            ($Arguments -join ' ') -eq $expected
        }
    }

    It 'fails when powercfg fails' {
        Mock -ModuleName $Module $Helper { 5 }

        { & $Function } | Should -Throw "*$Failure*code 5*"
    }

    It 'changes nothing with -WhatIf' {
        Mock -ModuleName $Module $Helper { 0 }

        & $Function -WhatIf

        Should -Invoke -ModuleName $Module $Helper -Times 0 -Exactly
    }
}

Describe 'Fix-WindowsDefender module' -Skip:(-not $hasDefender) {
    BeforeAll {
        Import-Module (Join-Path $lib 'Fix-WindowsDefender.psm1') -Force -DisableNameChecking
        Mock -ModuleName 'Fix-WindowsDefender' Add-MpPreference { }
        Mock -ModuleName 'Fix-WindowsDefender' Get-MpPreference { [pscustomobject]@{ ExclusionPath = @(); ExclusionProcess = @(); ExclusionExtension = @() } }
    }
    AfterAll { Remove-Module 'Fix-WindowsDefender' -ErrorAction SilentlyContinue }

    BeforeEach {
        $saved = @{ USERPROFILE = $env:USERPROFILE; LOCALAPPDATA = $env:LOCALAPPDATA; APPDATA = $env:APPDATA }
        $profileDir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $env:USERPROFILE  = $profileDir
        $env:LOCALAPPDATA = Join-Path $profileDir 'AppData\Local'
        $env:APPDATA      = Join-Path $profileDir 'AppData\Roaming'
        $repos  = Join-Path $profileDir 'source\repos'
        $nuget  = Join-Path $profileDir '.nuget\packages'
        $vscode = Join-Path $profileDir '.vscode-insiders'
        New-Item -ItemType Directory -Path $repos, $nuget | Out-Null
    }
    AfterEach {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    }

    It 'excludes the folders that exist, the development processes and .vhdx files' {
        Invoke-QuietScriptFixWindowsDefender | Out-Null

        Should -Invoke -ModuleName 'Fix-WindowsDefender' Add-MpPreference -Times 1 -Exactly -ParameterFilter {
            $ExclusionPath -contains $repos -and $ExclusionPath -contains $nuget -and
            $ExclusionPath -notcontains $vscode -and
            $ExclusionProcess -contains 'git.exe' -and $ExclusionProcess -contains 'dotnet.exe' -and
            $ExclusionExtension -eq 'vhdx'
        }
    }

    It 'changes nothing with -WhatIf' {
        Invoke-QuietScriptFixWindowsDefender -WhatIf
        Should -Invoke -ModuleName 'Fix-WindowsDefender' Add-MpPreference -Times 0 -Exactly
    }
}

Describe 'Windows settings applied for real' -Tag 'System' -Skip:(-not (Test-DisposableMachine)) {
    It 'Enable-WindowsLongPaths.ps1 sets LongPathsEnabled to 1' {
        $result = Invoke-RepositoryScript -Path 'scripts\Enable-WindowsLongPaths.ps1'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-ItemPropertyValue -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name 'LongPathsEnabled' |
            Should -Be 1
    }

    It 'Enable-WindowsPerformanceMode.ps1 activates the High performance plan' {
        $result = Invoke-RepositoryScript -Path 'scripts\Enable-WindowsPerformanceMode.ps1'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        # SCHEME_MIN: High performance
        (powercfg.exe /getactivescheme) -join ' ' | Should -Match '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    }

    It 'Fix-WindowsDefender.ps1 adds the exclusions' {
        $status = Get-MpComputerStatus -ErrorAction SilentlyContinue
        if (-not $status -or -not $status.AntivirusEnabled) {
            Set-ItResult -Skipped -Because 'Microsoft Defender Antivirus is not running on this machine'
            return
        }

        $result = Invoke-RepositoryScript -Path 'scripts\Fix-WindowsDefender.ps1'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        (Get-MpPreference).ExclusionProcess | Should -Contain 'git.exe'
        (Get-MpPreference).ExclusionExtension | Should -Contain 'vhdx'
    }
}
