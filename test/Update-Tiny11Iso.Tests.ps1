# Update-Tiny11Iso.ps1 runs the scripts beside it. The first tests copy it into a test
# folder, beside fake New-Tiny11Iso.ps1, Test-InstallIso.ps1, New-InstallerIso.ps1,
# Write-IsoToUsb.ps1 and lib\Tiny11WorkExclusion.psm1 (so that Defender and VS Code are
# left alone) that log their arguments and make small files: they check the order of the
# steps, the arguments, that the exclusions are removed even on failure, and that the
# previous ISOs are replaced only on success. Tiny11WorkExclusion.Tests.ps1 tests the
# real module.
#
# The tests tagged Iso run the real chain, from a Windows 11 ISO of Microsoft (from 20
# minutes to an hour, about 40 GB, administrator rights). The ISO is TINY11_SOURCE_ISO, or
# else the newest iso\*.iso of the repository not named tiny11*; without it, or without
# administrator rights, they are skipped:
#   .\test\Invoke-Tests.ps1 -Tag Iso

BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
    $sourceIso = $env:TINY11_SOURCE_ISO
    if (-not $sourceIso) {
        $sourceIso = Get-ChildItem -LiteralPath (Join-Path (Get-RepositoryRoot) 'iso') -Filter *.iso -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notlike 'tiny11*' } | Sort-Object LastWriteTime | Select-Object -Last 1 -ExpandProperty FullName
    }
    $skipIso = (Test-MutationRun) -or -not $isAdmin -or -not $sourceIso -or -not (Test-Path -LiteralPath $sourceIso)
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $repo = Get-RepositoryRoot
}

Describe 'Update-Tiny11Iso.ps1 under <HostName>' -ForEach $hosts {
    BeforeAll {
        $scripts = Join-Path $TestDrive 'repo\scripts'
        New-Item -ItemType Directory -Path $scripts -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $repo 'scripts\Update-Tiny11Iso.ps1') -Destination $scripts

        # Each fake logs "<script> name=value..." to FAKE_LOG, and exits with code 1 when
        # FAKE_FAIL names it (for Test-InstallIso.ps1: "Test-InstallIso:<file name>")
        $log = @'
function Write-FakeLog([string]$Name, $Bound) {
    $pairs = $Bound.Keys | Sort-Object | ForEach-Object { "$_=$($Bound[$_])" }
    Add-Content -LiteralPath $env:FAKE_LOG -Value "$Name $($pairs -join ' ')"
}
'@
        $fakes = @{
            'New-Tiny11Iso.ps1'    = @'
param($SourceIso, $OutputIso, $Edition, [switch]$Force)
Write-FakeLog 'New-Tiny11Iso' $PSBoundParameters
if ($env:FAKE_FAIL -eq 'New-Tiny11Iso') { exit 1 }
Set-Content -LiteralPath $OutputIso -Value 'new tiny11'
'@
            'New-InstallerIso.ps1' = @'
param($SourceIso, $OutputIso, [switch]$Force)
Write-FakeLog 'New-InstallerIso' $PSBoundParameters
if ($env:FAKE_FAIL -eq 'New-InstallerIso') { throw 'oscdimg failed' }
Set-Content -LiteralPath $OutputIso -Value ('install from ' + (Get-Content -LiteralPath $SourceIso -Raw).Trim())
'@
            'Test-InstallIso.ps1'  = @'
param($Path, $Edition, [switch]$Installer)
Write-FakeLog 'Test-InstallIso' $PSBoundParameters
if ($env:FAKE_FAIL -eq "Test-InstallIso:$(Split-Path -Leaf $Path)") { exit 1 }
'@
            'Write-IsoToUsb.ps1'   = @'
param($IsoPath)
Write-FakeLog 'Write-IsoToUsb' $PSBoundParameters
'@
        }
        # param() must come first: the logging function goes after it
        foreach ($name in $fakes.Keys) {
            $lines = $fakes[$name] -split "`r?`n"
            $text = (@($lines[0], $log) + $lines[1..($lines.Count - 1)]) -join "`n"
            [IO.File]::WriteAllText((Join-Path $scripts $name), $text)
        }
        New-Item -ItemType Directory -Path (Join-Path $scripts 'lib') | Out-Null
        [IO.File]::WriteAllText((Join-Path $scripts 'lib\Tiny11WorkExclusion.psm1'), $log + @'

function Add-Tiny11WorkExclusion($Path, $SettingsPath) {
    Write-FakeLog 'Add-Tiny11WorkExclusion' $PSBoundParameters
    return 'exclusion state'
}
function Remove-Tiny11WorkExclusion($State) {
    Write-FakeLog 'Remove-Tiny11WorkExclusion' $PSBoundParameters
}
Export-ModuleMember -Function Add-Tiny11WorkExclusion, Remove-Tiny11WorkExclusion
'@)

        $output = Join-Path $TestDrive 'repo\iso'
        $fakeLog = Join-Path $TestDrive 'calls.log'

        # Empties iso\, then puts a Microsoft ISO and, unless -Empty, previous ISOs there
        function Reset-Output([switch]$Empty) {
            Remove-Item -LiteralPath $output, $fakeLog -Recurse -Force -ErrorAction SilentlyContinue
            New-Item -ItemType Directory -Path $output | Out-Null
            Set-Content -LiteralPath (Join-Path $output 'Win11_Old.iso') -Value 'microsoft old'
            (Get-Item -LiteralPath (Join-Path $output 'Win11_Old.iso')).LastWriteTime = (Get-Date).AddDays(-30)
            Set-Content -LiteralPath (Join-Path $output 'Win11_New.iso') -Value 'microsoft new'
            if (-not $Empty) {
                Set-Content -LiteralPath (Join-Path $output 'tiny11.iso') -Value 'previous tiny11'
                Set-Content -LiteralPath (Join-Path $output 'tiny11-install.iso') -Value 'previous install'
            }
        }

        function Invoke-Update([string]$Arguments = '', [string]$Fail = '') {
            return Invoke-TestProcess -Exe $Exe -Environment @{ FAKE_LOG = $fakeLog; FAKE_FAIL = $Fail } `
                -Command "& $(ConvertTo-PSLiteral (Join-Path $scripts 'Update-Tiny11Iso.ps1')) $Arguments"
        }

        # The calls of the steps; -All: with the exclusions
        function Get-Call([switch]$All) {
            if (-not (Test-Path -LiteralPath $fakeLog)) { return @() }
            return @(Get-Content -LiteralPath $fakeLog | Where-Object { $All -or $_ -notmatch 'Tiny11WorkExclusion' })
        }

        function Get-Iso([string]$Name) {
            return (Get-Content -LiteralPath (Join-Path $output $Name) -Raw).Trim()
        }
    }

    BeforeEach { Reset-Output }

    It 'makes, checks, then replaces both ISOs, from the newest Microsoft ISO' {
        $result = Invoke-Update

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $calls = Get-Call
        $calls.Count | Should -Be 4
        $calls[0] | Should -Match '^New-Tiny11Iso '
        $calls[0] | Should -Match ([regex]::Escape("SourceIso=$(Join-Path $output 'Win11_New.iso')"))
        $calls[0] | Should -Match ([regex]::Escape("OutputIso=$(Join-Path $output 'tiny11.new.iso')"))
        $calls[0] | Should -Match 'Edition=Professional'
        $calls[1] | Should -Match '^Test-InstallIso Edition=Professional Path=.*tiny11\.new\.iso$'
        $calls[2] | Should -Match '^New-InstallerIso .*OutputIso=.*tiny11-install\.new\.iso .*SourceIso=.*tiny11\.new\.iso$'
        $calls[3] | Should -Match '^Test-InstallIso Edition=Professional Installer=True Path=.*tiny11-install\.new\.iso$'

        Get-Iso 'tiny11.iso' | Should -Be 'new tiny11'
        Get-Iso 'tiny11-install.iso' | Should -Be 'install from new tiny11'
        Join-Path $output 'tiny11.new.iso' | Should -Not -Exist
        Join-Path $output 'tiny11-install.new.iso' | Should -Not -Exist
        $result.Text | Should -Match 'Write-IsoToUsb\.ps1'
    }

    It 'excludes iso\work before the first step, and removes the exclusions after the last' {
        $result = Invoke-Update

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $calls = Get-Call -All
        $calls.Count | Should -Be 6
        $calls[0] | Should -Be "Add-Tiny11WorkExclusion Path=$(Join-Path $TestDrive 'repo\iso\work') SettingsPath=$(Join-Path $TestDrive 'repo\.vscode\settings.json')"
        $calls[1] | Should -Match '^New-Tiny11Iso '
        $calls[5] | Should -Be 'Remove-Tiny11WorkExclusion State=exclusion state'
    }

    It 'removes the exclusions when <Fail> fails' -ForEach @(
        @{ Fail = 'New-Tiny11Iso' }
        @{ Fail = 'New-InstallerIso' }
    ) {
        $result = Invoke-Update -Fail $Fail

        $result.ExitCode | Should -Be 1
        $calls = Get-Call -All
        $calls[0] | Should -Match '^Add-Tiny11WorkExclusion '
        $calls[-1] | Should -Be 'Remove-Tiny11WorkExclusion State=exclusion state'
    }

    It 'passes the ISO and the edition given' {
        $result = Invoke-Update "$(ConvertTo-PSLiteral (Join-Path $output 'Win11_Old.iso')) -Edition Core"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $calls = Get-Call
        $calls[0] | Should -Match 'Edition=Core'
        $calls[0] | Should -Match 'Win11_Old\.iso'
        $calls[3] | Should -Match 'Edition=Core'
    }

    It 'keeps the previous ISOs when <Fail> fails' -ForEach @(
        @{ Fail = 'New-Tiny11Iso'; Calls = 1 }
        @{ Fail = 'Test-InstallIso:tiny11.new.iso'; Calls = 2 }
        @{ Fail = 'New-InstallerIso'; Calls = 3 }
        @{ Fail = 'Test-InstallIso:tiny11-install.new.iso'; Calls = 4 }
    ) {
        $result = Invoke-Update -Fail $Fail

        $result.ExitCode | Should -Be 1
        (Get-Call).Count | Should -Be $Calls
        Get-Iso 'tiny11.iso' | Should -Be 'previous tiny11'
        Get-Iso 'tiny11-install.iso' | Should -Be 'previous install'
        Join-Path $output 'tiny11.new.iso' | Should -Not -Exist
        Join-Path $output 'tiny11-install.new.iso' | Should -Not -Exist
    }

    It 'remakes only tiny11-install.iso from the existing tiny11.iso with -SkipTiny11' {
        $result = Invoke-Update '-SkipTiny11'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $calls = Get-Call
        $calls.Count | Should -Be 2
        $calls[0] | Should -Match ([regex]::Escape("SourceIso=$(Join-Path $output 'tiny11.iso')"))
        Get-Iso 'tiny11.iso' | Should -Be 'previous tiny11'
        Get-Iso 'tiny11-install.iso' | Should -Be 'install from previous tiny11'
    }

    It 'refuses -SkipTiny11 without tiny11.iso' {
        Reset-Output -Empty
        $result = Invoke-Update '-SkipTiny11'

        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'run without -SkipTiny11 first'
        Get-Call -All | Should -BeNullOrEmpty
    }

    It 'asks for a Microsoft ISO when there is none' {
        Get-ChildItem -LiteralPath $output -Filter 'Win11_*.iso' | Remove-Item
        $result = Invoke-Update

        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'No Windows 11 ISO'
        $result.Text | Should -Match 'microsoft\.com/software-download/windows11'
        Get-Call -All | Should -BeNullOrEmpty
    }

    It 'writes the USB drive with -WriteUsb, from the new tiny11-install.iso' {
        $result = Invoke-Update '-WriteUsb'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $calls = Get-Call
        $calls.Count | Should -Be 5
        $calls[4] | Should -Be "Write-IsoToUsb IsoPath=$(Join-Path $output 'tiny11-install.iso')"
    }
}

Describe 'Update-Tiny11Iso.ps1 for real, from a Microsoft ISO' -Tag 'Iso' -Skip:$skipIso {
    BeforeAll {
        $sourceIso = $env:TINY11_SOURCE_ISO
        if (-not $sourceIso) {
            $sourceIso = Get-ChildItem -LiteralPath (Join-Path $repo 'iso') -Filter *.iso |
                Where-Object { $_.Name -notlike 'tiny11*' } | Sort-Object LastWriteTime | Select-Object -Last 1 -ExpandProperty FullName
        }
        $sourceIso = (Resolve-Path -LiteralPath $sourceIso).ProviderPath
        Write-Host "Windows 11 ISO: $sourceIso"
        $output = Join-Path $TestDrive 'iso'

        # The long part
        $result = Invoke-RepositoryScript -Path 'scripts\Update-Tiny11Iso.ps1' `
            -Arguments "$(ConvertTo-PSLiteral $sourceIso) -OutputFolder $(ConvertTo-PSLiteral $output)"
    }

    AfterAll {
        foreach ($iso in @($sourceIso) + @(Get-ChildItem -LiteralPath $output -Filter *.iso -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })) {
            if ((Get-DiskImage -ImagePath $iso -ErrorAction SilentlyContinue).Attached) { Dismount-DiskImage -ImagePath $iso | Out-Null }
        }
    }

    It 'makes both ISOs, which pass their checks' {
        $result.ExitCode | Should -Be 0 -Because $result.Text
        Join-Path $output 'tiny11.iso' | Should -Exist
        Join-Path $output 'tiny11-install.iso' | Should -Exist
        Join-Path $output 'tiny11.new.iso' | Should -Not -Exist
        Join-Path $output 'tiny11-install.new.iso' | Should -Not -Exist
        ([regex]::Matches($result.Text, 'All checks passed')).Count | Should -Be 2
        (Get-Item -LiteralPath (Join-Path $output 'tiny11.iso')).Length | Should -BeLessThan (Get-Item -LiteralPath $sourceIso).Length
    }

    It 'runs tiny11maker.ps1 without any prompt, and keeps its log' {
        $result.Text | Should -Match 'Please enter the image index: \d+'
        $result.Text | Should -Not -Match 'unexpected question'
        Join-Path $output 'tiny11maker.log' | Should -Exist
    }

    It 'leaves nothing behind: mounted image, registry hives, source ISO' {
        (& dism.exe /English /Get-MountedWimInfo) -join "`n" | Should -Not -Match ([regex]::Escape((Join-Path $repo 'iso\work')))
        foreach ($hive in 'zCOMPONENTS', 'zDEFAULT', 'zNTUSER', 'zSOFTWARE', 'zSYSTEM') {
            "Registry::HKEY_LOCAL_MACHINE\$hive" | Should -Not -Exist
        }
        (Get-DiskImage -ImagePath $sourceIso).Attached | Should -BeFalse
        Join-Path $repo 'iso\work\tiny11' | Should -Not -Exist
        Join-Path $repo 'iso\work\installer' | Should -Not -Exist
    }

    It 'lists the images of the Microsoft ISO for a wrong -ImageIndex of New-Tiny11Iso.ps1' {
        $wrong = Invoke-RepositoryScript -Path 'scripts\New-Tiny11Iso.ps1' `
            -Arguments "$(ConvertTo-PSLiteral $sourceIso) -OutputIso $(ConvertTo-PSLiteral (Join-Path $TestDrive 'none.iso')) -ImageIndex 999"
        $wrong.ExitCode | Should -Be 1
        $wrong.Text | Should -Match 'No image 999'
        $wrong.Text | Should -Match '\(Professional\)'
        (Get-DiskImage -ImagePath $sourceIso).Attached | Should -BeFalse
    }
}
