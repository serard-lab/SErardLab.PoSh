# scripts\lib\Tiny11WorkExclusion.psm1: the temporary exclusions of iso\work that
# Update-Tiny11Iso.ps1 adds and removes. Defender is mocked; the VS Code settings are
# test files.

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $module = 'Tiny11WorkExclusion'
    Import-Module (Join-Path (Get-RepositoryRoot) "scripts\lib\$module.psm1") -Force -DisableNameChecking
    $work = 'C:\code\SErardLab.PoSh\iso\work'
}

Describe 'Tiny11WorkExclusion, Microsoft Defender' {
    BeforeAll {
        # VS Code: a settings file that already ignores the folder, so that it is left alone
        $settings = Join-Path $TestDrive 'settings.json'
        Set-Content -LiteralPath $settings -Value '{ "files.watcherExclude": { "**/iso/work/**": true } }'
    }

    BeforeEach {
        Mock -ModuleName $module Test-Tiny11DefenderAvailable { $true }
        Mock -ModuleName $module Get-MpPreference { [pscustomobject]@{ ExclusionPath = @('D:\other') } }
        Mock -ModuleName $module Add-MpPreference { }
        Mock -ModuleName $module Remove-MpPreference { }
    }

    It 'adds the folder, then removes it' {
        $state = Add-Tiny11WorkExclusion -Path $work -SettingsPath $settings
        $state.DefenderAdded | Should -BeTrue
        Should -Invoke -ModuleName $module Add-MpPreference -Times 1 -Exactly -ParameterFilter { $ExclusionPath -eq $work }

        Remove-Tiny11WorkExclusion $state
        Should -Invoke -ModuleName $module Remove-MpPreference -Times 1 -Exactly -ParameterFilter { $ExclusionPath -eq $work }
    }

    It 'leaves Defender alone when <Name> is already excluded' -ForEach @(
        @{ Name = 'the folder'; Excluded = 'C:\code\SErardLab.PoSh\iso\work\' }
        @{ Name = 'a parent (C:\code)'; Excluded = 'c:\CODE' }
    ) {
        Mock -ModuleName $module Get-MpPreference { [pscustomobject]@{ ExclusionPath = @('D:\other', $Excluded) } }

        $state = Add-Tiny11WorkExclusion -Path $work -SettingsPath $settings
        Remove-Tiny11WorkExclusion $state

        $state.DefenderAdded | Should -BeFalse
        Should -Invoke -ModuleName $module Add-MpPreference -Times 0 -Exactly
        Should -Invoke -ModuleName $module Remove-MpPreference -Times 0 -Exactly
    }

    It 'does not take a sibling folder with the same prefix for a parent' {
        Mock -ModuleName $module Get-MpPreference { [pscustomobject]@{ ExclusionPath = @('C:\code\SErardLab.PoSh\iso\wor') } }
        (Add-Tiny11WorkExclusion -Path $work -SettingsPath $settings).DefenderAdded | Should -BeTrue
    }

    It 'leaves Defender alone when it is not active' {
        Mock -ModuleName $module Test-Tiny11DefenderAvailable { $false }

        $state = Add-Tiny11WorkExclusion -Path $work -SettingsPath $settings
        Remove-Tiny11WorkExclusion $state

        Should -Invoke -ModuleName $module Get-MpPreference -Times 0 -Exactly
        Should -Invoke -ModuleName $module Add-MpPreference -Times 0 -Exactly
        Should -Invoke -ModuleName $module Remove-MpPreference -Times 0 -Exactly
    }

    It 'warns, without failing, when the exclusion cannot be removed' {
        Mock -ModuleName $module Remove-MpPreference { throw 'access denied' }
        $state = Add-Tiny11WorkExclusion -Path $work -SettingsPath $settings

        { Remove-Tiny11WorkExclusion $state -WarningVariable warnings -WarningAction SilentlyContinue } | Should -Not -Throw
    }

    It 'does nothing without a state (Add failed)' {
        { Remove-Tiny11WorkExclusion $null } | Should -Not -Throw
        Should -Invoke -ModuleName $module Remove-MpPreference -Times 0 -Exactly
    }
}

Describe 'Tiny11WorkExclusion, VS Code settings' {
    BeforeAll {
        # PowerShell 7 reads JSON with comments and trailing commas, as VS Code does
        function Test-Ignored([string]$Path) {
            $json = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
            return [bool]$json.'files.watcherExclude'.'**/iso/work/**'
        }
    }

    BeforeEach {
        Mock -ModuleName $module Test-Tiny11DefenderAvailable { $false }
        $vscode = Join-Path $TestDrive "vscode-$([guid]::NewGuid().ToString('N'))"
        $settings = Join-Path $vscode 'settings.json'
    }

    It 'creates the settings file, then removes it with its folder' {
        $state = Add-Tiny11WorkExclusion -Path $work -SettingsPath $settings
        Test-Ignored $settings | Should -BeTrue

        Remove-Tiny11WorkExclusion $state
        $settings | Should -Not -Exist
        $vscode | Should -Not -Exist
    }

    It 'keeps a folder that was already there' {
        New-Item -ItemType Directory -Path $vscode | Out-Null
        $state = Add-Tiny11WorkExclusion -Path $work -SettingsPath $settings
        Remove-Tiny11WorkExclusion $state
        $settings | Should -Not -Exist
        $vscode | Should -Exist
    }

    It 'adds the pattern to <Name>, then restores the file exactly' -ForEach @(
        @{ Name = 'settings without files.watcherExclude'; Text = "{`n    // editor`n    `"editor.tabSize`": 4`n}`n" }
        @{ Name = 'an empty settings object'; Text = "{}`n" }
        @{ Name = 'files.watcherExclude with entries'; Text = "{`n    `"files.watcherExclude`": {`n        `"**/node_modules/**`": true`n    },`n    `"editor.tabSize`": 4`n}`n" }
        @{ Name = 'an empty files.watcherExclude'; Text = "{`n    `"files.watcherExclude`": {}`n}`n" }
        @{ Name = 'a file with CRLF line endings'; Text = "{`r`n    `"editor.tabSize`": 4`r`n}`r`n" }
    ) {
        New-Item -ItemType Directory -Path $vscode | Out-Null
        [IO.File]::WriteAllText($settings, $Text)

        $state = Add-Tiny11WorkExclusion -Path $work -SettingsPath $settings
        Test-Ignored $settings | Should -BeTrue
        $during = [IO.File]::ReadAllText($settings)
        $during | Should -Not -Match ',\s*\}' -Because 'no comma before a closing brace'
        if ($Text.Contains("`r`n")) { $during | Should -Not -Match "[^`r]`n" }
        if ($Text.Contains('node_modules')) { (Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json).'files.watcherExclude'.'**/node_modules/**' | Should -BeTrue }

        Remove-Tiny11WorkExclusion $state
        [IO.File]::ReadAllText($settings) | Should -BeExactly $Text
    }

    It 'leaves a file that already ignores the folder unchanged' {
        New-Item -ItemType Directory -Path $vscode | Out-Null
        $text = "{ `"files.watcherExclude`": { `"**/iso/work/**`": true } }"
        [IO.File]::WriteAllText($settings, $text)

        $state = Add-Tiny11WorkExclusion -Path $work -SettingsPath $settings
        [IO.File]::ReadAllText($settings) | Should -BeExactly $text
        Remove-Tiny11WorkExclusion $state
        [IO.File]::ReadAllText($settings) | Should -BeExactly $text
    }

    It 'removes only the pattern from a file it created and that changed meanwhile' {
        $state = Add-Tiny11WorkExclusion -Path $work -SettingsPath $settings
        $text = [IO.File]::ReadAllText($settings).Replace("`n    }`n}", "`n    },`n    `"editor.tabSize`": 2`n}")
        [IO.File]::WriteAllText($settings, $text)

        Remove-Tiny11WorkExclusion $state
        $settings | Should -Exist
        $json = Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json
        $json.'editor.tabSize' | Should -Be 2
        [bool]$json.'files.watcherExclude'.'**/iso/work/**' | Should -BeFalse
    }
}
