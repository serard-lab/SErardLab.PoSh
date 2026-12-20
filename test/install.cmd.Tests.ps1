# install.cmd is not run as a whole here (it would elevate and run the bootstrap): the
# tests run its :InstallPwshFromDrive routine on its own, with %ProgramFiles% pointing to
# a test folder.

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $installCmd = [IO.File]::ReadAllText((Join-Path (Get-RepositoryRoot) 'install.cmd'))
    # The label at the start of a line, not the call to it
    $routine = $installCmd.Substring($installCmd.IndexOf("`n:InstallPwshFromDrive") + 1)

    # A zip holding a pwsh.exe stand-in and a file telling which zip it came from
    function New-PwshZip([string]$Folder, [string]$Name, [string]$Checksum) {
        $content = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $content | Out-Null
        Set-Content -LiteralPath (Join-Path $content 'pwsh.exe') -Value 'fake'
        Set-Content -LiteralPath (Join-Path $content 'origin.txt') -Value $Name
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $zip = Join-Path $Folder $Name
        Compress-Archive -Path "$content\*" -DestinationPath $zip
        if (-not $Checksum) { $Checksum = Get-TestFileHash $zip }
        if ($Checksum -ne 'none') { [IO.File]::WriteAllText("$zip.sha256", $Checksum) }
        return $zip
    }

    # Runs the routine as install.cmd would, from a drive whose root is $Drive
    function Invoke-Routine([string]$Drive, [string]$ProgramFiles, [string]$Architecture = 'AMD64') {
        $harness = Join-Path $TestDrive "harness-$([guid]::NewGuid().ToString('N')).cmd"
        $head = @(
            '@echo off'
            "set `"ProgramFiles=$ProgramFiles`""
            "set `"PROCESSOR_ARCHITECTURE=$Architecture`""
            "set `"HERE=$Drive\`""
            'set "PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"'
            'call :InstallPwshFromDrive'
            'exit /b'
            ''
        ) -join "`r`n"
        [IO.File]::WriteAllText($harness, $head + "`r`n" + $routine, [Text.Encoding]::ASCII)
        $output = & cmd.exe /d /c $harness 2>&1 | ForEach-Object { "$_" }
        return ($output -join "`n")
    }
}

Describe 'install.cmd :InstallPwshFromDrive' {
    BeforeEach {
        $base = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $drive = Join-Path $base 'usb'
        $programFiles = Join-Path $base 'Program Files'
        New-Item -ItemType Directory -Path $drive, $programFiles | Out-Null
        $pwshDir = Join-Path $programFiles 'PowerShell\7'
    }

    It 'installs PowerShell 7 from the zip on the drive' {
        New-PwshZip (Join-Path $drive 'PowerShell') 'PowerShell-7.7.1-win-x64.zip' | Out-Null

        $text = Invoke-Routine $drive $programFiles

        $text | Should -Match 'Installing PowerShell 7 from the USB drive'
        Join-Path $pwshDir 'pwsh.exe' | Should -Exist
    }

    It 'picks the zip matching the processor (<Architecture>)' -ForEach @(
        @{ Architecture = 'AMD64'; Expected = 'PowerShell-7.7.1-win-x64.zip' }
        @{ Architecture = 'ARM64'; Expected = 'PowerShell-7.7.1-win-arm64.zip' }
    ) {
        New-PwshZip (Join-Path $drive 'PowerShell') 'PowerShell-7.7.1-win-x64.zip' | Out-Null
        New-PwshZip (Join-Path $drive 'PowerShell') 'PowerShell-7.7.1-win-arm64.zip' | Out-Null

        Invoke-Routine $drive $programFiles $Architecture | Out-Null

        (Get-Content -LiteralPath (Join-Path $pwshDir 'origin.txt')) | Should -Be $Expected
    }

    It 'ignores a zip whose checksum does not match, leaving nothing behind' {
        New-PwshZip (Join-Path $drive 'PowerShell') 'PowerShell-7.7.1-win-x64.zip' ('0' * 64) | Out-Null

        $text = Invoke-Routine $drive $programFiles

        $text | Should -Match 'Checksum mismatch'
        $pwshDir | Should -Not -Exist
    }

    It 'ignores a zip without its .sha256 file' {
        New-PwshZip (Join-Path $drive 'PowerShell') 'PowerShell-7.7.1-win-x64.zip' 'none' | Out-Null

        $text = Invoke-Routine $drive $programFiles

        $text | Should -BeNullOrEmpty
        $pwshDir | Should -Not -Exist
    }

    It 'does nothing when the drive holds no zip' {
        $text = Invoke-Routine $drive $programFiles

        $text | Should -BeNullOrEmpty
        $pwshDir | Should -Not -Exist
    }

    It 'cleans up when the archive cannot be extracted' {
        $folder = Join-Path $drive 'PowerShell'
        New-Item -ItemType Directory -Path $folder | Out-Null
        $zip = Join-Path $folder 'PowerShell-7.7.1-win-x64.zip'
        Set-Content -LiteralPath $zip -Value 'not a zip'
        [IO.File]::WriteAllText("$zip.sha256", (Get-TestFileHash $zip))

        $text = Invoke-Routine $drive $programFiles

        $text | Should -Match 'Extraction failed'
        $pwshDir | Should -Not -Exist
    }
}

Describe 'install.cmd' {
    It 'restarts itself as administrator when needed' {
        $installCmd | Should -Match 'net session >nul 2>&1 \|\|'
        $installCmd | Should -Match '-Verb RunAs'
    }

    It 'prefers the installed pwsh, and runs the bootstrap from main' {
        $installCmd | Should -Match ([regex]::Escape('set "PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"'))
        $installCmd | Should -Match ([regex]::Escape("Invoke-RestMethod 'https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/main/bootstrap.ps1'"))
    }
}
