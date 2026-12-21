#requires -Version 7.7
<#
.SYNOPSIS
    Mutation testing with PSMutant, run on GitHub Actions: checks that the tests fail when the
    scripts are broken.

.DESCRIPTION
    PSMutant copies the repository into a temporary sandbox, injects small faults into the
    scripts ("mutants": -eq turned into -ne, a condition forced to $true, a -not removed...)
    and runs the tests that cover each script. A mutant the tests do not notice "survives":
    it points to a missing assertion. The score is the share of mutants killed.

    Mutants run on GitHub only, never on a workstation. Run from a workstation, this script
    starts the "Mutation testing" workflow (.github/workflows/mutation.yml) on the current
    branch, which must be pushed, with the GitHub CLI; -Wait follows the run until it ends.
    Run on GitHub Actions, it runs the campaign itself, with the latest Pester and PSMutant
    from the PowerShell Gallery.

    The files to mutate, their tests and the operators are in test\psmutant.config.json.
    Reports go to test\results\mutation\ (JSON, and SARIF for the survivors), uploaded as the
    run's artifact. During the campaign, SERARDLAB_MUTATION is set: the tests that download
    (Network) or change the machine (System, GitHub) skip themselves, since PSMutant does not
    filter by tag.

.PARAMETER File
    Mutates only these files (paths relative to the repository, as in the config), for
    example the files a change touched.

.PARAMETER ListOnly
    Lists the mutants that would be evaluated, per file and operator, without running them.

.PARAMETER Wait
    From a workstation: follows the workflow run until it ends.

.EXAMPLE
    .\test\Invoke-Mutations.ps1 -ListOnly
    .\test\Invoke-Mutations.ps1 -File scripts/Set-TaskbarLinks.ps1 -Wait
    .\test\Invoke-Mutations.ps1
#>
[CmdletBinding()]
param(
    [string[]]$File,
    [switch]$ListOnly,
    [switch]$Wait
)

$ErrorActionPreference = 'Stop'
$files = @($File | ForEach-Object { $_ -replace '\\', '/' })

# --- Workstation: delegate to GitHub ---------------------------------------------------
if ($env:GITHUB_ACTIONS -ne 'true') {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw 'gh not found: the GitHub CLI starts the workflow.' }
    $root = Split-Path -Parent $PSScriptRoot
    $branch = git -C $root branch --show-current
    if (-not $branch) { throw 'Detached HEAD: switch to a branch pushed to GitHub.' }
    git -C $root fetch --quiet origin $branch 2>$null
    $local = git -C $root rev-parse HEAD
    $remote = git -C $root rev-parse --verify --quiet "refs/remotes/origin/$branch"
    if ($local -ne $remote) {
        throw "The branch '$branch' is not pushed as it is here (local $local, GitHub $remote): GitHub would mutate other code. Push it first."
    }
    if (git -C $root status --porcelain --untracked-files=no) { Write-Warning 'Uncommitted changes stay here: GitHub mutates the pushed commit.' }
    $arguments = @('workflow', 'run', 'mutation.yml', '--ref', $branch, '-f', "files=$($files -join ' ')", '-f', "list-only=$(([bool]$ListOnly).ToString().ToLowerInvariant())")
    $started = [DateTimeOffset]::UtcNow
    gh @arguments
    if ($LASTEXITCODE -ne 0) { throw 'The workflow could not be started.' }
    # The new run appears after a few seconds
    $run = $null
    for ($i = 0; $i -lt 15 -and -not $run; $i++) {
        Start-Sleep -Seconds 2
        $run = gh run list --workflow mutation.yml --branch $branch --event workflow_dispatch --limit 5 --json databaseId,url,createdAt |
            ConvertFrom-Json | Where-Object { [DateTimeOffset]$_.createdAt -ge $started.AddSeconds(-5) } | Select-Object -First 1
    }
    if (-not $run) { Write-Warning 'Workflow started; its run is not listed yet: see the Actions tab.'; return }
    Write-Host "Mutation testing on GitHub: $($run.url)"
    if ($Wait) {
        gh run watch $run.databaseId --exit-status
        exit $LASTEXITCODE
    }
    return
}

# --- GitHub Actions: run the campaign ---------------------------------------------------
Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
Import-TestModule -Name Pester -MinimumVersion 6.3.0 -Latest
Import-TestModule -Name PSMutant -MinimumVersion 0.9.2 -Latest

$root = Get-RepositoryRoot
$parameters = @{ ConfigFile = (Join-Path $PSScriptRoot 'psmutant.config.json'); SourceRoot = $root }
if ($files) { $parameters.ChangedFile = $files }
if ($ListOnly) { $parameters.ListOnly = $true }

$env:SERARDLAB_MUTATION = '1'
$result = Invoke-PSMutation @parameters
if ($result.ExitCode -ne 0) { Write-Host "PSMutant: $($result.FailureReason)" }
exit $result.ExitCode
