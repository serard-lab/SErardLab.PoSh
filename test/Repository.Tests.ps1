BeforeDiscovery {
    $root = Split-Path -Parent $PSScriptRoot
    $scriptFiles = @(Get-ChildItem -LiteralPath $root -Recurse -File -Include *.ps1, *.psm1 |
        Where-Object { $_.FullName -notmatch '\\(\.git|iso|test\\packer\\windows11\\(work|iso|output|box|logs|\.vagrant))\\' } |
        ForEach-Object { @{ Name = $_.FullName.Substring($root.Length + 1); FullName = $_.FullName } })
    $setupScripts = @(Get-ChildItem -LiteralPath (Join-Path $root 'scripts') -Filter *.ps1 |
        ForEach-Object { @{ Name = $_.Name } })
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $root = Get-RepositoryRoot
}

Describe 'PowerShell files' {
    It '<Name> parses without errors in PowerShell 7' -ForEach $scriptFiles {
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($FullName, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }

    It 'every file parses without errors in Windows PowerShell 5.1' {
        $files = (Get-ChildItem -LiteralPath $root -Recurse -File -Include *.ps1, *.psm1 |
            Where-Object { $_.FullName -notmatch '\\(\.git|iso|test\\packer\\windows11\\(work|iso|output|box|logs|\.vagrant))\\' } |
            ForEach-Object { ConvertTo-PSLiteral $_.FullName }) -join ', '
        $files | Should -Not -BeNullOrEmpty
        $result = Invoke-TestProcess -Exe (Get-WindowsPowerShellPath) -Command @"
foreach (`$file in @($files)) {
    `$errors = `$null
    [void][Management.Automation.Language.Parser]::ParseFile(`$file, [ref]`$null, [ref]`$errors)
    foreach (`$e in `$errors) { Write-Output ("{0}:{1}: {2}" -f `$file, `$e.Extent.StartLineNumber, `$e.Message) }
}
"@
        $result.Text | Should -BeNullOrEmpty
        $result.ExitCode | Should -Be 0
    }

    # Windows PowerShell 5.1 reads a file without BOM as ANSI: any non-ASCII character
    # needs a UTF-8 BOM
    It '<Name> is ASCII, or UTF-8 with BOM' -ForEach $scriptFiles {
        $bytes = [IO.File]::ReadAllBytes($FullName)
        $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
        if (-not $hasBom) {
            @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0 -Because 'a file without BOM must be plain ASCII'
        }
    }
}

Describe 'Line endings' {
    It '<_> uses CRLF only, and is ASCII' -ForEach @('install.cmd') {
        $text = [IO.File]::ReadAllText((Join-Path $root $_))
        $text | Should -Not -Match "[^`r]`n" -Because 'cmd.exe misreads LF line endings'
        $text | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'text files other than .cmd use LF only' {
        $withCr = Get-ChildItem -LiteralPath $root -Recurse -File -Include *.ps1, *.psm1, *.md, *.yml, *.vsconfig, *.txt, *.json, .gitattributes, .gitignore |
            Where-Object { $_.FullName -notmatch '\\(\.git|test\\results|iso|test\\packer\\windows11\\(work|iso|output|box|logs|\.vagrant))\\' -and [IO.File]::ReadAllText($_.FullName).Contains("`r") } |
            ForEach-Object { $_.Name }
        $withCr | Should -BeNullOrEmpty
    }
}

Describe 'Branches' {
    # The setup is installed from main; only Clone-Repositories.ps1 checks out develop
    It '<_> downloads the bootstrap from main' -ForEach @('install.cmd', 'bootstrap.ps1', 'scripts\Copy-InstallerToUsb.ps1') {
        $text = [IO.File]::ReadAllText((Join-Path $root $_))
        $text | Should -Match ([regex]::Escape('raw.githubusercontent.com/serard-lab/SErardLab.PoSh/main/bootstrap.ps1'))
        $text | Should -Not -Match ([regex]::Escape('SErardLab.PoSh/develop/'))
    }

    It 'bootstrap.ps1 downloads the scripts from main by default' {
        Get-ScriptParameterDefault -Path 'bootstrap.ps1' -Name 'Branch' | Should -Be 'main'
    }

    It 'Clone-Repositories.ps1 checks out develop by default' {
        Get-ScriptParameterDefault -Path 'scripts\Clone-Repositories.ps1' -Name 'Branch' | Should -Be 'develop'
    }
}

Describe 'bootstrap.ps1' {
    It 'runs only scripts that exist' {
        $text = [IO.File]::ReadAllText((Join-Path $root 'bootstrap.ps1'))
        $names = [regex]::Matches($text, "'([A-Za-z]+-[A-Za-z]+)(\.ps1)?'") | ForEach-Object { $_.Groups[1].Value } |
            Where-Object { $_ -match '^(Update|Install|Register|Initialize|Clone|Enable|Fix)-' } | Sort-Object -Unique
        $names | Should -Not -BeNullOrEmpty
        foreach ($name in $names) {
            Join-Path $root "scripts\$name.ps1" | Should -Exist -Because "bootstrap.ps1 runs $name.ps1"
        }
    }
}

Describe 'Visual Studio configurations' {
    It '<_> is a Visual Studio Installer configuration' -ForEach @('visual-studio-build-tools-2022.vsconfig', 'visual-studio-community-2026.vsconfig') {
        $config = Get-Content -LiteralPath (Join-Path $root "data\$_") -Raw | ConvertFrom-Json
        $config.version | Should -Be '1.0'
        @($config.components).Count | Should -BeGreaterThan 0
        @($config.components | Where-Object { $_ -like 'Microsoft.VisualStudio.Workload.*' }).Count | Should -BeGreaterThan 0
    }
}

Describe 'VS Code extension lists' {
    It '<_> holds one <publisher>.<name>@<version> per line' -ForEach @('vscode-extensions.txt', 'vscode-insiders-extensions.txt') {
        $entries = @(Get-Content -LiteralPath (Join-Path $root "data\$_") | Where-Object { $_.Trim() -and -not $_.StartsWith('#') })
        $entries.Count | Should -BeGreaterThan 0
        $entries | Where-Object { $_ -notmatch '^[\w-]+\.[\w-]+@\S+$' } | Should -BeNullOrEmpty
    }
}

Describe 'Start menu pins' {
    It 'start-pins.json lists the pins of start2.bin' {
        Join-Path $root 'data\start2.bin' | Should -Exist
        $pins = (Get-Content -LiteralPath (Join-Path $root 'data\start-pins.json') -Raw | ConvertFrom-Json).pinnedList
        @($pins).Count | Should -BeGreaterThan 0
        foreach ($pin in $pins) {
            @($pin.PSObject.Properties.Name | Where-Object { $_ -in 'desktopAppLink', 'packagedAppId' }).Count | Should -Be 1
        }
    }
}

Describe 'Taskbar links' {
    It 'taskbar-links.json lists links with a unique name and an https url' {
        $links = @((Get-Content -LiteralPath (Join-Path $root 'data\taskbar-links.json') -Raw | ConvertFrom-Json).links)
        $links.Count | Should -BeGreaterThan 0
        foreach ($link in $links) {
            $link.name | Should -Not -BeNullOrEmpty
            $link.url | Should -Match '^https://'
        }
        @($links.name | Select-Object -Unique).Count | Should -Be $links.Count
    }
}

Describe 'README' {
    It 'documents <Name>' -ForEach $setupScripts {
        [IO.File]::ReadAllText((Join-Path $root 'README.md')) | Should -Match ([regex]::Escape($Name))
    }
}
