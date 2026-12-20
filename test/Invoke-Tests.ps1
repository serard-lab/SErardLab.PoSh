#requires -Version 7.7
<#
.SYNOPSIS
    Runs the tests with Pester 6.3.0.

.DESCRIPTION
    By default, runs the tests that change nothing on the machine and need no network.
    Tagged tests are left out unless asked for:

      Network  downloads PowerShell 7 from GitHub (about 110 MB, twice);
      System   changes Windows settings (registry, power plan, Defender, scheduled
               tasks): run only on a GitHub Actions runner, skipped elsewhere;
      GitHub   adds an SSH key to the GitHub account and clones over SSH: GitHub Actions
               runner only, with a token in GH_TOKEN.

    Installs Pester 6.3.0 for the current user if it is missing.

.PARAMETER Tag
    Runs only the tests with these tags.

.PARAMETER Include
    Adds these tags to the default run.

.PARAMETER CI
    Writes the results to test\results\ (NUnit XML) and formats errors for GitHub Actions.

.EXAMPLE
    .\test\Invoke-Tests.ps1
    .\test\Invoke-Tests.ps1 -Include Network
    .\test\Invoke-Tests.ps1 -Path .\test\bootstrap.Tests.ps1
#>
[CmdletBinding()]
param(
    [string[]]$Tag,
    [ValidateSet('Network', 'System', 'GitHub')]
    [string[]]$Include,
    [string[]]$Path = $PSScriptRoot,
    [switch]$CI
)

$ErrorActionPreference = 'Stop'

# The Pester version the tests are written for: change it here only
$pesterVersion = [version]'6.3.0'
$pester = Get-Module Pester -ListAvailable | Where-Object { $_.Version -eq $pesterVersion } | Select-Object -First 1
if (-not $pester) {
    Write-Host "Installing Pester $pesterVersion..."
    Install-PSResource -Name Pester -Version $pesterVersion.ToString() -Repository PSGallery -Scope CurrentUser -TrustRepository
    $pester = Get-Module Pester -ListAvailable | Where-Object { $_.Version -eq $pesterVersion } | Select-Object -First 1
}
Import-Module $pester.Path -Force

$config = New-PesterConfiguration
$config.Run.Path = $Path
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Detailed'
if ($Tag) { $config.Filter.Tag = $Tag }
$config.Filter.ExcludeTag = @('Network', 'System', 'GitHub' | Where-Object { $Include -notcontains $_ -and $Tag -notcontains $_ })

if ($CI) {
    $results = Join-Path $PSScriptRoot 'results'
    New-Item -ItemType Directory -Path $results -Force | Out-Null
    $config.TestResult.Enabled = $true
    $config.TestResult.OutputFormat = 'NUnitXml'
    $config.TestResult.OutputPath = Join-Path $results 'tests.xml'
    $config.Output.CIFormat = 'GithubActions'
}

$run = Invoke-Pester -Configuration $config
if ($run.Result -ne 'Passed') { exit 1 }
