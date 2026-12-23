BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

    # Fake installation folders: the script looks for the executables there
    function New-FakeInstall {
        $base = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $folders = @{ APPDATA = Join-Path $base 'AppData' }
        $folders.Values | ForEach-Object { New-Item -ItemType Directory -Path $_ | Out-Null }
        # GestureSign is started through pwsh: the script looks for it in the PATH
        $folders.Path = "$PSHOME;$env:Path"
        return $folders
    }

    function New-FakeExe([string]$Path) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
        Set-Content -LiteralPath $Path -Value 'fake'
    }
}

# Windows resets %ProgramFiles% in every new process: only APPDATA can point to a test
# folder. GestureSign, looked for in Program Files only, is expected where it really is.
Describe 'Register-StartupApps.ps1 -WhatIf under <HostName>' -ForEach $hosts {
    BeforeAll {
        $realGestureSign = Join-Path $env:ProgramFiles 'GestureSign\GestureSign.exe'
        $realAltSnaps = @(
            (Join-Path $env:ProgramFiles 'AltSnap\AltSnap.exe')
            (Join-Path ${env:ProgramFiles(x86)} 'AltSnap\AltSnap.exe')
        ) | Where-Object { Test-Path -LiteralPath $_ }
        $realTmog = Join-Path $env:ProgramFiles 'Task Manager TMOG\Task Manager.exe'
    }

    It 'plans a task per application found: AltSnap from APPDATA first, GestureSign through pwsh' {
        $folders = New-FakeInstall
        $altSnap = Join-Path $folders.APPDATA 'AltSnap\AltSnap.exe'
        New-FakeExe $altSnap

        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Register-StartupApps.ps1' -Arguments '-WhatIf' -Environment $folders

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $text = $result.Text
        # The WhatIf message is localized: only its values are checked
        $text | Should -Match ([regex]::Escape("sign-in: $altSnap"))
        $text | Should -Match ([regex]::Escape('\StartupApps\AltSnap'))
        if (Test-Path -LiteralPath $realGestureSign) {
            $text | Should -Match ([regex]::Escape("pwsh.exe -Command `"& '$realGestureSign'`""))
            $text | Should -Match ([regex]::Escape('\StartupApps\GestureSign'))
        }
        else {
            $text | Should -Match 'GestureSign not found'
        }
        if (Test-Path -LiteralPath $realTmog) {
            $text | Should -Match ([regex]::Escape("sign-in: $realTmog"))
            $text | Should -Match ([regex]::Escape('\StartupApps\TMOG'))
        }
        else {
            $text | Should -Match 'TMOG not found'
        }
        $text | Should -Not -Match '\[\+\]' -Because '-WhatIf changes nothing'
    }

    It 'skips AltSnap with a warning when it is not installed' -Skip:([bool]$realAltSnaps) {
        $folders = New-FakeInstall

        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Register-StartupApps.ps1' -Arguments '-WhatIf' -Environment $folders

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'AltSnap not found'
    }
}

# On the runner, the executables are faked in the real Program Files
Describe 'Register-StartupApps.ps1 on a disposable machine' -Tag 'System' -Skip:(-not (Test-DisposableMachine)) {
    BeforeAll {
        $gestureSign = Join-Path $env:ProgramFiles 'GestureSign\GestureSign.exe'
        $altSnap = Join-Path $env:ProgramFiles 'AltSnap\AltSnap.exe'
        New-FakeExe $gestureSign
        New-FakeExe $altSnap
        $tmog = Join-Path $env:ProgramFiles 'Task Manager TMOG\Task Manager.exe'
        New-FakeExe $tmog
        $environment = @{ Path = "$PSHOME;$env:Path" }
    }
    AfterAll {
        Remove-Item -LiteralPath (Split-Path -Parent $gestureSign), (Split-Path -Parent $altSnap), (Split-Path -Parent $tmog) -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'registers the tasks, elevated, at sign-in' {
        $result = Invoke-RepositoryScript -Path 'scripts\Register-StartupApps.ps1' -Environment $environment
        $result.ExitCode | Should -Be 0 -Because $result.Text

        $gesture = Get-ScheduledTask -TaskPath '\StartupApps\' -TaskName 'GestureSign'
        $gesture.Principal.RunLevel | Should -Be 'Highest'
        $gesture.Triggers[0].CimClass.CimClassName | Should -Be 'MSFT_TaskLogonTrigger'
        $gesture.Actions[0].Execute | Should -BeLike '*pwsh.exe'
        $gesture.Actions[0].Arguments | Should -Be "-Command `"& '$gestureSign'`""

        $snap = Get-ScheduledTask -TaskPath '\StartupApps\' -TaskName 'AltSnap'
        $snap.Actions[0].Execute | Should -Be $altSnap

        $tmogTask = Get-ScheduledTask -TaskPath '\StartupApps\' -TaskName 'TMOG'
        $tmogTask.Principal.RunLevel | Should -Be 'Highest'
        $tmogTask.Actions[0].Execute | Should -Be $tmog
    }

    It 'removes the tasks with -Remove' {
        $result = Invoke-RepositoryScript -Path 'scripts\Register-StartupApps.ps1' -Arguments '-Remove' -Environment $environment
        $result.ExitCode | Should -Be 0 -Because $result.Text

        Get-ScheduledTask -TaskPath '\StartupApps\' -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}