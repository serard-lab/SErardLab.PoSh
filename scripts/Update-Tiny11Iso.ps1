<#
.SYNOPSIS
    Remakes iso\tiny11.iso and iso\tiny11-install.iso from a Windows 11 ISO of Microsoft,
    checks them, and replaces the previous ones only when both are good.

.DESCRIPTION
    The command to run at each new Windows 11 release, in an administrator console:

    0. Excludes the working folder, iso\work, from Microsoft Defender and from the VS Code
       file watcher (.vscode\settings.json), until the end, even on failure: while
       tiny11maker.ps1 runs, it holds a mounted Windows image, hundreds of thousands of
       files. An exclusion already there (C:\code by Fix-WindowsDefender.ps1, for
       instance) is used and left alone; only what this script added is removed.
    1. New-Tiny11Iso.ps1: Microsoft ISO -> tiny11.iso, with tiny11maker.ps1, without any
       prompt (it calls Get-Tiny11Tools.ps1 for tiny11maker.ps1 and oscdimg.exe).
    2. Test-InstallIso.ps1 -Edition: Windows install media, a single image of -Edition.
    3. New-InstallerIso.ps1: tiny11.iso -> tiny11-install.iso, with install.cmd,
       PowerShell 7 and the first sign-in command of Copy-InstallerToUsb.ps1.
    4. Test-InstallIso.ps1 -Edition -Installer: the same, plus what step 3 adds.
    5. Replaces tiny11.iso and tiny11-install.iso in -OutputFolder. Until then, the new
       ISOs have temporary names (tiny11.new.iso, tiny11-install.new.iso): on failure,
       they are removed and the previous ISOs are kept.
    6. With -WriteUsb: Write-IsoToUsb.ps1 writes tiny11-install.iso to a USB drive.

    With -SkipTiny11, steps 1 and 2 are skipped and the existing tiny11.iso is used: to
    refresh install.cmd and PowerShell 7 without rebuilding tiny11 (a few minutes).

    Needs administrator rights, about 40 GB free, and from 20 minutes to an hour (steps
    1 and 2). Works with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER SourceIso
    The Windows 11 ISO of Microsoft. Default: the newest *.iso of -OutputFolder that is not
    one of ours (tiny11*.iso).

.PARAMETER Edition
    Edition to keep: Professional (default), Core, Education...

.PARAMETER OutputFolder
    Where tiny11.iso and tiny11-install.iso go. Default: iso\ at the root of the repository.

.PARAMETER SkipTiny11
    Uses the existing tiny11.iso of -OutputFolder: remakes only tiny11-install.iso.

.PARAMETER WriteUsb
    Then writes tiny11-install.iso to a USB drive (Write-IsoToUsb.ps1, with Rufus).

.EXAMPLE
    .\scripts\Update-Tiny11Iso.ps1
    .\scripts\Update-Tiny11Iso.ps1 .\iso\Win11_25H2_French_x64.iso -WriteUsb
    .\scripts\Update-Tiny11Iso.ps1 -SkipTiny11
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$SourceIso,
    [string]$Edition = 'Professional',
    [string]$OutputFolder = (Join-Path (Split-Path -Parent $PSScriptRoot) 'iso'),
    [switch]$SkipTiny11,
    [switch]$WriteUsb
)

$ErrorActionPreference = 'Stop'
$OutputFolder = [IO.Path]::GetFullPath($OutputFolder)
$tiny11Iso    = Join-Path $OutputFolder 'tiny11.iso'
$installIso   = Join-Path $OutputFolder 'tiny11-install.iso'
$tiny11New    = Join-Path $OutputFolder 'tiny11.new.iso'
$installNew   = Join-Path $OutputFolder 'tiny11-install.new.iso'
$repoRoot     = Split-Path -Parent $PSScriptRoot
# The working folders of New-Tiny11Iso.ps1 and New-InstallerIso.ps1
$workFolder   = Join-Path $repoRoot 'iso\work'
$vscodeConfig = Join-Path $repoRoot '.vscode\settings.json'
Import-Module (Join-Path $PSScriptRoot 'lib\Tiny11WorkExclusion.psm1') -Force -DisableNameChecking

function Write-Step([string]$Message) {
    Write-Host ''
    Write-Host "=== $Message ===" -ForegroundColor Cyan
}

# Runs a script of this folder; throws when it fails (exit code or error)
function Invoke-Step([string]$Script, [hashtable]$Arguments) {
    $global:LASTEXITCODE = 0
    & (Join-Path $PSScriptRoot $Script) @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Script failed (exit code $LASTEXITCODE)." }
}

# --- Source ISO ---------------------------------------------------------------------
if (-not $SkipTiny11) {
    if (-not $SourceIso) {
        $SourceIso = Get-ChildItem -LiteralPath $OutputFolder -Filter *.iso -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notlike 'tiny11*' } | Sort-Object LastWriteTime | Select-Object -Last 1 -ExpandProperty FullName
        if (-not $SourceIso) {
            throw "No Windows 11 ISO in ${OutputFolder}: download it from https://www.microsoft.com/software-download/windows11 into that folder, or give it as the first argument."
        }
    }
    if (-not (Test-Path -LiteralPath $SourceIso -PathType Leaf)) { throw "ISO not found: $SourceIso" }
    $SourceIso = (Resolve-Path -LiteralPath $SourceIso).ProviderPath
    Write-Host "Windows 11 ISO: $SourceIso"
}
elseif (-not (Test-Path -LiteralPath $tiny11Iso)) {
    throw "$tiny11Iso not found: run without -SkipTiny11 first."
}
if (-not (Test-Path -LiteralPath $OutputFolder)) { New-Item -ItemType Directory -Path $OutputFolder | Out-Null }

$started = Get-Date
$exclusion = $null
try {
    Remove-Item -LiteralPath $tiny11New, $installNew -Force -ErrorAction SilentlyContinue

    # --- 0. Exclusions of iso\work ------------------------------------------------------
    Write-Step 'Excluding iso\work from Microsoft Defender and VS Code until the end'
    $exclusion = Add-Tiny11WorkExclusion -Path $workFolder -SettingsPath $vscodeConfig

    # --- 1-2. tiny11.iso -------------------------------------------------------------
    if ($SkipTiny11) {
        $tiny11Source = $tiny11Iso
        Write-Host "[=] Using $tiny11Iso (-SkipTiny11)."
    }
    else {
        Write-Step '1/4 tiny11.iso (tiny11maker.ps1)'
        Invoke-Step 'New-Tiny11Iso.ps1' @{ SourceIso = $SourceIso; OutputIso = $tiny11New; Edition = $Edition; Force = $true }
        Write-Step '2/4 Checking tiny11.iso'
        Invoke-Step 'Test-InstallIso.ps1' @{ Path = $tiny11New; Edition = $Edition }
        $tiny11Source = $tiny11New
    }

    # --- 3-4. tiny11-install.iso -----------------------------------------------------
    Write-Step '3/4 tiny11-install.iso (install.cmd, PowerShell 7, first sign-in command)'
    Invoke-Step 'New-InstallerIso.ps1' @{ SourceIso = $tiny11Source; OutputIso = $installNew; Force = $true }
    Write-Step '4/4 Checking tiny11-install.iso'
    Invoke-Step 'Test-InstallIso.ps1' @{ Path = $installNew; Edition = $Edition; Installer = $true }

    # --- 5. Replacing the previous ISOs ----------------------------------------------
    if (-not $SkipTiny11) { Move-Item -LiteralPath $tiny11New -Destination $tiny11Iso -Force }
    Move-Item -LiteralPath $installNew -Destination $installIso -Force
}
finally {
    Remove-Item -LiteralPath $tiny11New, $installNew -Force -ErrorAction SilentlyContinue
    Remove-Tiny11WorkExclusion $exclusion
}

Write-Host ''
Write-Host "[+] Done in $([math]::Round(((Get-Date) - $started).TotalMinutes)) min:" -ForegroundColor Green
if (-not $SkipTiny11) { Write-Host "    $tiny11Iso" }
Write-Host "    $installIso"

# --- 6. USB drive -------------------------------------------------------------------
if ($WriteUsb) {
    Invoke-Step 'Write-IsoToUsb.ps1' @{ IsoPath = $installIso }
}
else {
    Write-Host 'Write it to a USB drive: .\scripts\Write-IsoToUsb.ps1'
}
