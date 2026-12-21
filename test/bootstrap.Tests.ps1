BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    # The bootstrap's functions only: the script itself is never run here
    . ([scriptblock]::Create((Get-ScriptFunctionText -Path 'bootstrap.ps1')))
}

Describe 'Get-PwshVersion' {
    It 'returns the version of a pwsh executable' {
        $expected = [version]($PSVersionTable.PSVersion.ToString() -split '-')[0]
        Get-PwshVersion (Get-PwshPath) | Should -Be $expected
    }

    It 'returns nothing when the executable does not exist' {
        Get-PwshVersion (Join-Path $TestDrive 'nowhere\pwsh.exe') | Should -BeNullOrEmpty
        Get-PwshVersion '' | Should -BeNullOrEmpty
    }
}

Describe 'Install-LatestPwsh' {
    BeforeAll {
        $tag  = '9.9.9'
        $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
        $assetName = "PowerShell-$tag-win-$arch.zip"

        # Fake release: a zip holding pwsh.exe and a marker file
        $content = Join-Path $TestDrive 'zip-content'
        New-Item -ItemType Directory -Path $content | Out-Null
        Set-Content -LiteralPath (Join-Path $content 'pwsh.exe') -Value 'fake'
        Set-Content -LiteralPath (Join-Path $content 'new-version.txt') -Value $tag
        $fakeZip = Join-Path $TestDrive 'fake.zip'
        Compress-Archive -Path "$content\*" -DestinationPath $fakeZip
        $fakeHash = (Get-FileHash -LiteralPath $fakeZip -Algorithm SHA256).Hash.ToLowerInvariant()

        function New-FakeRelease([switch]$WithoutZip) {
            $assets = @([pscustomobject]@{ name = 'hashes.sha256'; browser_download_url = 'https://example.invalid/hashes.sha256' })
            if (-not $WithoutZip) {
                $assets += [pscustomobject]@{ name = $assetName; browser_download_url = "https://example.invalid/$assetName" }
            }
            return [pscustomobject]@{ tag_name = "v$tag"; assets = $assets }
        }
    }

    BeforeEach {
        $pwshDir = Join-Path $TestDrive 'Program Files\PowerShell\7'
        foreach ($dir in $pwshDir, "$pwshDir.new", "$pwshDir.old") {
            if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
        }
        $checksum = $fakeHash

        Mock Invoke-RestMethod { New-FakeRelease }
        Mock Invoke-WebRequest {
            if ($Uri -like '*.zip') { Copy-Item -LiteralPath $fakeZip -Destination $OutFile }
            else {
                # Like the real file: UTF-16, "<sha256> *<file name>" lines
                Set-Content -LiteralPath $OutFile -Encoding Unicode -Value @(
                    "$('0' * 64) *PowerShell-$tag-win-other.zip"
                    "$checksum *$assetName"
                )
            }
        }
        # Version of the installed copy, from its marker files
        Mock Get-PwshVersion {
            if (Test-Path -LiteralPath (Join-Path $pwshDir 'new-version.txt')) { return [version]$tag }
            if (Test-Path -LiteralPath (Join-Path $pwshDir 'pwsh.exe')) { return [version]'7.0.0' }
            return $null
        }
        Mock Add-MachinePath { }
        Mock New-PwshShortcut { }
    }

    It 'installs the latest release when PowerShell 7 is missing' {
        Install-LatestPwsh

        Join-Path $pwshDir 'pwsh.exe' | Should -Exist
        Join-Path $pwshDir 'new-version.txt' | Should -Exist
        "$pwshDir.new" | Should -Not -Exist
        "$pwshDir.old" | Should -Not -Exist
        Should -Invoke Add-MachinePath -Times 1 -Exactly -ParameterFilter { $Folder -eq $pwshDir }
        Should -Invoke New-PwshShortcut -Times 1 -Exactly -ParameterFilter { $Exe -eq (Join-Path $pwshDir 'pwsh.exe') }
    }

    It 'upgrades an older version, replacing its folder' {
        New-Item -ItemType Directory -Path $pwshDir | Out-Null
        Set-Content -LiteralPath (Join-Path $pwshDir 'pwsh.exe') -Value 'old'
        Set-Content -LiteralPath (Join-Path $pwshDir 'old-file.txt') -Value 'old'

        Install-LatestPwsh

        Join-Path $pwshDir 'new-version.txt' | Should -Exist
        Join-Path $pwshDir 'old-file.txt' | Should -Not -Exist
        "$pwshDir.old" | Should -Not -Exist
    }

    It 'downloads nothing when the latest version is installed' {
        New-Item -ItemType Directory -Path $pwshDir | Out-Null
        Set-Content -LiteralPath (Join-Path $pwshDir 'new-version.txt') -Value $tag

        Install-LatestPwsh

        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
        Should -Invoke Add-MachinePath -Times 0 -Exactly
    }

    It 'refuses a zip whose checksum does not match, and keeps the current installation' {
        New-Item -ItemType Directory -Path $pwshDir | Out-Null
        Set-Content -LiteralPath (Join-Path $pwshDir 'pwsh.exe') -Value 'old'
        $checksum = 'f' * 64

        { Install-LatestPwsh } | Should -Throw '*Checksum mismatch*'

        Join-Path $pwshDir 'pwsh.exe' | Should -Exist
        Join-Path $pwshDir 'new-version.txt' | Should -Not -Exist
        "$pwshDir.new" | Should -Not -Exist
        Should -Invoke Add-MachinePath -Times 0 -Exactly
    }

    It 'fails when the release has no zip for this architecture' {
        Mock Invoke-RestMethod { New-FakeRelease -WithoutZip }

        { Install-LatestPwsh } | Should -Throw "*$assetName*"
        $pwshDir | Should -Not -Exist
    }
}

Describe 'Add-MachinePath' -Tag 'System' -Skip:(-not (Test-DisposableMachine)) {
    BeforeAll {
        $key = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
        $regKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($key)
        $original = $regKey.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
        $regKey.Close()
    }
    AfterAll {
        $regKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($key, $true)
        $regKey.SetValue('Path', $original, 'ExpandString')
        $regKey.Close()
    }

    It 'adds a folder once, keeping the other entries unexpanded' {
        $folder = Join-Path $TestDrive 'bin'
        Add-MachinePath $folder
        Add-MachinePath $folder

        $regKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($key)
        $value = $regKey.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
        $kind = $regKey.GetValueKind('Path')
        $regKey.Close()

        @($value -split ';' | Where-Object { $_ -eq $folder }).Count | Should -Be 1
        $value | Should -BeLike "$($original.TrimEnd(';'))*"
        $kind | Should -Be 'ExpandString'
    }
}

Describe 'Install-LatestPwsh, real download under Windows PowerShell 5.1' -Tag 'Network' -Skip:(Test-MutationRun) {
    It 'installs the latest PowerShell 7 into a folder, then finds it up to date' {
        $target = Join-Path $TestDrive 'PowerShell\7'
        $bootstrap = Join-Path (Get-RepositoryRoot) 'bootstrap.ps1'
        $command = @"
`$ErrorActionPreference = 'Stop'
`$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
`$ast = [Management.Automation.Language.Parser]::ParseFile($(ConvertTo-PSLiteral $bootstrap), [ref]`$null, [ref]`$null)
`$ast.FindAll({ `$args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, `$false) | ForEach-Object { . ([scriptblock]::Create(`$_.Extent.Text)) }
function Add-MachinePath(`$Folder) { }
function New-PwshShortcut(`$Exe) { }
`$pwshDir = $(ConvertTo-PSLiteral $target)
Install-LatestPwsh
Install-LatestPwsh
"@
        $result = Invoke-TestProcess -Exe (Get-WindowsPowerShellPath) -Command $command

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'Installing PowerShell'
        $result.Text | Should -Match 'already installed'
        $version = & (Join-Path $target 'pwsh.exe') -NoProfile -Command '$PSVersionTable.PSVersion.Major'
        [int]$version | Should -BeGreaterOrEqual 7
    }
}
