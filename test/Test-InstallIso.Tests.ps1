BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    . ([scriptblock]::Create((Get-ScriptFunctionText 'scripts\Test-InstallIso.ps1' -Name 'Get-MediaCheck')))

    # The facts of good tiny11-install media
    function New-GoodFact {
        return [pscustomobject]@{
            Setup         = $true
            UefiBoot      = $true
            InstallImage  = 'X:\sources\install.wim'
            Images        = @([pscustomobject]@{ Index = 1; EditionId = 'Professional' })
            ImageError    = $null
            Unattend      = '<unattend><Description>SErardLab.PoSh setup: run install.cmd</Description></unattend>'
            InstallCmd    = $true
            PowerShellZip = 1
            Backup        = $false
            RufusAnswers  = $false
        }
    }

    function Get-Failed($Fact, [string]$Edition = 'Professional', [switch]$Installer) {
        return @(Get-MediaCheck $Fact $Edition -Installer:$Installer | Where-Object { -not $_.Ok } | ForEach-Object { $_.Text })
    }
}

Describe 'Test-InstallIso.ps1 checks' {
    It 'passes good tiny11-install media' {
        Get-Failed (New-GoodFact) -Installer | Should -BeNullOrEmpty
        @(Get-MediaCheck (New-GoodFact) 'Professional' -Installer).Count | Should -Be 9
    }

    It 'checks only the media and the edition without -Installer' {
        $fact = New-GoodFact
        $fact.InstallCmd = $false
        $fact.Unattend = $null
        Get-Failed $fact | Should -BeNullOrEmpty
        @(Get-MediaCheck $fact 'Professional').Count | Should -Be 4
    }

    It 'checks no edition without -Edition' {
        $fact = New-GoodFact
        $fact.Images = @([pscustomobject]@{ Index = 1; EditionId = 'Core' }, [pscustomobject]@{ Index = 2; EditionId = 'Professional' })
        Get-Failed $fact -Edition '' | Should -BeNullOrEmpty
    }

    It 'fails when <Name>' -ForEach @(
        @{ Name = 'setup.exe or boot.wim is missing'; Property = 'Setup';         Value = $false; Expected = 'Windows install media' }
        @{ Name = 'the UEFI boot file is missing';    Property = 'UefiBoot';      Value = $false; Expected = 'UEFI boot file' }
        @{ Name = 'install.cmd is missing';           Property = 'InstallCmd';    Value = $false; Expected = '^install\.cmd$' }
        @{ Name = 'the PowerShell 7 zip is missing';  Property = 'PowerShellZip'; Value = 0;      Expected = 'PowerShell 7 zip' }
        @{ Name = 'a backup is left';                 Property = 'Backup';        Value = $true;  Expected = 'autounattend\.xml\.bak' }
        @{ Name = 'Rufus added an answer file';       Property = 'RufusAnswers';  Value = $true;  Expected = 'Rufus' }
        @{ Name = 'there is no answer file';          Property = 'Unattend';      Value = $null;  Expected = 'first sign-in command' }
        @{ Name = 'the answer file has no first sign-in command'; Property = 'Unattend'; Value = '<unattend />'; Expected = 'first sign-in command' }
    ) {
        $fact = New-GoodFact
        $fact.$Property = $Value
        $failed = @(Get-Failed $fact -Installer)
        $failed.Count | Should -Be 1
        $failed[0] | Should -Match $Expected
    }

    It 'fails when there is no install image' {
        $fact = New-GoodFact
        $fact.InstallImage = $null
        $fact.Images = @()
        Get-Failed $fact | Should -Be @('sources\install.wim or install.esd')
    }

    It 'fails when dism cannot read the install image, without checking the edition' {
        $fact = New-GoodFact
        $fact.Images = @()
        $fact.ImageError = 'dism cannot read it (code 1)'
        $failed = @(Get-Failed $fact)
        $failed.Count | Should -Be 1
        $failed[0] | Should -Match 'install\.wim readable: dism cannot read it'
    }

    It 'fails when the edition is <Name>' -ForEach @(
        @{ Name = 'another one'; Editions = @('Core') }
        @{ Name = 'one of several'; Editions = @('Core', 'Professional') }
    ) {
        $fact = New-GoodFact
        $index = 0
        $fact.Images = @($Editions | ForEach-Object { $index++; [pscustomobject]@{ Index = $index; EditionId = $_ } })
        $failed = @(Get-Failed $fact)
        $failed.Count | Should -Be 1
        $failed[0] | Should -Match "a single image, of the edition Professional \(found: $($Editions -join ', ')\)"
    }
}

Describe 'Test-InstallIso.ps1 on a folder under <HostName>' -ForEach $hosts {
    BeforeAll {
        $media = Join-Path $TestDrive 'media'
        New-Item -ItemType Directory -Path (Join-Path $media 'sources'), (Join-Path $media 'efi\microsoft\boot'), (Join-Path $media 'PowerShell') -Force | Out-Null
        foreach ($file in 'setup.exe', 'sources\boot.wim', 'efi\microsoft\boot\efisys.bin', 'install.cmd', 'PowerShell\PowerShell-7.7.1-win-x64.zip', 'PowerShell\PowerShell-7.7.1-win-x64.zip.sha256') {
            Set-Content -LiteralPath (Join-Path $media $file) -Value 'fake'
        }
        # Not a WIM: dism cannot read it
        Set-Content -LiteralPath (Join-Path $media 'sources\install.wim') -Value 'fake'
        Set-Content -LiteralPath (Join-Path $media 'autounattend.xml') -Value '<unattend><Description>SErardLab.PoSh setup</Description></unattend>'

        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Test-InstallIso.ps1' -Arguments "$(ConvertTo-PSLiteral $media) -Installer"
    }

    It 'prints each check, and fails with exit code 1 on an unreadable install image' {
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match '\[\+\] Windows install media'
        $result.Text | Should -Match '\[\+\] install\.cmd'
        $result.Text | Should -Match '\[\+\] PowerShell 7 zip'
        $result.Text | Should -Match '\[\+\] first sign-in command'
        $result.Text | Should -Match '\[-\] install\.wim readable'
        $result.Text | Should -Match '1 check\(s\) failed'
    }

    It 'fails on a path that does not exist' {
        $missing = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Test-InstallIso.ps1' -Arguments (ConvertTo-PSLiteral (Join-Path $TestDrive 'missing'))
        $missing.ExitCode | Should -Be 1
        $missing.Text | Should -Match 'Not found'
    }
}
