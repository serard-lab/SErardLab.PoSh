# Initialize-GitHub.ps1 and Clone-Repositories.ps1 against the real GitHub account.
#
# Runs only on a GitHub Actions runner, with a token in GH_TOKEN (secret
# GH_TOKEN), allowed to manage the account's SSH keys: a classic token with
# the admin:public_key scope, or a fine-grained token with the "Git SSH keys" account
# permission (read and write). gh uses GH_TOKEN, so the script finds gh signed in.
#
# The script creates ~/.ssh/id_ed25519 on the runner and adds it to the account under
# a title unique to the run; AfterAll deletes it from the account.

BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $canRun = (Test-DisposableMachine) -and [bool]$env:GH_TOKEN
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $title = "SErardLab.PoSh CI $env:GITHUB_RUN_ID-$env:GITHUB_RUN_ATTEMPT"
    $keyPath = Join-Path $HOME '.ssh\id_ed25519'
}

Describe 'GitHub setup' -Tag 'GitHub' -Skip:(-not $canRun) {
    # Removes the run's key from the account, whatever happened
    AfterAll {
        Clear-ReadOnly $TestDrive
        if ($title -and $env:GH_TOKEN) {
            # On failure, gh prints the error body: only numeric ids are keys
            $ids = gh api user/keys --jq ".[] | select(.title == `"$title`") | .id" 2>$null
            if ($LASTEXITCODE -ne 0) {
                Write-Warning "Could not list the account's SSH keys: a key titled '$title' may be left behind."
                $ids = @()
            }
            foreach ($id in @($ids | Where-Object { $_ -match '^\d+$' })) {
                gh api --method DELETE "user/keys/$id" | Out-Null
                Write-Host "Deleted SSH key $id ($title) from the GitHub account."
            }
        }
    }

    It 'starts from a runner without SSH key' {
        $keyPath | Should -Not -Exist
    }

    It 'Initialize-GitHub.ps1 creates a key, adds it to the account and checks SSH access' {
        $result = Invoke-RepositoryScript -Path 'scripts\Initialize-GitHub.ps1' -Arguments "-KeyTitle $(ConvertTo-PSLiteral $title)"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'Creating SSH key'
        $result.Text | Should -Match 'Already signed in to GitHub'
        $result.Text | Should -Match 'SSH access to GitHub OK'
        "$keyPath.pub" | Should -Exist
        (gh api user/keys --jq '.[].title') | Should -Contain $title
    }

    It 'Initialize-GitHub.ps1 changes nothing when run again, under Windows PowerShell 5.1' {
        $result = Invoke-RepositoryScript -Exe (Get-WindowsPowerShellPath) -Path 'scripts\Initialize-GitHub.ps1' `
            -Arguments "-KeyTitle $(ConvertTo-PSLiteral $title)"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'SSH key already present'
        $result.Text | Should -Match 'SSH key already on the GitHub account'
        $result.Text | Should -Match '0 GitHub host key\(s\) added'
    }

    It 'Clone-Repositories.ps1 clones over SSH, on develop or else the default branch' {
        $root = Join-Path $TestDrive 'code'

        $result = Invoke-RepositoryScript -Path 'scripts\Clone-Repositories.ps1' `
            -Arguments "-Root $(ConvertTo-PSLiteral $root) -Repositories 'SErardLab.PoSh', 'PoSh.PoSh'"

        $result.ExitCode | Should -Be 0 -Because $result.Text
        foreach ($name in 'SErardLab.PoSh', 'PoSh.PoSh') {
            $url = "git@github.com:serard-lab/$name.git"
            # The expected branch, read from GitHub: develop when the repository has one,
            # otherwise its default branch (develop is deleted after each squash merge)
            $expected = if (git ls-remote --heads $url develop) { 'develop' }
            else { ((git ls-remote --symref $url HEAD | Select-Object -First 1) -replace '^ref: refs/heads/(\S+)\s+HEAD$', '$1') }
            git -C (Join-Path $root $name) rev-parse --abbrev-ref HEAD | Should -Be $expected -Because $name
            git -C (Join-Path $root $name) remote get-url origin | Should -Be $url
        }
    }
}
