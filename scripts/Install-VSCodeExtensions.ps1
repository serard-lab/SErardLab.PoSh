<#
.SYNOPSIS
    Installs the VS Code and VS Code Insiders extensions listed in data\.

.DESCRIPTION
    One list per edition, used with that edition's command line:
      VS Code            data\vscode-extensions.txt           code
      VS Code Insiders   data\vscode-insiders-extensions.txt  code-insiders

    An edition that is not installed is skipped, with a warning. An extension that is
    already installed is skipped, whatever its version.

    By default, the latest version of each extension is installed: VS Code stops
    updating an extension installed at an explicit version. -ExactVersion installs the
    versions recorded in the lists instead.

    To refresh a list from this machine:
        code --list-extensions --show-versions
        code-insiders --list-extensions --show-versions

    Run by the bootstrap under PowerShell 7; also works with Windows PowerShell 5.1.

.PARAMETER Edition
    Editions to install extensions for: Stable, Insiders, or both (default).

.PARAMETER Id
    Installs only the extensions whose identifier matches (wildcards allowed).

.PARAMETER ExactVersion
    Installs the version recorded in the list rather than the latest one.

.PARAMETER DataPath
    Folder holding the lists (the repository's data folder by default).

.EXAMPLE
    .\Install-VSCodeExtensions.ps1
    .\Install-VSCodeExtensions.ps1 -WhatIf
    .\Install-VSCodeExtensions.ps1 -Edition Insiders -Id 'ms-python.*' -ExactVersion
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Stable', 'Insiders')]
    [string[]]$Edition = @('Stable', 'Insiders'),
    [string[]]$Id = @('*'),
    [switch]$ExactVersion,
    [string]$DataPath
)

$ErrorActionPreference = 'Stop'

# In Windows PowerShell 5.1, $PSScriptRoot is empty in param() default values
if (-not $DataPath) { $DataPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'data' }

$editions = @{
    Stable   = @{ Name = 'VS Code'; Command = 'code'; Folder = 'Microsoft VS Code'; List = 'vscode-extensions.txt' }
    Insiders = @{ Name = 'VS Code Insiders'; Command = 'code-insiders'; Folder = 'Microsoft VS Code Insiders'; List = 'vscode-insiders-extensions.txt' }
}

# Runs a VS Code command line. Continue: in Windows PowerShell 5.1, Stop would turn
# anything it writes to stderr into a terminating error
function Invoke-Code([string]$Cli) {
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $Cli @args 2>&1 | ForEach-Object { "$_" } }
    finally { $ErrorActionPreference = $saved }
}

# The edition's command line, or nothing when it is not installed
function Find-CodeCli($Info) {
    $cmd = Get-Command "$($Info.Command).cmd" -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    # Not in the PATH of this session yet, right after its installation
    return @(
        (Join-Path $env:LOCALAPPDATA "Programs\$($Info.Folder)\bin\$($Info.Command).cmd")
        (Join-Path $env:ProgramFiles "$($Info.Folder)\bin\$($Info.Command).cmd")
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}

$failed = New-Object System.Collections.Generic.List[string]
$done = 0
$skip = 0

foreach ($key in $Edition) {
    $info = $editions[$key]
    Write-Host ''
    Write-Host "--- $($info.Name) ---"

    $cli = Find-CodeCli $info
    if (-not $cli) {
        Write-Warning "$($info.Name) is not installed: its extensions are skipped."
        continue
    }

    $listPath = Join-Path $DataPath $info.List
    if (-not (Test-Path -LiteralPath $listPath)) { throw "Extension list not found: $listPath" }
    $wanted = [ordered]@{}
    foreach ($line in Get-Content -LiteralPath $listPath) {
        $entry = $line.Trim()
        if (-not $entry -or $entry.StartsWith('#')) { continue }
        $name, $version = $entry -split '@', 2
        $wanted[$name] = $version
    }

    $installed = @{}
    foreach ($line in (Invoke-Code $cli --list-extensions --show-versions)) {
        if ($line -match '^([\w-]+\.[\w-]+)@(\S+)$') { $installed[$Matches[1].ToLowerInvariant()] = $Matches[2] }
    }

    foreach ($name in $wanted.Keys) {
        if (-not ($Id | Where-Object { $name -like $_ })) { continue }

        if ($installed.ContainsKey($name.ToLowerInvariant())) {
            Write-Host "[=] $name $($installed[$name.ToLowerInvariant()]) already installed."
            $skip++
            continue
        }

        $spec = $name
        if ($ExactVersion -and $wanted[$name]) { $spec = "$name@$($wanted[$name])" }
        if (-not $PSCmdlet.ShouldProcess("$($info.Name): $spec", "$($info.Command) --install-extension")) { continue }

        Write-Host "[+] Installing $spec..."
        $output = Invoke-Code $cli --install-extension $spec
        if ($LASTEXITCODE -eq 0) {
            $done++
        }
        else {
            $output | ForEach-Object { Write-Host "    $_" }
            Write-Warning "Failed to install $spec in $($info.Name) (code $LASTEXITCODE)."
            $failed.Add("$($info.Name): $spec")
        }
    }
}

# --- Summary ------------------------------------------------------------------------
Write-Host ''
Write-Host "Installed: $done   Already present: $skip   Failed: $($failed.Count)"
if ($failed.Count -gt 0) {
    $failed | ForEach-Object { Write-Host "  - $_" }
    exit 1
}
