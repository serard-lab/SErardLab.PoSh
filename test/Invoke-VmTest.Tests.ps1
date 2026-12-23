# Invoke-VmTest.ps1 drives Update-Tiny11Iso.ps1, New-Tiny11TestIso.ps1, Packer, Vagrant
# and Hyper-V, for hours. These tests copy it into a test folder laid out as the
# repository, with fakes that log what they are asked to do: Update-Tiny11Iso.ps1,
# New-Tiny11TestIso.ps1, packer and vagrant (scripts first
# in a PATH that holds nothing else) and the Hyper-V cmdlets (functions defined before
# the script runs). They check the order of the steps, their arguments, and what is
# kept or replaced when a step fails.

BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $repo = Get-RepositoryRoot

    $fakeTools = @{
        # Logs "<tool> <arguments> @<folder>"; FAKE_FAIL "packer build" or "vagrant up"
        # makes that command fail
        'packer.ps1'  = @'
Add-Content -LiteralPath $env:FAKE_LOG -Value "packer $($args -join ' ') @$(Split-Path -Leaf (Get-Location).Path)"
if ($env:FAKE_FAIL -eq "packer $($args[0])") { exit 1 }
if ($args[0] -eq 'build') {
    if ($env:PACKER_LOG -eq '1' -and $env:PACKER_LOG_PATH) { Set-Content -LiteralPath $env:PACKER_LOG_PATH -Value 'packer log' }
    $boxPath = ($args | Where-Object { $_ -like '-var=box_path=*' }) -replace '^-var=box_path=', ''
    $file = Join-Path (Get-Location).Path $boxPath
    New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force | Out-Null
    Set-Content -LiteralPath $file -Value 'new box'
}
exit 0
'@
        'vagrant.ps1' = @'
Add-Content -LiteralPath $env:FAKE_LOG -Value "vagrant $($args -join ' ') @$(Split-Path -Leaf (Get-Location).Path) tags=$env:SERARDLAB_TEST_TAGS"
if ($args[0] -eq 'box' -and $args[1] -eq 'list') { if ($env:FAKE_BOXES) { $env:FAKE_BOXES -split ';' }; exit 0 }
if ($env:FAKE_FAIL -eq "vagrant $($args[0])") { exit 1 }
exit 0
'@
    }

    # The Hyper-V cmdlets: a VM exists when FAKE_VM names its folder
    $hyperV = @'
function Get-VM {
    param($Name)
    if ($env:FAKE_VM) {
        [pscustomobject]@{ Name = $Name; State = 'Running'; Path = $env:FAKE_VM
            HardDrives = @([pscustomobject]@{ Path = (Join-Path $env:FAKE_VM 'disk.vhdx') }) }
    }
}
function Stop-VM { param($Name, [switch]$TurnOff, [switch]$Force) Add-Content -LiteralPath $env:FAKE_LOG -Value "Stop-VM $Name" }
function Remove-VM { param($Name, [switch]$Force) Add-Content -LiteralPath $env:FAKE_LOG -Value "Remove-VM $Name" }
'@

    function New-TestLayout([string]$Root, [string[]]$Tools = @('packer.ps1', 'vagrant.ps1')) {
        $packerDir = Join-Path $Root 'repo\test\packer\windows11'
        New-Item -ItemType Directory -Path (Join-Path $Root 'repo\scripts'), (Join-Path $Root 'repo\iso'), $packerDir, (Join-Path $Root 'bin') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $repo 'scripts\Invoke-VmTest.ps1') -Destination (Join-Path $Root 'repo\scripts')
        Set-Content -LiteralPath (Join-Path $Root 'repo\iso\tiny11-install.iso') -Value 'install iso'
        # The latest build is the oldest file: the build number decides
        Set-Content -LiteralPath (Join-Path $Root 'repo\iso\Windows11_Client_x64_fr-fr_26300_9457.iso') -Value 'windows'
        Set-Content -LiteralPath (Join-Path $Root 'repo\iso\Windows11_Client_x64_fr-fr_26100_1742.iso') -Value 'older windows'
        (Get-Item -LiteralPath (Join-Path $Root 'repo\iso\Windows11_Client_x64_fr-fr_26300_9457.iso')).LastWriteTime = (Get-Date).AddDays(-2)
        [IO.File]::WriteAllText((Join-Path $Root 'repo\scripts\Update-Tiny11Iso.ps1'), @'
param($SourceIso, $Edition, $OutputFolder)
Add-Content -LiteralPath $env:FAKE_LOG -Value "Update-Tiny11Iso $(Split-Path -Leaf $SourceIso) $Edition $(Split-Path -Leaf $OutputFolder)"
if ($env:FAKE_FAIL -eq 'Update-Tiny11Iso') { exit 1 }
Set-Content -LiteralPath (Join-Path $OutputFolder 'tiny11-install.iso') -Value 'new install iso'
'@)
        [IO.File]::WriteAllText((Join-Path $packerDir 'New-Tiny11TestIso.ps1'), @'
param($SourceIso, $OutputIso)
Add-Content -LiteralPath $env:FAKE_LOG -Value "New-Tiny11TestIso $(Split-Path -Leaf $SourceIso) $(Split-Path -Leaf $OutputIso)"
if ($env:FAKE_FAIL -eq 'New-Tiny11TestIso') { exit 1 }
New-Item -ItemType Directory -Path (Split-Path -Parent $OutputIso) -Force | Out-Null
Set-Content -LiteralPath $OutputIso -Value 'test iso'
'@)
        foreach ($tool in $Tools) {
            [IO.File]::WriteAllText((Join-Path $Root "bin\$tool"), $fakeTools[$tool])
        }
        return $packerDir
    }

    function Invoke-VmTestScript([string]$Root, [string]$Exe, [string]$Arguments = '', [hashtable]$Environment = @{}) {
        $variables = @{
            PATH       = "$(Join-Path $Root 'bin');$env:SystemRoot\System32;$env:SystemRoot"
            FAKE_LOG   = (Join-Path $Root 'log.txt')
            FAKE_FAIL  = $null
            FAKE_VM    = $null
            FAKE_BOXES = $null
            SERARDLAB_TEST_TAGS = $null
        }
        foreach ($name in $Environment.Keys) { $variables[$name] = $Environment[$name] }
        $script = Join-Path $Root 'repo\scripts\Invoke-VmTest.ps1'
        return Invoke-TestProcess -Exe $Exe -Environment $variables -Command "$hyperV`n& $(ConvertTo-PSLiteral $script) $Arguments"
    }

    function Get-Call([string]$Root) {
        $log = Join-Path $Root 'log.txt'
        if (-not (Test-Path -LiteralPath $log)) { return @() }
        return @(Get-Content -LiteralPath $log)
    }
}

Describe 'Invoke-VmTest.ps1 under <HostName>' -ForEach $hosts {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $packerDir = New-TestLayout $root
        $box = Join-Path $packerDir 'box\tiny11-serardlab.box'
    }

    It 'makes the ISOs from the latest Windows 11 ISO, then the test ISO, builds and replaces the box, runs the checks and destroys the copy' {
        New-Item -ItemType Directory -Path (Split-Path -Parent $box) | Out-Null
        Set-Content -LiteralPath $box -Value 'old box'

        $result = Invoke-VmTestScript $root $Exe
        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Call $root | Should -Be @(
            'Update-Tiny11Iso Windows11_Client_x64_fr-fr_26300_9457.iso Professional iso'
            'New-Tiny11TestIso tiny11-install.iso tiny11-test.iso'
            'packer init . @windows11'
            'packer build -force -on-error=abort -var=box_path=box/tiny11-serardlab.new.box . @windows11'
            'vagrant destroy -f @windows11 tags='
            "vagrant box add serardlab/tiny11 $box --force @windows11 tags="
            'vagrant up --provision --provider hyperv @windows11 tags=System'
            'vagrant destroy -f @windows11 tags='
        )
        (Get-Content -LiteralPath $box) | Should -Be 'new box'
        Test-Path -LiteralPath (Join-Path $packerDir 'box\tiny11-serardlab.new.box') | Should -BeFalse
        @(Get-ChildItem -LiteralPath (Join-Path $packerDir 'logs') -Filter 'packer-*.log').Count | Should -Be 1
        $result.Text | Should -Match 'Done in'
    }

    It 'keeps a test ISO newer than tiny11-install.iso and New-Tiny11TestIso.ps1' {
        $testIso = Join-Path $packerDir 'iso\tiny11-test.iso'
        New-Item -ItemType Directory -Path (Split-Path -Parent $testIso) | Out-Null
        Set-Content -LiteralPath $testIso -Value 'test iso'
        (Get-Item -LiteralPath (Join-Path $root 'repo\iso\tiny11-install.iso')).LastWriteTime = (Get-Date).AddHours(-2)
        (Get-Item -LiteralPath (Join-Path $packerDir 'New-Tiny11TestIso.ps1')).LastWriteTime = (Get-Date).AddHours(-2)
        (Get-Item -LiteralPath $testIso).LastWriteTime = (Get-Date).AddHours(-1)

        $result = Invoke-VmTestScript $root $Exe -Arguments '-SkipIso -SkipTests'
        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Call $root | Should -Not -Contain 'New-Tiny11TestIso tiny11-install.iso tiny11-test.iso'
        $result.Text | Should -Match 'is up to date'
    }

    It 'makes the test ISO again when tiny11-install.iso is newer' {
        $testIso = Join-Path $packerDir 'iso\tiny11-test.iso'
        New-Item -ItemType Directory -Path (Split-Path -Parent $testIso) | Out-Null
        Set-Content -LiteralPath $testIso -Value 'test iso'
        (Get-Item -LiteralPath $testIso).LastWriteTime = (Get-Date).AddHours(-1)

        $result = Invoke-VmTestScript $root $Exe -Arguments '-SkipIso -SkipTests'
        $result.ExitCode | Should -Be 0 -Because $result.Text
        (Get-Call $root)[0] | Should -Be 'New-Tiny11TestIso tiny11-install.iso tiny11-test.iso'
    }

    It 'removes the VM of the previous build, with its disks and folder' {
        $vmFolder = Join-Path $root 'previous-vm'
        New-Item -ItemType Directory -Path $vmFolder | Out-Null
        Set-Content -LiteralPath (Join-Path $vmFolder 'disk.vhdx') -Value 'disk'

        $result = Invoke-VmTestScript $root $Exe -Arguments '-SkipIso -SkipTests' -Environment @{ FAKE_VM = $vmFolder }
        $result.ExitCode | Should -Be 0 -Because $result.Text
        $calls = Get-Call $root
        $calls[1..2] | Should -Be @('Stop-VM tiny11-serardlab', 'Remove-VM tiny11-serardlab')
        $calls[3] | Should -Be 'packer init . @windows11'
        Test-Path -LiteralPath $vmFolder | Should -BeFalse
    }

    It 'keeps the previous box and runs no test when packer build fails' {
        New-Item -ItemType Directory -Path (Split-Path -Parent $box) | Out-Null
        Set-Content -LiteralPath $box -Value 'old box'

        $result = Invoke-VmTestScript $root $Exe -Environment @{ FAKE_FAIL = 'packer build' }
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'packer build failed'
        $result.Text | Should -Match 'Packer log: .*packer-\d{8}-\d{6}\.log'
        $result.Text | Should -Match 'Get-VmSetupLog\.ps1'
        Get-Call $root | Where-Object { $_ -like 'vagrant*' } | Should -BeNullOrEmpty
        (Get-Content -LiteralPath $box) | Should -Be 'old box'
        Test-Path -LiteralPath (Join-Path $packerDir 'box\tiny11-serardlab.new.box') | Should -BeFalse
    }

    It 'stops before Packer when the test ISO cannot be made' {
        $result = Invoke-VmTestScript $root $Exe -Environment @{ FAKE_FAIL = 'New-Tiny11TestIso' }
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'New-Tiny11TestIso.ps1 failed'
        Get-Call $root | Where-Object { $_ -like 'packer*' } | Should -BeNullOrEmpty
    }

    It 'keeps the copy and exits with 1 when the tests fail' {
        $result = Invoke-VmTestScript $root $Exe -Arguments '-SkipBuild' -Environment @{ FAKE_BOXES = 'serardlab/tiny11 (hyperv, 0)'; FAKE_FAIL = 'vagrant up' }
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'the copy is kept'
        $calls = Get-Call $root
        $calls.Count | Should -Be 2
        $calls[0] | Should -BeLike 'vagrant box list @*'
        $calls[1] | Should -Be 'vagrant up --provision --provider hyperv @windows11 tags=System'
    }

    It 'with -SkipBuild, runs the tests in a copy of the current box, with -TestTags, and -KeepVm keeps it' {
        New-Item -ItemType Directory -Path (Split-Path -Parent $box) | Out-Null
        Set-Content -LiteralPath $box -Value 'old box'

        $result = Invoke-VmTestScript $root $Exe -Arguments '-SkipBuild -TestTags System, Network -KeepVm'
        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Call $root | Should -Be @('vagrant up --provision --provider hyperv @windows11 tags=System,Network')
        $result.Text | Should -Match 'Kept \(-KeepVm\)'
    }

    It 'with -SkipBuild, needs the box file or the box added to Vagrant' {
        $result = Invoke-VmTestScript $root $Exe -Arguments '-SkipBuild'
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'No box serardlab/tiny11'

        $result = Invoke-VmTestScript $root $Exe -Arguments '-SkipBuild' -Environment @{ FAKE_BOXES = 'other/box (hyperv, 0);serardlab/tiny11 (hyperv, 0)' }
        $result.ExitCode | Should -Be 0 -Because $result.Text
    }

    It 'with -SkipTests, adds the new box without running the tests; -Headless and -OnError go to packer build' {
        $result = Invoke-VmTestScript $root $Exe -Arguments '-SkipTests -Headless -OnError cleanup'
        $result.ExitCode | Should -Be 0 -Because $result.Text
        $calls = Get-Call $root
        $calls | Should -Contain 'packer build -force -on-error=cleanup -var=box_path=box/tiny11-serardlab.new.box -var=headless=true . @windows11'
        $calls[-1] | Should -Be "vagrant box add serardlab/tiny11 $box --force @windows11 tags="
        $calls | Where-Object { $_ -like 'vagrant up*' } | Should -BeNullOrEmpty
    }

    It 'gives -SourceIso and -Edition to Update-Tiny11Iso.ps1' {
        $iso = Join-Path $root 'Win11_25H2_French_x64.iso'
        Set-Content -LiteralPath $iso -Value 'windows'
        $result = Invoke-VmTestScript $root $Exe -Arguments "-SourceIso $(ConvertTo-PSLiteral $iso) -Edition Enterprise -SkipTests"
        $result.ExitCode | Should -Be 0 -Because $result.Text
        (Get-Call $root)[0] | Should -Be 'Update-Tiny11Iso Win11_25H2_French_x64.iso Enterprise iso'
    }

    It 'stops when Update-Tiny11Iso.ps1 fails' {
        $result = Invoke-VmTestScript $root $Exe -Environment @{ FAKE_FAIL = 'Update-Tiny11Iso' }
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'Update-Tiny11Iso.ps1 failed'
        Get-Call $root | Should -Be @('Update-Tiny11Iso Windows11_Client_x64_fr-fr_26300_9457.iso Professional iso')
    }

    It 'asks for a Windows 11 ISO when iso holds none' {
        Get-ChildItem -LiteralPath (Join-Path $root 'repo\iso') -Filter 'Windows11_*.iso' | Remove-Item
        $result = Invoke-VmTestScript $root $Exe
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'No Windows11_\*\.iso'
        $result.Text | Should -Match 'software-download/windows11'
        Get-Call $root | Should -BeNullOrEmpty
    }

    It 'refuses -SkipBuild with -SkipTests' {
        $result = Invoke-VmTestScript $root $Exe -Arguments '-SkipBuild -SkipTests'
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'leave nothing to do'
    }

    It 'with -SkipIso, asks for tiny11-install.iso when it is missing' {
        Remove-Item -LiteralPath (Join-Path $root 'repo\iso\tiny11-install.iso')
        $result = Invoke-VmTestScript $root $Exe -Arguments '-SkipIso'
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'Update-Tiny11Iso\.ps1'
        Get-Call $root | Should -BeNullOrEmpty
    }

    It 'points to Initialize-HyperVHost.ps1 when Packer is missing' {
        Remove-Item -LiteralPath (Join-Path $root 'bin\packer.ps1')
        $result = Invoke-VmTestScript $root $Exe
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'packer not found: run \.\\scripts\\Initialize-HyperVHost\.ps1'
        Get-Call $root | Should -BeNullOrEmpty
    }

    It 'changes nothing with -WhatIf' {
        $vmFolder = Join-Path $root 'previous-vm'
        New-Item -ItemType Directory -Path $vmFolder | Out-Null
        $result = Invoke-VmTestScript $root $Exe -Arguments '-WhatIf' -Environment @{ FAKE_VM = $vmFolder }
        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Call $root | Should -BeNullOrEmpty
        Test-Path -LiteralPath $vmFolder | Should -BeTrue
    }
}
