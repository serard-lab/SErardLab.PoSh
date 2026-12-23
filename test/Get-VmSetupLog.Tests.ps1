# test\packer\windows11\Get-VmSetupLog.ps1 copies the Windows Setup logs from the disk of
# the Packer VM. Here the Hyper-V and Storage cmdlets are functions defined before the
# script runs, and the "mounted disk" is a test folder given a drive letter with subst.

BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $script = Join-Path (Get-RepositoryRoot) 'test\packer\windows11\Get-VmSetupLog.ps1'

    # The VM exists when FAKE_VM_STATE is set; its disk's partition 3 is FAKE_LETTER
    $fakes = @'
function Get-VM {
    param($Name)
    if ($env:FAKE_VM_STATE) {
        [pscustomobject]@{ Name = $Name; State = $env:FAKE_VM_STATE; HardDrives = @([pscustomobject]@{ Path = 'C:\vm\disk.vhdx' }) }
    }
}
function Stop-VM { param($Name, [switch]$TurnOff, [switch]$Force) Add-Content -LiteralPath $env:FAKE_LOG -Value "Stop-VM $Name" }
function Mount-VHD { param($Path, [switch]$ReadOnly, [switch]$Passthru) Add-Content -LiteralPath $env:FAKE_LOG -Value "Mount-VHD $Path ReadOnly=$ReadOnly"; [pscustomobject]@{ Path = $Path } }
function Get-Disk { param([Parameter(ValueFromPipeline)]$InputObject) process { [pscustomobject]@{ Number = 9 } } }
function Get-Partition {
    param([Parameter(ValueFromPipeline)]$InputObject)
    process {
        [pscustomobject]@{ PartitionNumber = 1; DriveLetter = [char]0 }
        [pscustomobject]@{ PartitionNumber = 3; DriveLetter = [char]$env:FAKE_LETTER }
    }
}
function Dismount-VHD { param($Path) Add-Content -LiteralPath $env:FAKE_LOG -Value "Dismount-VHD $Path" }
'@

    function Invoke-SetupLog([string]$Exe, [string]$Arguments, [hashtable]$Environment) {
        $variables = @{ FAKE_LOG = (Join-Path $TestDrive 'log.txt'); FAKE_VM_STATE = $null; FAKE_LETTER = $null }
        foreach ($name in $Environment.Keys) { $variables[$name] = $Environment[$name] }
        return Invoke-TestProcess -Exe $Exe -Environment $variables -Command "$fakes`n& $(ConvertTo-PSLiteral $script) $Arguments"
    }
}

Describe 'Get-VmSetupLog.ps1 under <HostName>' -ForEach $hosts {
    BeforeEach {
        Remove-Item -LiteralPath (Join-Path $TestDrive 'log.txt') -ErrorAction SilentlyContinue
        $volume = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $volume 'Windows\Panther\UnattendGC'), (Join-Path $volume '$WINDOWS.~BT\Sources\Panther') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $volume 'Windows\Panther\setupact.log') -Value @('2026-12-22 Info all good', '2026-12-22 Error [Shell Unattend] bad answer [0x80220005]')
        Set-Content -LiteralPath (Join-Path $volume 'Windows\Panther\setuperr.log') -Value 'Windows could not parse the answer file'
        Set-Content -LiteralPath (Join-Path $volume 'Windows\Panther\UnattendGC\setupact.log') -Value 'first sign-in'
        Set-Content -LiteralPath (Join-Path $volume '$WINDOWS.~BT\Sources\Panther\setupact.log') -Value 'WinPE copy'
        $drive = Mount-SubstDrive $volume
        $destination = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    }

    AfterEach {
        subst.exe $drive /D 2>$null | Out-Null
    }

    It 'turns the VM off with -Force, copies the Panther folders read-only and shows the errors' {
        $result = Invoke-SetupLog $Exe "-Force -Destination $(ConvertTo-PSLiteral $destination)" @{ FAKE_VM_STATE = 'Running'; FAKE_LETTER = $drive.Substring(0, 1) }
        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Content -LiteralPath (Join-Path $TestDrive 'log.txt') | Should -Be @(
            'Stop-VM tiny11-serardlab'
            'Mount-VHD C:\vm\disk.vhdx ReadOnly=True'
            'Dismount-VHD C:\vm\disk.vhdx'
        )
        Test-Path -LiteralPath (Join-Path $destination 'partition3\Windows\Panther\setuperr.log') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $destination 'partition3\Windows\Panther\UnattendGC\setupact.log') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $destination 'partition3\$WINDOWS.~BT\Sources\Panther\setupact.log') | Should -BeTrue
        $result.Text | Should -Match 'Windows could not parse the answer file'
        $result.Text | Should -Match 'bad answer \[0x80220005\]'
        $result.Text | Should -Not -Match 'all good'
    }

    It 'leaves a running VM alone without -Force, and says how to read the logs in its memory' {
        $result = Invoke-SetupLog $Exe "-Destination $(ConvertTo-PSLiteral $destination)" @{ FAKE_VM_STATE = 'Running'; FAKE_LETTER = $drive.Substring(0, 1) }
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'X:\\Windows\\Panther\\setuperr\.log'
        Test-Path -LiteralPath (Join-Path $TestDrive 'log.txt') | Should -BeFalse
    }

    It 'says when the disk holds no log (Setup failed in WinPE)' {
        Remove-Item -LiteralPath (Join-Path $volume 'Windows'), (Join-Path $volume '$WINDOWS.~BT') -Recurse -Force
        $result = Invoke-SetupLog $Exe "-Destination $(ConvertTo-PSLiteral $destination)" @{ FAKE_VM_STATE = 'Off'; FAKE_LETTER = $drive.Substring(0, 1) }
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'No Windows Setup log on the disk'
        (Get-Content -LiteralPath (Join-Path $TestDrive 'log.txt'))[-1] | Should -Be 'Dismount-VHD C:\vm\disk.vhdx'
    }

    It 'fails when the VM does not exist' {
        $result = Invoke-SetupLog $Exe "-Destination $(ConvertTo-PSLiteral $destination)" @{}
        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'No VM tiny11-serardlab'
    }
}
