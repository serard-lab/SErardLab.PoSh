BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

    # A repository with the script at its place, a committed file changed since, a new
    # file, an ignored one and a committed file deleted since
    function New-TestRepository([string]$Root) {
        $folder = Join-Path $Root 'test\packer\windows11'
        New-Item -ItemType Directory -Path $folder, (Join-Path $Root 'iso'), (Join-Path $Root 'scripts') -Force | Out-Null
        Copy-Item (Join-Path (Get-RepositoryRoot) 'test\packer\windows11\New-RepositoryArchive.ps1') $folder
        Set-Content -LiteralPath (Join-Path $Root '.gitignore') -Value '/iso/'
        Set-Content -LiteralPath (Join-Path $Root 'scripts\Changed.ps1') -Value 'committed'
        Set-Content -LiteralPath (Join-Path $Root 'scripts\Deleted.ps1') -Value 'committed'
        git -C $Root init --quiet
        git -C $Root add --all
        git -C $Root -c user.name=test -c user.email=test@example.invalid commit --quiet -m initial
        Set-Content -LiteralPath (Join-Path $Root 'scripts\Changed.ps1') -Value 'changed'
        Remove-Item -LiteralPath (Join-Path $Root 'scripts\Deleted.ps1')
        Set-Content -LiteralPath (Join-Path $Root 'scripts\New file.ps1') -Value 'new'
        Set-Content -LiteralPath (Join-Path $Root 'iso\big.iso') -Value 'ignored'
        return (Join-Path $folder 'New-RepositoryArchive.ps1')
    }

    function Get-ZipEntry([string]$Path) {
        $zip = [IO.Compression.ZipFile]::OpenRead($Path)
        try {
            $entries = @{}
            foreach ($entry in $zip.Entries) {
                $reader = New-Object IO.StreamReader $entry.Open()
                try { $entries[$entry.FullName] = $reader.ReadToEnd().Trim() } finally { $reader.Dispose() }
            }
            return $entries
        }
        finally { $zip.Dispose() }
    }
}

Describe 'New-RepositoryArchive.ps1 under <HostName>' -ForEach $hosts {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script = New-TestRepository $root
    }

    AfterEach {
        Clear-ReadOnly $root
    }

    It 'zips the working copy: changes and new files, without ignored or deleted files' {
        $zipPath = Join-Path $TestDrive 'out\repository.zip'
        $result = Invoke-TestProcess -Exe $Exe -Command "& $(ConvertTo-PSLiteral $script) -Destination $(ConvertTo-PSLiteral $zipPath)"
        $result.ExitCode | Should -Be 0 -Because ($result.Output -join "`n")
        $entries = Get-ZipEntry $zipPath
        @($entries.Keys | Sort-Object) | Should -Be @(
            '.gitignore'
            'scripts/Changed.ps1'
            'scripts/New file.ps1'
            'test/packer/windows11/New-RepositoryArchive.ps1'
        )
        $entries['scripts/Changed.ps1'] | Should -Be 'changed'
        Test-Path -LiteralPath "$zipPath.partial" | Should -BeFalse
    }

    It 'writes work\repository.zip next to the script by default, replacing it' {
        $default = Join-Path (Split-Path -Parent $script) 'work\repository.zip'
        New-Item -ItemType Directory -Path (Split-Path -Parent $default) -Force | Out-Null
        Set-Content -LiteralPath $default -Value 'old'
        $result = Invoke-TestProcess -Exe $Exe -Command "& $(ConvertTo-PSLiteral $script)"
        $result.ExitCode | Should -Be 0 -Because ($result.Output -join "`n")
        (Get-ZipEntry $default).Keys | Should -Contain 'scripts/Changed.ps1'
        ($result.Output -join "`n") | Should -Match '4 files of'
    }

    It 'fails outside a git repository' {
        $alone = Join-Path $TestDrive 'alone\test\packer\windows11'
        New-Item -ItemType Directory -Path $alone -Force | Out-Null
        Copy-Item $script $alone
        $result = Invoke-TestProcess -Exe $Exe -Environment @{ GIT_CEILING_DIRECTORIES = $TestDrive } -Command "& $(ConvertTo-PSLiteral (Join-Path $alone 'New-RepositoryArchive.ps1'))"
        $result.ExitCode | Should -Be 1
        ($result.Output -join "`n") | Should -Match 'git ls-files failed'
    }
}
