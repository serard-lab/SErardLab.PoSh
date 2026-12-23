#requires -Version 7.7
<#
.SYNOPSIS
    Runs the tests with Pester (6.3.0 or later; the latest one with -CI).

.DESCRIPTION
    By default, runs the tests that change nothing on the machine and need no network.
    Tagged tests are left out unless asked for:

      Network  downloads PowerShell 7 from GitHub (about 110 MB, twice);
      System   changes Windows settings (registry, power plan, Defender, scheduled
               tasks): run only on a GitHub Actions runner or in the Vagrant test
               VM (test\packer\windows11\Vagrantfile), skipped elsewhere;
      GitHub   adds an SSH key to the GitHub account and clones over SSH: GitHub Actions
               runner only, with a token in GH_TOKEN.
      Iso      runs Update-Tiny11Iso.ps1 for real, from a Windows 11 ISO of Microsoft
               (Update-Tiny11Iso.Tests.ps1): this machine only, as administrator, from
               20 minutes to an hour.

    Installs Pester for the current user if it is missing.

.PARAMETER Tag
    Runs only the tests with these tags.

.PARAMETER Include
    Adds these tags to the default run.

.PARAMETER CI
    Writes the results to test\results\ (NUnit XML), formats errors for GitHub Actions, and uses the latest Pester from the PowerShell Gallery.

.EXAMPLE
    .\test\Invoke-Tests.ps1
    .\test\Invoke-Tests.ps1 -Include Network
    .\test\Invoke-Tests.ps1 -Tag Iso
    .\test\Invoke-Tests.ps1 -Path .\test\bootstrap.Tests.ps1
#>
[CmdletBinding()]
param(
    [string[]]$Tag,
    [ValidateSet('Network', 'System', 'GitHub', 'Iso')]
    [string[]]$Include,
    [string[]]$Path = $PSScriptRoot,
    [switch]$CI
)

$ErrorActionPreference = 'Stop'

# Pester 6.3.0 or later; in CI (GitHub Actions), the latest version on the PowerShell Gallery
Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
Import-TestModule -Name Pester -MinimumVersion 6.3.0 -Latest:$CI

$config = New-PesterConfiguration
$config.Run.Path = $Path
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Detailed'
if ($Tag) { $config.Filter.Tag = $Tag }
$config.Filter.ExcludeTag = @('Network', 'System', 'GitHub', 'Iso' | Where-Object { $Include -notcontains $_ -and $Tag -notcontains $_ })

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
