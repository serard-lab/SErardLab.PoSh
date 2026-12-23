<#
.SYNOPSIS
    Makes iso\tiny11.iso from a Windows 11 ISO of Microsoft, with tiny11maker.ps1, without
    any prompt.

.DESCRIPTION
    Runs tiny11maker.ps1 (ntdevlabs/tiny11builder, the script version of tiny11) from the
    command line, to rebuild tiny11 at each new Windows 11 release:

    1. Get-Tiny11Tools.ps1 -SkipRufus: tiny11maker.ps1 and its autounattend.xml, at the
       commit fixed in that script, and oscdimg.exe, checked against their SHA-256
       hashes (downloaded only when missing or changed).
    2. Mounts the Windows ISO and picks the image to keep: -ImageIndex, or else the image
       of the -Edition (Professional by default).
    3. Copies tiny11maker.ps1 and autounattend.xml into a working folder (iso\work\tiny11)
       and runs it there
       under Windows PowerShell 5.1 (its DISM cmdlets fail under some PowerShell 7
       installations). Without -SCRATCH, tiny11maker.ps1 works in its own folder: the
       copy of the ISO and the mounted image stay in the working folder. Its questions
       are answered by a Read-Host function defined before it runs, which takes
       precedence over the cmdlet: the image index, then "Press Enter" at the end. Any
       other question stops it. Clear-Host is disabled, so that the log stays visible.
    4. Moves the tiny11.iso it made to -OutputIso, with its log beside it
       (tiny11maker.log).

    On failure, an image left mounted in the working folder is discarded, registry hives
    left loaded (HKLM\z*) are unloaded, and the working folder is removed.

    tiny11maker.ps1 makes the "tiny11" flavour: its list of removed apps is fixed in the
    script (Clipchamp, News, Weather, Xbox, Teams, Outlook, OneDrive, Edge...), not read
    from a Tiny11 Builder recipe. It keeps Windows Update and Defender.

    Needs administrator rights (tiny11maker.ps1 would otherwise restart itself in a new
    window) and about 25 GB free in the working folder. Takes from 20 minutes to an
    hour. Works with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER SourceIso
    The Windows 11 ISO of Microsoft (https://www.microsoft.com/software-download/windows11).

.PARAMETER OutputIso
    The ISO to create. Default: iso\tiny11.iso at the root of the repository.

.PARAMETER Edition
    Edition to keep, by its edition id (dism /Get-WimInfo): Professional (default), Core,
    Education, Enterprise... Ignored with -ImageIndex.

.PARAMETER ImageIndex
    Index of the image to keep in install.wim/install.esd, instead of -Edition.

.PARAMETER WorkPath
    Working folder, removed at the end: no spaces (tiny11maker.ps1 does not quote its
    paths). Default: iso\work\tiny11 in the repository (ignored by git); what an
    interrupted run left there is cleaned up first. A -WorkPath given must be empty.

.PARAMETER Force
    Overwrites -OutputIso if it exists.

.EXAMPLE
    .\scripts\New-Tiny11Iso.ps1 .\iso\Win11_25H2_French_x64.iso
    .\scripts\New-Tiny11Iso.ps1 D:\iso\Win11.iso -Edition Core -Force
    .\scripts\New-Tiny11Iso.ps1 D:\iso\Win11.iso -ImageIndex 6 -WorkPath D:\tiny11-work
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [string]$SourceIso,
    [string]$OutputIso = (Join-Path (Split-Path -Parent $PSScriptRoot) 'iso\tiny11.iso'),
    [string]$Edition = 'Professional',
    [int]$ImageIndex = 0,
    [string]$WorkPath,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$isoFolder = Join-Path (Split-Path -Parent $PSScriptRoot) 'iso'

# Images of install.wim/install.esd: Index, Name, EditionId. dism.exe rather than
# Get-WindowsImage, whose DISM API fails with "Class not registered" under some
# PowerShell 7 installations.
function Get-ImageList([string]$Path) {
    $output = & dism.exe /English /Get-WimInfo "/WimFile:$Path"
    if ($LASTEXITCODE -ne 0) { throw "dism /Get-WimInfo failed (code $LASTEXITCODE): $(($output | Where-Object { $_ }) -join ' ')" }
    $images = @()
    foreach ($line in $output) {
        if ($line -match '^Index\s*:\s*(\d+)') {
            $current = [pscustomobject]@{ Index = [int]$Matches[1]; Name = ''; EditionId = '' }
            $images += $current
        }
        elseif ($line -match '^Name\s*:\s*(.*)$' -and $images) { $images[-1].Name = $Matches[1].Trim() }
    }
    # /Get-WimInfo without /Index does not give the edition id: one call per image
    foreach ($image in $images) {
        $details = & dism.exe /English /Get-WimInfo "/WimFile:$Path" "/Index:$($image.Index)"
        $edition = $details | Where-Object { $_ -match '^Edition\s*:\s*(.*)$' } | Select-Object -First 1
        if ($edition -match '^Edition\s*:\s*(.*)$') { $image.EditionId = $Matches[1].Trim() }
    }
    return $images
}

# Leaves nothing behind tiny11maker.ps1 when it stops halfway: its mounted image, its
# registry hives
function Clear-Tiny11Work([string]$Path) {
    $scratch = Join-Path $Path 'scratchdir'
    $mounted = & dism.exe /English /Get-MountedWimInfo
    if (($mounted -join "`n") -match [regex]::Escape($scratch)) {
        Write-Host "Discarding the image left mounted in $scratch..."
        & dism.exe /English /Unmount-Wim "/MountDir:$scratch" /Discard | Out-Host
    }
    foreach ($hive in 'zCOMPONENTS', 'zDEFAULT', 'zNTUSER', 'zSOFTWARE', 'zSYSTEM') {
        if (Test-Path -LiteralPath "Registry::HKEY_LOCAL_MACHINE\$hive") {
            & reg.exe unload "HKLM\$hive" | Out-Null
        }
    }
    & dism.exe /English /Cleanup-Wim | Out-Null
}

# --- 0. Inputs ----------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $SourceIso -PathType Leaf)) { throw "ISO not found: $SourceIso" }
$SourceIso = (Resolve-Path -LiteralPath $SourceIso).ProviderPath
$OutputIso = [IO.Path]::GetFullPath($OutputIso)
if ($OutputIso -eq $SourceIso) { throw 'The output ISO cannot be the source ISO.' }
if ((Test-Path -LiteralPath $OutputIso) -and -not $Force) { throw "$OutputIso already exists. Use -Force to overwrite it." }

$defaultWork = -not $WorkPath
if ($defaultWork) { $WorkPath = Join-Path $isoFolder 'work\tiny11' }
$WorkPath = [IO.Path]::GetFullPath($WorkPath).TrimEnd('\')
if ($WorkPath -match '\s') { throw "The working folder cannot hold spaces (tiny11maker.ps1 does not quote its paths): $WorkPath. Give another one with -WorkPath." }

# Our own folder: what an interrupted run left there goes away. A folder given is never
# emptied.
if ((Test-Path -LiteralPath $WorkPath) -and @(Get-ChildItem -LiteralPath $WorkPath -Force).Count -gt 0) {
    if (-not $defaultWork) { throw "The working folder $WorkPath is not empty." }
    Write-Host "Cleaning up $WorkPath, left by an interrupted run..."
    Clear-Tiny11Work $WorkPath
    Remove-Item -LiteralPath $WorkPath -Recurse -Force
}

# --- 1. tiny11maker.ps1, checked ----------------------------------------------------
& (Join-Path $PSScriptRoot 'Get-Tiny11Tools.ps1') -Destination $isoFolder -SkipRufus | Out-Null
$maker = Get-ChildItem -LiteralPath $isoFolder -Directory -Filter 'tiny11maker-*' |
    ForEach-Object { Join-Path $_.FullName 'tiny11maker.ps1' } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $maker) { throw "tiny11maker.ps1 not found in $isoFolder." }
$makerFolder = Split-Path -Parent $maker
Write-Host "tiny11maker.ps1: $maker"

$windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$image = $null
$mountedHere = $false
try {
    # --- 2. Windows ISO and image -------------------------------------------------------
    $image = Get-DiskImage -ImagePath $SourceIso
    if (-not $image.Attached) {
        $image = Mount-DiskImage -ImagePath $SourceIso -Access ReadOnly -PassThru
        $mountedHere = $true
    }
    $letter = ($image | Get-Volume).DriveLetter
    if (-not $letter) { throw "$SourceIso is mounted without a drive letter." }
    $installImage = @('install.wim', 'install.esd') | ForEach-Object { "${letter}:\sources\$_" } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $installImage) { throw "No sources\install.wim or install.esd in ${SourceIso}: is it a Windows ISO?" }

    $images = @(Get-ImageList $installImage)
    $list = ($images | ForEach-Object { "  $($_.Index): $($_.Name) ($($_.EditionId))" }) -join "`n"
    if ($ImageIndex -gt 0) {
        $chosen = $images | Where-Object { $_.Index -eq $ImageIndex } | Select-Object -First 1
        if (-not $chosen) { throw "No image $ImageIndex in $SourceIso. Images:`n$list" }
    }
    else {
        $chosen = @($images | Where-Object { $_.EditionId -eq $Edition })
        if ($chosen.Count -ne 1) { throw "$($chosen.Count) images of the edition '$Edition' in ${SourceIso}: choose one with -Edition or -ImageIndex. Images:`n$list" }
        $chosen = $chosen[0]
    }
    Write-Host "Image $($chosen.Index): $($chosen.Name) ($($chosen.EditionId))"

    # --- 3. tiny11maker.ps1 -------------------------------------------------------------
    New-Item -ItemType Directory -Path $WorkPath -Force | Out-Null
    foreach ($file in 'tiny11maker.ps1', 'autounattend.xml') {
        Copy-Item -LiteralPath (Join-Path $makerFolder $file) -Destination $WorkPath
    }
    # Without the Windows ADK, tiny11maker.ps1 uses oscdimg.exe from its folder, and
    # downloads it when missing: the copy checked by Get-Tiny11Tools.ps1
    Copy-Item -LiteralPath (Join-Path $isoFolder 'oscdimg.exe') -Destination $WorkPath
    $launcher = Join-Path $WorkPath 'Start-Tiny11Maker.ps1'
    $launcherText = @"
# Generated by New-Tiny11Iso.ps1: runs tiny11maker.ps1 without prompts
function Read-Host {
    param([Parameter(Position = 0)][object]`$Prompt, [switch]`$AsSecureString, [switch]`$MaskInput)
    if ("`$Prompt" -match 'image index') { Write-Host "`${Prompt}: $($chosen.Index)"; return '$($chosen.Index)' }
    if ("`$Prompt" -match 'Press Enter') { return '' }
    throw "tiny11maker.ps1 asked an unexpected question: '`$Prompt'"
}
function Clear-Host { }
& '$(Join-Path $WorkPath 'tiny11maker.ps1')' -ISO $letter
"@
    [IO.File]::WriteAllText($launcher, $launcherText, (New-Object Text.UTF8Encoding $true))

    Write-Host "Running tiny11maker.ps1 in $WorkPath (from 20 minutes to an hour)..."
    & $windowsPowerShell -NoProfile -ExecutionPolicy Bypass -File $launcher
    $exitCode = $LASTEXITCODE

    $log = Get-ChildItem -LiteralPath $WorkPath -Filter 'tiny11_*.log' | Sort-Object LastWriteTime | Select-Object -Last 1
    $outputFolder = Split-Path -Parent $OutputIso
    if (-not (Test-Path -LiteralPath $outputFolder)) { New-Item -ItemType Directory -Path $outputFolder | Out-Null }
    $logCopy = Join-Path $outputFolder 'tiny11maker.log'
    if ($log) { Copy-Item -LiteralPath $log.FullName -Destination $logCopy -Force }

    # tiny11maker.ps1 exits with code 0 on some errors: the ISO is the proof
    $made = Join-Path $WorkPath 'tiny11.iso'
    if (-not (Test-Path -LiteralPath $made) -or (Get-Item -LiteralPath $made).Length -lt 1GB) {
        throw "tiny11maker.ps1 did not make tiny11.iso (exit code $exitCode). See $logCopy."
    }

    # --- 4. Result ----------------------------------------------------------------------
    Move-Item -LiteralPath $made -Destination $OutputIso -Force
}
finally {
    if ($mountedHere -and (Get-DiskImage -ImagePath $SourceIso).Attached) {
        Dismount-DiskImage -ImagePath $SourceIso | Out-Null
    }
    if (Test-Path -LiteralPath $WorkPath) {
        Clear-Tiny11Work $WorkPath
        Remove-Item -LiteralPath $WorkPath -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $WorkPath) { Write-Warning "Could not remove $WorkPath completely: remove it by hand." }
    }
}

Write-Host ''
Write-Host "[+] $OutputIso is ready ($([math]::Round((Get-Item -LiteralPath $OutputIso).Length / 1GB, 1)) GB). Next:" -ForegroundColor Green
Write-Host '    .\scripts\New-InstallerIso.ps1'
