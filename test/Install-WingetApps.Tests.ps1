BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $script = Join-Path (Get-RepositoryRoot) 'scripts\Install-WingetApps.ps1'

    # The pinned list, read from the script
    $ast = [Management.Automation.Language.Parser]::ParseFile($script, [ref]$null, [ref]$null)
    $assignment = $ast.Find({
            $args[0] -is [Management.Automation.Language.AssignmentStatementAst] -and
            $args[0].Left.Extent.Text -eq '$packages'
        }, $false)
    $pinned = & ([scriptblock]::Create($assignment.Right.Extent.Text))

    # The script checks that winget.exe exists: any executable with that name will do,
    # since the winget function below takes precedence over it when the script runs
    $bin = Join-Path $TestDrive 'bin'
    New-Item -ItemType Directory -Path $bin | Out-Null
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\where.exe') -Destination (Join-Path $bin 'winget.exe')
    $savedPath = $env:Path
    $env:Path = "$bin;$env:Path"

    # winget stand-in: records the calls, answers export with the "installed" packages
    # and install with the exit code chosen by the test
    function winget {
        $global:WingetTest.Calls.Add(($args -join ' '))
        $global:LASTEXITCODE = 0
        if ($args[0] -eq 'export') {
            $file = $args[[array]::IndexOf($args, '--output') + 1]
            $packages = @($global:WingetTest.Installed.Keys | ForEach-Object {
                    @{ PackageIdentifier = $_; Version = $global:WingetTest.Installed[$_] }
                })
            @{ Sources = @(@{ Packages = $packages }) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $file
        }
        elseif ($args[0] -eq 'install') {
            $id = $args[[array]::IndexOf($args, '--id') + 1]
            if ($global:WingetTest.ExitCodes.ContainsKey($id)) { $global:LASTEXITCODE = $global:WingetTest.ExitCodes[$id] }
        }
    }

    function Get-InstallCall {
        return @($global:WingetTest.Calls | Where-Object { $_ -like 'install *' })
    }
}

AfterAll {
    $env:Path = $savedPath
    Remove-Variable -Name WingetTest -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Install-WingetApps.ps1' {
    BeforeEach {
        $global:WingetTest = @{
            Calls     = New-Object System.Collections.Generic.List[string]
            Installed = @{}
            ExitCodes = @{}
        }
    }

    It 'pins a version for every package' {
        $pinned.Count | Should -BeGreaterThan 10
        foreach ($id in $pinned.Keys) { $pinned[$id] | Should -Not -BeNullOrEmpty -Because $id }
    }

    It 'installs a package at its pinned version, with an exact id' {
        $output = & $script -Id 'Git.Git' *>&1

        $calls = @(Get-InstallCall)
        $calls.Count | Should -Be 1
        $calls[0] | Should -BeLike "install --id Git.Git --version $($pinned['Git.Git']) --exact --source winget*"
        $calls[0] | Should -Match '--silent'
        $LASTEXITCODE | Should -Be 0
        ($output -join "`n") | Should -Match 'Installed: 1'
    }

    It 'installs <Id> with the components of data\<Config>' -ForEach @(
        @{ Id = 'Microsoft.VisualStudio.2022.BuildTools'; Config = 'visual-studio-build-tools-2022.vsconfig' }
        @{ Id = 'Microsoft.VisualStudio.Community'; Config = 'visual-studio-community-2026.vsconfig' }
    ) {
        & $script -Id $Id *>&1 | Out-Null

        $config = Join-Path (Get-RepositoryRoot) "data\$Config"
        $config | Should -Exist
        $calls = @(Get-InstallCall)
        $calls.Count | Should -Be 1
        $calls[0] | Should -BeLike "install --id $Id --version $($pinned[$Id]) *--silent*"
        $calls[0] | Should -BeLike "* --custom --config $config"
    }

    It 'passes no --custom argument to other packages' {
        & $script -Id 'Git.Git' *>&1 | Out-Null

        (Get-InstallCall)[0] | Should -Not -BeLike '*--custom*'
    }

    It 'accepts wildcards in -Id' {
        & $script -Id 'Microsoft.DotNet.SDK.*' *>&1 | Out-Null

        $expected = @($pinned.Keys | Where-Object { $_ -like 'Microsoft.DotNet.SDK.*' })
        $expected.Count | Should -BeGreaterThan 0
        (Get-InstallCall).Count | Should -Be $expected.Count
    }

    It 'skips a package already installed at the pinned version, ignoring trailing .0' {
        $global:WingetTest.Installed['TransposonY.GestureSign'] = "$($pinned['TransposonY.GestureSign']).0.0"

        $output = & $script -Id 'TransposonY.GestureSign' *>&1

        Get-InstallCall | Should -BeNullOrEmpty
        ($output -join "`n") | Should -Match '\[=\] TransposonY.GestureSign'
    }

    It 'skips a package installed at another version, with a warning' {
        $global:WingetTest.Installed['Git.Git'] = '1.0'

        $output = & $script -Id 'Git.Git' *>&1

        Get-InstallCall | Should -BeNullOrEmpty
        @($output | Where-Object { $_ -is [Management.Automation.WarningRecord] }).Count | Should -Be 1
        $LASTEXITCODE | Should -Be 0
    }

    It 'counts "already installed" (0x8A150061) as present, not as a failure' {
        $global:WingetTest.ExitCodes['Git.Git'] = -1978335135

        $output = & $script -Id 'Git.Git' *>&1

        ($output -join "`n") | Should -Match 'Already present: 1   Failed: 0'
    }

    It 'reports a failed installation with its code and exits with 1' {
        $global:WingetTest.ExitCodes['Git.Git'] = -1978335212

        $output = & $script -Id 'Git.Git', 'GitHub.cli' *>&1

        $LASTEXITCODE | Should -Be 1
        $text = $output -join "`n"
        $text | Should -Match 'Failed: 1'
        $text | Should -Match 'Git\.Git .*\(0x8A150014\)'
        (Get-InstallCall).Count | Should -Be 2 -Because 'a failure does not stop the next packages'
    }

    It 'installs nothing with -WhatIf' {
        & $script -Id 'Git.Git', 'GitHub.cli' -WhatIf *>&1 | Out-Null

        Get-InstallCall | Should -BeNullOrEmpty
    }

    It 'removes its temporary export file' {
        & $script -Id 'none' *>&1 | Out-Null

        Join-Path ([IO.Path]::GetTempPath()) "winget-installed-$PID.json" | Should -Not -Exist
        @($global:WingetTest.Calls | Where-Object { $_ -like 'export *' }).Count | Should -Be 1
    }
}
