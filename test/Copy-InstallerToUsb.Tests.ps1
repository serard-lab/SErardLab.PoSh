# The tests always pass -Drive, with a subst drive letter pointing to a test folder:
# without -Drive, the script would pick the real Windows install USB drive, if plugged in.

BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $repo = Get-RepositoryRoot

    $media = Join-Path $TestDrive 'media'
    New-Item -ItemType Directory -Path $media | Out-Null
    $drive = Mount-SubstDrive $media
    $root = "$drive\"
    $unattend = Join-Path $root 'autounattend.xml'

    $ns = @{ u = 'urn:schemas-microsoft-com:unattend' }
    $commandsXPath = "/u:unattend/u:settings[@pass='oobeSystem']/u:component[@name='Microsoft-Windows-Shell-Setup']/u:FirstLogonCommands/u:SynchronousCommand"

    # Empties the drive, then makes it look like Windows install media (or not)
    function Reset-Media([switch]$NotWindowsMedia) {
        Get-ChildItem -LiteralPath $media -Force | Remove-Item -Recurse -Force
        if (-not $NotWindowsMedia) {
            Set-Content -LiteralPath (Join-Path $media 'setup.exe') -Value 'fake'
            New-Item -ItemType Directory -Path (Join-Path $media 'sources') | Out-Null
            Set-Content -LiteralPath (Join-Path $media 'sources\boot.wim') -Value 'fake'
        }
    }

    # The first sign-in commands, as plain objects (an XmlElement in a pipeline would be
    # unrolled into its child elements)
    function Get-FirstLogonCommand {
        foreach ($match in @(Select-Xml -LiteralPath $unattend -XPath $commandsXPath -Namespace $ns)) {
            [pscustomobject]@{
                Order       = $match.Node.Order
                CommandLine = $match.Node.CommandLine
                Description = $match.Node.Description
            }
        }
    }

    function Get-OurCommand {
        return @(Get-FirstLogonCommand | Where-Object { $_.Description -like 'SErardLab.PoSh setup*' })
    }

    # An autounattend.xml with settings of its own and two first sign-in commands
    $existingXml = @'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="specialize">
    <component name="Microsoft-Windows-Deployment" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <RunSynchronous />
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <OOBE><HideEULAPage>true</HideEULAPage></OOBE>
      <FirstLogonCommands>
        <SynchronousCommand wcm:action="add"><Order>1</Order><CommandLine>cmd /c one</CommandLine><Description>one</Description></SynchronousCommand>
        <SynchronousCommand wcm:action="add"><Order>2</Order><CommandLine>cmd /c two</CommandLine><Description>two</Description></SynchronousCommand>
      </FirstLogonCommands>
    </component>
  </settings>
</unattend>
'@
}

AfterAll {
    subst.exe $drive /d | Out-Null
}

Describe 'Copy-InstallerToUsb.ps1 under <HostName>' -ForEach $hosts {
    BeforeAll {
        function Invoke-Copy([string]$Arguments = '') {
            return Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Copy-InstallerToUsb.ps1' `
                -Arguments "-Drive $drive -SkipPowerShell $Arguments"
        }
    }

    BeforeEach { Reset-Media }

    It 'copies install.cmd unchanged and creates a minimal autounattend.xml' {
        $result = Invoke-Copy

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-TestFileHash (Join-Path $root 'install.cmd') | Should -Be (Get-TestFileHash (Join-Path $repo 'install.cmd'))
        "$unattend.bak" | Should -Not -Exist

        $ours = Get-OurCommand
        $ours.Count | Should -Be 1
        $ours[0].Order | Should -Be '1'
        $ours[0].CommandLine | Should -Match 'install\.cmd'
        $ours[0].CommandLine | Should -Match ([regex]::Escape('SErardLab.PoSh/main/bootstrap.ps1'))
    }

    It 'adds its command after the existing ones and keeps the rest, with a backup' {
        [IO.File]::WriteAllText($unattend, $existingXml)

        $result = Invoke-Copy

        $result.ExitCode | Should -Be 0 -Because $result.Text
        [IO.File]::ReadAllText("$unattend.bak") | Should -BeExactly $existingXml
        $commands = @(Get-FirstLogonCommand)
        $commands.Count | Should -Be 3
        ($commands | ForEach-Object { $_.Description }) | Should -Contain 'one'
        ($commands | ForEach-Object { $_.Description }) | Should -Contain 'two'
        (Get-OurCommand)[0].Order | Should -Be '3'
        $text = [IO.File]::ReadAllText($unattend)
        $text | Should -Match 'pass="specialize"'
        $text | Should -Match '<HideEULAPage>true</HideEULAPage>'
    }

    It 'moves the component tiny11maker leaves outside any settings pass into the specialize pass' {
        # tiny11maker's autounattend.xml, abridged
        [IO.File]::WriteAllText($unattend, @'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
    <settings pass="oobeSystem">
        <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <OOBE><HideOnlineAccountScreens>true</HideOnlineAccountScreens></OOBE>
        </component>
    </settings>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
        <ConfigureChatAutoInstall>false</ConfigureChatAutoInstall>
    </component>
    <settings pass="windowsPE">
        <component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" />
    </settings>
</unattend>
'@)
        $result = Invoke-Copy
        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'moved into the specialize pass'
        @(Select-Xml -LiteralPath $unattend -XPath '/u:unattend/u:component' -Namespace $ns).Count | Should -Be 0
        $moved = @(Select-Xml -LiteralPath $unattend -Namespace $ns `
            -XPath "/u:unattend/u:settings[@pass='specialize']/u:component[@name='Microsoft-Windows-Shell-Setup']/u:ConfigureChatAutoInstall")
        $moved.Count | Should -Be 1
        $moved[0].Node.InnerText | Should -Be 'false'
        @(Select-Xml -LiteralPath $unattend -XPath "/u:unattend/u:settings[@pass='windowsPE']/u:component" -Namespace $ns).Count | Should -Be 1
        @(Get-OurCommand).Count | Should -Be 1

        # Run again: nothing left to move
        $again = Invoke-Copy
        $again.Text | Should -Not -Match 'moved into the specialize pass'
        $again.Text | Should -Match 'already up to date'
    }

    It 'merges the stray component into a specialize component of the same name' {
        [IO.File]::WriteAllText($unattend, @'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
        <ConfigureChatAutoInstall>false</ConfigureChatAutoInstall>
        <ComputerName>FROM-STRAY</ComputerName>
    </component>
    <settings pass="specialize">
        <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <ComputerName>KEPT</ComputerName>
        </component>
    </settings>
</unattend>
'@)
        $result = Invoke-Copy
        $result.ExitCode | Should -Be 0 -Because $result.Text
        $shell = @(Select-Xml -LiteralPath $unattend -Namespace $ns `
            -XPath "/u:unattend/u:settings[@pass='specialize']/u:component[@name='Microsoft-Windows-Shell-Setup']")
        $shell.Count | Should -Be 1
        $shell[0].Node.ComputerName | Should -Be 'KEPT'
        $shell[0].Node.ConfigureChatAutoInstall | Should -Be 'false'
    }

    It 'writes UTF-8 without BOM, with CRLF line endings' {
        Invoke-Copy | Out-Null

        $bytes = [IO.File]::ReadAllBytes($unattend)
        $bytes[0] | Should -Not -Be 0xEF
        [Text.Encoding]::UTF8.GetString($bytes) | Should -Not -Match "[^`r]`n"
    }

    It 'changes nothing when run again' {
        [IO.File]::WriteAllText($unattend, $existingXml)
        Invoke-Copy | Out-Null
        $before = Get-TestFileHash $unattend

        $result = Invoke-Copy

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-TestFileHash $unattend | Should -Be $before
        @(Get-OurCommand).Count | Should -Be 1
        ([regex]::Matches($result.Text, 'already up to date')).Count | Should -Be 2
        [IO.File]::ReadAllText("$unattend.bak") | Should -BeExactly $existingXml
    }

    It 'never overwrites an existing backup' {
        [IO.File]::WriteAllText($unattend, $existingXml)
        [IO.File]::WriteAllText("$unattend.bak", 'first backup')

        Invoke-Copy | Out-Null

        [IO.File]::ReadAllText("$unattend.bak") | Should -BeExactly 'first backup'
    }

    It 'leaves autounattend.xml alone with -SkipAutounattend' {
        [IO.File]::WriteAllText($unattend, $existingXml)

        $result = Invoke-Copy '-SkipAutounattend'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Join-Path $root 'install.cmd' | Should -Exist
        [IO.File]::ReadAllText($unattend) | Should -BeExactly $existingXml
    }

    It 'changes nothing with -WhatIf' {
        $result = Invoke-Copy '-WhatIf'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Join-Path $root 'install.cmd' | Should -Not -Exist
        $unattend | Should -Not -Exist
    }

    It 'refuses a drive that is not Windows install media, unless -Force' {
        Reset-Media -NotWindowsMedia

        $refused = Invoke-Copy
        $refused.ExitCode | Should -Be 1
        $refused.Text | Should -Match 'does not look like Windows install media'
        Join-Path $root 'install.cmd' | Should -Not -Exist

        $forced = Invoke-Copy '-Force'
        $forced.ExitCode | Should -Be 0 -Because $forced.Text
        Join-Path $root 'install.cmd' | Should -Exist
    }

    It 'refuses an invalid drive' {
        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Copy-InstallerToUsb.ps1' -Arguments "-Drive 'not-a-drive' -SkipPowerShell"

        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'Invalid drive'
    }

    # -Path: the content of an ISO copied to a folder (New-InstallerIso.ps1)
    It 'works on a folder with -Path, the same way as on a drive' {
        [IO.File]::WriteAllText((Join-Path $media 'autounattend.xml'), $existingXml)

        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Copy-InstallerToUsb.ps1' `
            -Arguments "-Path $(ConvertTo-PSLiteral $media) -SkipPowerShell"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-TestFileHash (Join-Path $media 'install.cmd') | Should -Be (Get-TestFileHash (Join-Path $repo 'install.cmd'))
        [IO.File]::ReadAllText((Join-Path $media 'autounattend.xml.bak')) | Should -BeExactly $existingXml
        (Get-OurCommand)[0].Order | Should -Be '3'
    }

    It 'refuses a folder that is not Windows install media, unless -Force' {
        Reset-Media -NotWindowsMedia
        $arguments = "-Path $(ConvertTo-PSLiteral $media) -SkipPowerShell"

        $refused = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Copy-InstallerToUsb.ps1' -Arguments $arguments
        $refused.ExitCode | Should -Be 1
        $refused.Text | Should -Match 'does not look like Windows install media'
        Join-Path $media 'install.cmd' | Should -Not -Exist

        $forced = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Copy-InstallerToUsb.ps1' -Arguments "$arguments -Force"
        $forced.ExitCode | Should -Be 0 -Because $forced.Text
        Join-Path $media 'install.cmd' | Should -Exist
    }

    It 'refuses a folder that does not exist' {
        $missing = Join-Path $TestDrive 'missing'
        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Copy-InstallerToUsb.ps1' `
            -Arguments "-Path $(ConvertTo-PSLiteral $missing) -SkipPowerShell"

        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'Folder not found'
        $missing | Should -Not -Exist
    }

    It 'refuses -Path and -Drive together' {
        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Copy-InstallerToUsb.ps1' `
            -Arguments "-Drive $drive -Path $(ConvertTo-PSLiteral $media) -SkipPowerShell"

        $result.ExitCode | Should -Be 1
        Join-Path $media 'install.cmd' | Should -Not -Exist
    }
}

Describe 'Copy-InstallerToUsb.ps1, PowerShell 7 zip' -Tag 'Network' -Skip:(Test-MutationRun) {
    BeforeAll { Reset-Media }

    It 'copies the latest PowerShell 7 zip with its checksum, then finds it up to date' {
        New-Item -ItemType Directory -Path (Join-Path $media 'PowerShell') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $media 'PowerShell\PowerShell-7.0.0-win-x64.zip') -Value 'old'
        Set-Content -LiteralPath (Join-Path $media 'PowerShell\PowerShell-7.0.0-win-x64.zip.sha256') -Value 'old'

        $first = Invoke-RepositoryScript -Exe (Get-WindowsPowerShellPath) -Path 'scripts\Copy-InstallerToUsb.ps1' `
            -Arguments "-Drive $drive -SkipAutounattend"
        $first.ExitCode | Should -Be 0 -Because $first.Text

        $zips = @(Get-ChildItem -LiteralPath (Join-Path $media 'PowerShell') -Filter '*.zip')
        $zips.Count | Should -Be 1
        $zips[0].Name | Should -Not -Be 'PowerShell-7.0.0-win-x64.zip'
        [IO.File]::ReadAllText("$($zips[0].FullName).sha256") | Should -BeExactly (Get-TestFileHash $zips[0].FullName)
        "$($zips[0].FullName).partial" | Should -Not -Exist

        $second = Invoke-RepositoryScript -Path 'scripts\Copy-InstallerToUsb.ps1' -Arguments "-Drive $drive -SkipAutounattend"
        $second.ExitCode | Should -Be 0 -Because $second.Text
        $second.Text | Should -Match 'zip is already up to date'
    }
}
