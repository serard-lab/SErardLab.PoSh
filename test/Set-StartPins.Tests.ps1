# Set-StartPins.ps1 works on %LOCALAPPDATA%\Packages\Microsoft.Windows.StartMenuExperienceHost_*:
# the tests point LOCALAPPDATA to a test folder. Replacing the pins also restarts the
# Start menu process: that test only runs on a GitHub Actions runner ('System').

BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

    function New-TestSetup([switch]$WithoutStartMenu, [switch]$SamePins) {
        $base = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $local = Join-Path $base 'LocalAppData'
        $data = Join-Path $base 'data'
        $state = Join-Path $local 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState'
        New-Item -ItemType Directory -Path $data, $local | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $data 'start2.bin'), [byte[]](1, 2, 3, 4))
        $pins = @{ pinnedList = @(
                @{ desktopAppLink = '%SystemRoot%\System32\cmd.exe' }
                @{ desktopAppLink = '%APPDATA%\Microsoft\Windows\Start Menu\Programs\Missing App.lnk' }
                @{ packagedAppId = 'Missing.Package_0123456789abc!App' }
            ) }
        [IO.File]::WriteAllText((Join-Path $data 'start-pins.json'), ($pins | ConvertTo-Json -Depth 5))
        if (-not $WithoutStartMenu) {
            New-Item -ItemType Directory -Path $state | Out-Null
            $current = if ($SamePins) { [byte[]](1, 2, 3, 4) } else { [byte[]](9, 9) }
            [IO.File]::WriteAllBytes((Join-Path $state 'start2.bin'), $current)
        }
        return [pscustomobject]@{
            Data        = $data
            Current     = Join-Path $state 'start2.bin'
            Environment = @{ LOCALAPPDATA = $local }
        }
    }

    function Invoke-StartPins($Setup, [string]$Exe = (Get-PwshPath), [string]$Arguments = '') {
        return Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Set-StartPins.ps1' -Environment $Setup.Environment `
            -Arguments "-DataPath $(ConvertTo-PSLiteral $Setup.Data) $Arguments"
    }
}

Describe 'Set-StartPins.ps1 under <HostName>' -ForEach $hosts {
    It 'changes nothing with -WhatIf, and lists the pinned applications that are missing' {
        $setup = New-TestSetup

        $result = Invoke-StartPins $setup $Exe '-WhatIf'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        [IO.File]::ReadAllBytes($setup.Current) | Should -Be @(9, 9)
        $result.Text | Should -Match '2 of 3 pinned application'
        $result.Text | Should -Match ([regex]::Escape('Missing App.lnk'))
        $result.Text | Should -Match ([regex]::Escape('Missing.Package_0123456789abc!App'))
    }

    It 'says so when the pins are already the saved ones' {
        $setup = New-TestSetup -SamePins

        $result = Invoke-StartPins $setup $Exe

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'already the saved ones'
        "$($setup.Current).bak" | Should -Not -Exist
    }

    It 'leaves the pins alone when the Windows 11 Start menu is not there' {
        $setup = New-TestSetup -WithoutStartMenu

        $result = Invoke-StartPins $setup $Exe

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'Start menu \(StartMenuExperienceHost\) was not found'
    }
}

Describe 'Set-StartPins.ps1 -Export' -Skip:(Test-DisposableMachine) {
    It 'saves the current pins and their list' {
        $data = Join-Path $TestDrive 'export'

        $result = Invoke-RepositoryScript -Path 'scripts\Set-StartPins.ps1' -Arguments "-Export -DataPath $(ConvertTo-PSLiteral $data)"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Join-Path $data 'start2.bin' | Should -Exist
        (Get-Content -LiteralPath (Join-Path $data 'start-pins.json') -Raw | ConvertFrom-Json).PSObject.Properties.Name |
            Should -Contain 'pinnedList'
    }
}

Describe 'Set-StartPins.ps1 replacing the pins' -Tag 'System' -Skip:(-not (Test-DisposableMachine)) {
    It 'replaces start2.bin, keeps a backup of the first one, and changes nothing when run again' {
        $setup = New-TestSetup

        $first = Invoke-StartPins $setup
        $first.ExitCode | Should -Be 0 -Because $first.Text
        [IO.File]::ReadAllBytes($setup.Current) | Should -Be @(1, 2, 3, 4)
        [IO.File]::ReadAllBytes("$($setup.Current).bak") | Should -Be @(9, 9)

        $second = Invoke-StartPins $setup
        $second.ExitCode | Should -Be 0 -Because $second.Text
        $second.Text | Should -Match 'already the saved ones'
        [IO.File]::ReadAllBytes("$($setup.Current).bak") | Should -Be @(9, 9)
    }
}
