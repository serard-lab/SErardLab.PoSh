# test\packer\windows11\provision\Test-Installation.ps1 runs in the Vagrant copy of the
# test VM, against a machine the bootstrap set up. Here, only how it reads the lists of
# the repository: the winget packages, the VS Code extensions and the repositories.

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $repo = Get-RepositoryRoot
    $script = 'test\packer\windows11\provision\Test-Installation.ps1'
    . ([scriptblock]::Create((Get-ScriptFunctionText $script -Name 'Get-WingetPackageId', 'Get-ScriptDefault', 'Get-ExtensionId')))
}

Describe 'Test-Installation.ps1 lists' {
    It 'reads every package of Install-WingetApps.ps1, and nothing from its comments' {
        $ids = Get-WingetPackageId (Join-Path $repo 'scripts\Install-WingetApps.ps1')
        # The lines '<id>' = '<version>' of the table, up to its closing brace
        $text = Get-Content -LiteralPath (Join-Path $repo 'scripts\Install-WingetApps.ps1') -Raw
        $block = [regex]::Match($text, '(?s)\$packages = \[ordered\]@\{(.*?)\n\}').Groups[1].Value
        $lines = @($block -split '\n' | Where-Object { $_ -match "^\s+'[^']+'\s+=\s+'[^']+'" })
        $ids.Count | Should -Be $lines.Count
        $ids | Should -Contain 'Git.Git'
        $ids | Should -Contain 'Microsoft.VisualStudio.Community'
        $ids | Should -Not -Contain 'Microsoft.PowerShell'
    }

    It 'reads a $packages table of a script' {
        $file = Join-Path $TestDrive 'Install.ps1'
        Set-Content -LiteralPath $file -Value @'
$other = @{ 'Not.This' = '1' }
$packages = [ordered]@{
    'A.B' = '1.0'   # comment
    # 'C.D' = '2.0'
    'E.F' = '3.0'
}
'@
        Get-WingetPackageId $file | Should -Be @('A.B', 'E.F')
    }

    It 'reads the default repositories of Clone-Repositories.ps1' {
        $names = Get-ScriptDefault (Join-Path $repo 'scripts\Clone-Repositories.ps1') 'Repositories'
        $names | Should -Contain 'SErardLab.PoSh'
        $names.Count | Should -BeGreaterThan 1
    }

    It 'reads extension identifiers in lower case, without versions or comments' {
        $file = Join-Path $TestDrive 'extensions.txt'
        Set-Content -LiteralPath $file -Value @('# comment', '', 'ms-vscode.PowerShell@2026.1.0', '  GitHub.copilot@1.2  ')
        Get-ExtensionId $file | Should -Be @('ms-vscode.powershell', 'github.copilot')
        @(Get-ExtensionId (Join-Path $repo 'data\vscode-extensions.txt')).Count | Should -BeGreaterThan 0
    }
}
