# Set-TaskbarLinks.ps1 writes to APPDATA, LOCALAPPDATA and the HKCU policy key, then
# restarts explorer.exe. The default tests point APPDATA and LOCALAPPDATA to a test
# folder and only create the shortcuts (-NoPin) or use -WhatIf; pinning for real only
# runs on a GitHub Actions runner ('System').

BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

    # The script's AppUserModelID helper, to read the shortcuts back
    $source = [IO.File]::ReadAllText((Join-Path (Get-RepositoryRoot) 'scripts\Set-TaskbarLinks.ps1'))
    $typeDefinition = [regex]::Match($source, "(?s)@'\r?\n(using System;.*?)\r?\n'@").Groups[1].Value
    if (-not ('SErardLabPoSh.ShortcutAppId' -as [type])) { Add-Type -TypeDefinition $typeDefinition }

    # A firefox.exe stand-in: the shortcuts only point to it
    $browser = Join-Path $TestDrive 'Mozilla Firefox\firefox.exe'
    New-Item -ItemType Directory -Path (Split-Path -Parent $browser) | Out-Null
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\where.exe') -Destination $browser

    function New-TestSetup {
        $base = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $data = Join-Path $base 'data'
        New-Item -ItemType Directory -Path $data, "$base\Roaming", "$base\Local" | Out-Null
        # .invalid: no favicon to download, the shortcut gets Firefox's icon
        $links = @{ links = @(
                @{ name = 'Site One'; url = 'https://one.example.invalid/' }
                @{ name = 'Two'; url = 'https://two.example.invalid/path' }
            ) }
        [IO.File]::WriteAllText((Join-Path $data 'taskbar-links.json'), ($links | ConvertTo-Json -Depth 5))
        return [pscustomobject]@{
            Data        = $data
            Shortcuts   = Join-Path $base 'Roaming\Microsoft\Windows\Start Menu\Programs\Web links'
            Layout      = Join-Path $base 'Local\SErardLab.PoSh\TaskbarLayout.xml'
            Environment = @{ APPDATA = "$base\Roaming"; LOCALAPPDATA = "$base\Local" }
        }
    }

    function Invoke-TaskbarLinks($Setup, [string]$Exe = (Get-PwshPath), [string]$Arguments = '') {
        return Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Set-TaskbarLinks.ps1' -Environment $Setup.Environment `
            -Arguments "-DataPath $(ConvertTo-PSLiteral $Setup.Data) -BrowserPath $(ConvertTo-PSLiteral $browser) $Arguments"
    }
}

Describe 'Set-TaskbarLinks.ps1 under <HostName>' -ForEach $hosts {
    It 'creates a shortcut per link, opening a new Firefox window, with its own AppUserModelID' {
        $setup = New-TestSetup

        $result = Invoke-TaskbarLinks $setup $Exe '-NoPin'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $shell = New-Object -ComObject WScript.Shell
        $one = Join-Path $setup.Shortcuts 'Site-One.lnk'
        $link = $shell.CreateShortcut($one)
        $link.TargetPath | Should -Be $browser
        $link.Arguments | Should -Be '-new-window "https://one.example.invalid/"'
        $link.IconLocation | Should -Be "$browser,0"
        [SErardLabPoSh.ShortcutAppId]::Get($one) | Should -Be 'SErardLab.PoSh.WebLink.Site-One'
        [SErardLabPoSh.ShortcutAppId]::Get((Join-Path $setup.Shortcuts 'Two.lnk')) | Should -Be 'SErardLab.PoSh.WebLink.Two'
        $setup.Layout | Should -Not -Exist -Because '-NoPin pins nothing'
    }

    It 'changes nothing with -WhatIf' {
        $setup = New-TestSetup

        $result = Invoke-TaskbarLinks $setup $Exe '-WhatIf'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $setup.Shortcuts | Should -Not -Exist
        $setup.Layout | Should -Not -Exist
        $result.Text | Should -Match 'explorer\.exe'
    }

    It 'pins nothing, with a warning, when Firefox is missing' {
        $setup = New-TestSetup

        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Set-TaskbarLinks.ps1' -Environment $setup.Environment `
            -Arguments "-DataPath $(ConvertTo-PSLiteral $setup.Data) -BrowserPath $(ConvertTo-PSLiteral (Join-Path $TestDrive 'none\firefox.exe'))"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'Firefox not found'
        $setup.Shortcuts | Should -Not -Exist
    }

    It 'deletes the shortcuts with -Remove' {
        $setup = New-TestSetup
        Invoke-TaskbarLinks $setup $Exe '-NoPin' | Out-Null

        $result = Invoke-TaskbarLinks $setup $Exe '-Remove'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $setup.Shortcuts | Should -Not -Exist
    }
}

Describe 'Set-TaskbarLinks.ps1 pinning' -Tag 'System' -Skip:(-not (Test-DisposableMachine)) {
    BeforeAll {
        $setup = New-TestSetup
        $policyKey = 'HKCU:\Software\Policies\Microsoft\Windows\Explorer'
    }

    It 'writes the taskbar layout and sets it as the Start Layout policy' {
        $result = Invoke-TaskbarLinks $setup

        $result.ExitCode | Should -Be 0 -Because $result.Text
        [xml]$layout = Get-Content -LiteralPath $setup.Layout -Raw
        $ns = @{ t = 'http://schemas.microsoft.com/Start/2014/TaskbarLayout' }
        $paths = @(Select-Xml -Xml $layout -XPath '//t:DesktopApp' -Namespace $ns | ForEach-Object { $_.Node.DesktopApplicationLinkPath })
        $paths | Should -Be @((Join-Path $setup.Shortcuts 'Site-One.lnk'), (Join-Path $setup.Shortcuts 'Two.lnk'))
        $layout.LayoutModificationTemplate.CustomTaskbarLayoutCollection.PinListPlacement | Should -BeNullOrEmpty -Because 'the links are added to the current pins'

        $policy = Get-ItemProperty -LiteralPath $policyKey
        $policy.StartLayoutFile | Should -Be $setup.Layout
        $policy.LockedStartLayout | Should -Be 1
    }

    It 'removes the policy values with -Remove' {
        $result = Invoke-TaskbarLinks $setup -Arguments '-Remove'

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $setup.Layout | Should -Not -Exist
        (Get-ItemProperty -LiteralPath $policyKey -ErrorAction SilentlyContinue).PSObject.Properties.Name |
            Should -Not -Contain 'StartLayoutFile'
    }
}
