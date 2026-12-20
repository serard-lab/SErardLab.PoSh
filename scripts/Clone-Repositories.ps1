<#
.SYNOPSIS
    Clones the serard-lab repositories into C:\code, on their develop branch.

.DESCRIPTION
    Creates the root folder if needed, then clones each repository over SSH
    (git@github.com:...). SSH access must be set up first: Initialize-GitHub.ps1.

    - The -Branch branch (develop by default) is checked out. If a repository has no
      such branch, its default branch is cloned instead, with a warning.
    - A repository whose folder already exists is skipped: nothing is overwritten.

    Works with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER Root
    Folder that receives the clones.

.PARAMETER Owner
    GitHub account that owns the repositories.

.PARAMETER Repositories
    Names of the repositories to clone.

.PARAMETER Branch
    Branch to check out.

.EXAMPLE
    .\Clone-Repositories.ps1
    .\Clone-Repositories.ps1 -Root D:\src -Repositories 'Quietly'
#>
[CmdletBinding()]
param(
    [string]$Root = 'C:\code',
    [string]$Owner = 'serard-lab',
    [string[]]$Repositories = @('Quietly', 'PoSh.PoSh', 'Requirements', 'SErardLab.PoSh'),
    [string]$Branch = 'develop'
)

$ErrorActionPreference = 'Stop'

if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) {
    throw 'git not found. Install Git first (Git.Git with winget).'
}

if (-not (Test-Path -LiteralPath $Root)) {
    New-Item -ItemType Directory -Path $Root | Out-Null
    Write-Host "[+] Created $Root"
}

$failed = New-Object System.Collections.Generic.List[string]

foreach ($name in $Repositories) {
    $url  = "git@github.com:$Owner/$name.git"
    $path = Join-Path $Root $name

    if (Test-Path -LiteralPath $path) {
        Write-Host "[=] $name already present in $path. Skipped."
        continue
    }

    # Does the branch exist? (ls-remote prints nothing when it does not)
    # stderr is not redirected: in Windows PowerShell 5.1 with $ErrorActionPreference
    # Stop, a redirected stderr would turn any SSH warning into a terminating error
    $heads = git ls-remote --heads $url $Branch
    if ($LASTEXITCODE -ne 0) {
        Write-Warning "$name : repository unreachable ($url). Is SSH access set up (Initialize-GitHub.ps1)?"
        $failed.Add($name)
        continue
    }

    if ($heads) {
        Write-Host "[+] Cloning $name ($Branch)..."
        git clone --quiet --branch $Branch $url $path
    }
    else {
        Write-Warning "$name has no '$Branch' branch: cloning its default branch."
        git clone --quiet $url $path
    }

    if ($LASTEXITCODE -ne 0) {
        Write-Warning "Failed to clone $name (code $LASTEXITCODE)."
        $failed.Add($name)
    }
    else {
        $current = git -C $path rev-parse --abbrev-ref HEAD
        Write-Host "    $path ($current)"
    }
}

if ($failed.Count -gt 0) {
    Write-Host "Failed: $($failed -join ', ')"
    exit 1
}
