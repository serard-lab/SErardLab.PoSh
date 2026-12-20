# Update-Windows.ps1 installs updates and reboots: only its checks, made before it
# touches anything, are run here.

BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
        IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
}

Describe 'Update-Windows.ps1 under <HostName>' -ForEach $hosts {
    It 'refuses to run without administrator rights' -Skip:$isAdmin {
        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Update-Windows.ps1'

        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'Administrator rights required'
    }

    It 'stops before any change when the resume script does not exist' -Skip:(-not $isAdmin) {
        $missing = Join-Path $TestDrive 'missing.ps1'

        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Update-Windows.ps1' -Arguments "-ResumeScript $(ConvertTo-PSLiteral $missing)"

        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'Resume script not found'
        Get-ScheduledTask -TaskPath '\SErardLab.PoSh\' -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}

Describe 'Update-Windows.ps1 defaults' {
    It 'allows at most <Expected> passes and waits <Delay> s before rebooting' -ForEach @(@{ Expected = 10; Delay = 30 }) {
        Get-ScriptParameterDefault -Path 'scripts\Update-Windows.ps1' -Name 'MaxPasses' | Should -Be $Expected
        Get-ScriptParameterDefault -Path 'scripts\Update-Windows.ps1' -Name 'RebootDelay' | Should -Be $Delay
    }
}
