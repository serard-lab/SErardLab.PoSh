BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $hosts = Get-TestHostCase
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

    # Local bare repositories stand in for GitHub: a Git config redirects
    # git@github.com:test-owner/<name>.git to them (url.<base>.insteadOf)
    $remotes = Join-Path $TestDrive 'remotes'
    $config  = Join-Path $TestDrive 'gitconfig'
    $remoteUrl = 'file:///' + ($remotes -replace '\\', '/') + '/'
    [IO.File]::WriteAllText($config, "[url `"$remoteUrl`"]`n`tinsteadOf = git@github.com:test-owner/`n")
    $environment = @{ GIT_CONFIG_GLOBAL = $config; GIT_CONFIG_NOSYSTEM = '1' }

    function New-Remote([string]$Name, [string[]]$Branches) {
        $work = Join-Path $TestDrive "work\$Name"
        $env:GIT_CONFIG_GLOBAL = $config
        try {
            git init --quiet --initial-branch main $work
            git -C $work -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m init
            foreach ($branch in $Branches) { git -C $work branch $branch }
            git clone --quiet --bare $work (Join-Path $remotes "$Name.git")
        }
        finally { Remove-Item Env:GIT_CONFIG_GLOBAL }
    }

    New-Remote 'WithDevelop' 'develop'
    New-Remote 'MainOnly'

    function Get-Branch([string]$Path) {
        return (git -C $Path rev-parse --abbrev-ref HEAD)
    }
}

AfterAll {
    Clear-ReadOnly $TestDrive
}

Describe 'Clone-Repositories.ps1 under <HostName>' -ForEach $hosts {
    BeforeEach {
        $root = Join-Path $TestDrive "code-$([guid]::NewGuid().ToString('N'))\nested"
        $common = "-Root $(ConvertTo-PSLiteral $root) -Owner 'test-owner'"
    }

    It 'clones develop, or the default branch with a warning when there is no develop' {
        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Clone-Repositories.ps1' -Environment $environment `
            -Arguments "$common -Repositories 'WithDevelop', 'MainOnly'"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Branch (Join-Path $root 'WithDevelop') | Should -Be 'develop'
        Get-Branch (Join-Path $root 'MainOnly') | Should -Be 'main'
        $result.Text | Should -Match "MainOnly has no 'develop' branch"
    }

    It 'clones another branch given with -Branch' {
        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Clone-Repositories.ps1' -Environment $environment `
            -Arguments "$common -Repositories 'WithDevelop' -Branch 'main'"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        Get-Branch (Join-Path $root 'WithDevelop') | Should -Be 'main'
    }

    It 'skips a repository whose folder already exists' {
        New-Item -ItemType Directory -Path (Join-Path $root 'WithDevelop') -Force | Out-Null

        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Clone-Repositories.ps1' -Environment $environment `
            -Arguments "$common -Repositories 'WithDevelop'"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'already present'
        Join-Path $root 'WithDevelop\.git' | Should -Not -Exist
    }

    It 'goes on after an unreachable repository, then exits with 1' {
        $result = Invoke-RepositoryScript -Exe $Exe -Path 'scripts\Clone-Repositories.ps1' -Environment $environment `
            -Arguments "$common -Repositories 'Missing', 'WithDevelop'"

        $result.ExitCode | Should -Be 1
        $result.Text | Should -Match 'Missing : repository unreachable'
        $result.Text | Should -Match 'Failed: Missing'
        Get-Branch (Join-Path $root 'WithDevelop') | Should -Be 'develop'
    }
}
