<#
.SYNOPSIS
    Writes iso\tiny11-install.iso to a USB drive with Rufus, then checks the drive.

.DESCRIPTION
    1. Checks the ISO with Test-InstallIso.ps1 -Installer: install.cmd, PowerShell 7 and
       the first sign-in command of Copy-InstallerToUsb.ps1 (New-InstallerIso.ps1 adds
       them). When a check fails, it warns: run Copy-InstallerToUsb.ps1 on the drive
       afterwards.
    2. Lists the USB disks: at least one must be plugged in.
    3. Prepares Rufus in portable mode, with a rufus.ini beside rufus.exe (settings kept
       there rather than in the registry):
         - the options of the "Windows User Experience" dialog all unchecked: the answer
           file of the ISO (tiny11's, plus the first sign-in command) already does what
           they do, and the answer file Rufus would add (sources\$OEM$\$$\Panther)
           could take precedence over it;
         - the check for Rufus updates disabled (no prompt at first start):
           Get-Tiny11Tools.ps1 downloads the latest Rufus.
    4. Starts Rufus with the ISO selected, and waits for it to close. Rufus has no
       command line to write a drive: choose the drive under "Device", click START,
       confirm the dialogs (OK in "Windows User Experience", OK to erase the drive),
       wait for READY, then close Rufus.
    5. Checks the drive written with Test-InstallIso.ps1 -Installer: the same, plus no
       answer file added by Rufus.

    Rufus is taken from iso\ (rufus-<version>.exe), and downloaded there with
    Get-Tiny11Tools.ps1 when missing.

    Needs administrator rights (mounting the ISO; Rufus asks for them anyway). Works with
    Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER IsoPath
    The ISO to write. Default: iso\tiny11-install.iso at the root of the repository.

.PARAMETER Rufus
    Path to rufus.exe. Default: the latest rufus-*.exe in iso\.

.PARAMETER FileSystem
    File system Rufus preselects: NTFS, FAT32 or exFAT. Default: Rufus' choice (NTFS
    with a UEFI:NTFS partition when install.wim is over 4 GB).

.PARAMETER KeepRufusOptions
    Leaves rufus.ini alone: the options of the "Windows User Experience" dialog stay as
    last chosen.

.EXAMPLE
    .\scripts\Write-IsoToUsb.ps1
    .\scripts\Write-IsoToUsb.ps1 -IsoPath D:\iso\Win11-install.iso
    .\scripts\Write-IsoToUsb.ps1 -WhatIf
#>
#Requires -RunAsAdministrator
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$IsoPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'iso\tiny11-install.iso'),
    [string]$Rufus,
    [ValidateSet('NTFS', 'FAT32', 'exFAT')]
    [string]$FileSystem,
    [switch]$KeepRufusOptions
)

$ErrorActionPreference = 'Stop'
$isoFolder = Join-Path (Split-Path -Parent $PSScriptRoot) 'iso'
$checker   = Join-Path $PSScriptRoot 'Test-InstallIso.ps1'

# rufus.ini settings (src\settings.h and src\rufus.h of Rufus):
#  - WindowsUserExperienceOptions: high word = options saved (UNATTEND_DEFAULT_MASK,
#    0x16FF), low word = options checked (none);
#  - UpdateCheckInterval: -1 = never, without the first-start prompt.
$rufusSettings = [ordered]@{
    WindowsUserExperienceOptions = [string](0x16FF -shl 16)
    UpdateCheckInterval          = '-1'
}

# Sets Key = Value lines of an ini file (ASCII, as Rufus reads a file without BOM),
# keeping the other lines
function Set-IniValue([string]$Path, $Values) {
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $Path) { foreach ($line in [IO.File]::ReadAllLines($Path)) { $lines.Add($line) } }
    foreach ($key in $Values.Keys) {
        $entry = "$key = $($Values[$key])"
        $index = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match "^\s*$([regex]::Escape($key))\s*=") { $index = $i; break }
        }
        if ($index -ge 0) { $lines[$index] = $entry } else { $lines.Add($entry) }
    }
    [IO.File]::WriteAllText($Path, (($lines -join "`r`n") + "`r`n"), (New-Object Text.ASCIIEncoding))
}

# --- 1. ISO -------------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) {
    throw "ISO not found: $IsoPath. Make it with New-Tiny11Iso.ps1, then New-InstallerIso.ps1."
}
$IsoPath = (Resolve-Path -LiteralPath $IsoPath).ProviderPath

$global:LASTEXITCODE = 0
& $checker -Path $IsoPath -Installer
if ($LASTEXITCODE -ne 0) {
    Write-Warning "$IsoPath is not ready (see above): run Copy-InstallerToUsb.ps1 on the drive afterwards, or write the ISO made by New-InstallerIso.ps1."
}

# --- 2. USB disks -------------------------------------------------------------------
$disks = @(Get-Disk | Where-Object { $_.BusType -eq 'USB' } | Sort-Object Number)
if ($disks.Count -eq 0) { throw 'No USB disk found: plug in the USB drive to write.' }
Write-Host 'USB disks (the one chosen in Rufus is erased):'
foreach ($disk in $disks) {
    Write-Host ("  disk {0}: {1}, {2:N1} GB" -f $disk.Number, $disk.FriendlyName, ($disk.Size / 1GB))
}

# --- 3. Rufus -----------------------------------------------------------------------
if (-not $Rufus) {
    $find = { Get-ChildItem -LiteralPath $isoFolder -Filter 'rufus-*.exe' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1 }
    $found = & $find
    if (-not $found) {
        & (Join-Path $PSScriptRoot 'Get-Tiny11Tools.ps1') -Destination $isoFolder -SkipTiny11Maker -SkipOscdimg | Out-Null
        $found = & $find
    }
    if (-not $found) { throw "Rufus not found in ${isoFolder}: download it with Get-Tiny11Tools.ps1, or give it with -Rufus." }
    $Rufus = $found.FullName
}
if (-not (Test-Path -LiteralPath $Rufus -PathType Leaf)) { throw "Rufus not found: $Rufus" }
$Rufus = (Resolve-Path -LiteralPath $Rufus).ProviderPath

if (-not $KeepRufusOptions) {
    $ini = Join-Path (Split-Path -Parent $Rufus) 'rufus.ini'
    if ($PSCmdlet.ShouldProcess($ini, 'Uncheck the Windows User Experience options, disable the update check')) {
        Set-IniValue $ini $rufusSettings
        Write-Host "[+] $ini : Windows User Experience options unchecked, update check disabled."
    }
}

# --- 4. Writing ---------------------------------------------------------------------
$arguments = @('-g', '-i', "`"$IsoPath`"")
if ($FileSystem) { $arguments += @('-f', $FileSystem) }
if (-not $PSCmdlet.ShouldProcess($IsoPath, "Write to a USB drive with $Rufus")) { return }

Write-Host ''
Write-Host 'In Rufus:' -ForegroundColor Cyan
Write-Host '  1. Device: choose the USB drive (check its size and name above).'
Write-Host '  2. START, then OK in "Windows User Experience" (leave every option unchecked).'
Write-Host '  3. OK to erase the drive; wait for READY, then close Rufus.'
Write-Host 'Waiting for Rufus to close...'
Start-Process -FilePath $Rufus -ArgumentList $arguments -Wait

# --- 5. Check -----------------------------------------------------------------------
$written = @(Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Removable' } |
    ForEach-Object { "$($_.DriveLetter):\" } |
    Where-Object { (Test-Path -LiteralPath "${_}setup.exe") -and (Test-Path -LiteralPath "${_}sources\boot.wim") })
if ($written.Count -eq 0) {
    Write-Warning 'No Windows install USB drive found: was the writing cancelled?'
    exit 1
}

$problems = 0
foreach ($root in $written) {
    Write-Host ''
    $global:LASTEXITCODE = 0
    & $checker -Path $root -Installer
    if ($LASTEXITCODE -ne 0) { $problems++ }
}
if ($problems -gt 0) {
    Write-Warning 'The drive is not ready: run .\scripts\Copy-InstallerToUsb.ps1, and remove sources\$OEM$ if Rufus added an answer file.'
    exit 1
}
Write-Host ''
Write-Host '[+] The USB drive is ready.' -ForegroundColor Green
