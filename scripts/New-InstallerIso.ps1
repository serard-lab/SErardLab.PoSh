<#
.SYNOPSIS
    Makes a copy of a Windows ISO prepared like the install USB drive: install.cmd,
    PowerShell 7 and the first sign-in command of Copy-InstallerToUsb.ps1.

.DESCRIPTION
    1. Mounts the ISO (read-only) and copies its content into a working folder.
    2. Runs Copy-InstallerToUsb.ps1 -Path on that folder, as on the USB drive:
       install.cmd and PowerShell 7 at the root, and the first sign-in command added to
       the ISO's own autounattend.xml (tiny11's, for instance), or to a minimal one.
    3. Builds the new ISO with oscdimg, bootable in BIOS and UEFI like the original,
       with the same volume label.

    Write-IsoToUsb.ps1 then writes the result to a USB drive with Rufus: the drive
    already holds everything, so Copy-InstallerToUsb.ps1 is not needed on it (running
    it again only refreshes PowerShell 7). test\packer\windows11 installs it in a VM.

    Without -WorkPath, the working folder is iso\work\installer in the repository
    (ignored by git), removed at the end.
    With -WorkPath, it is kept between runs: only what changed is copied again, and the
    PowerShell 7 zip is not downloaded again while it is the latest release.

    Needs administrator rights (mounting the ISO) and oscdimg.exe: the Deployment Tools
    of the Windows ADK (Initialize-HyperVHost.ps1 installs them), or else iso\oscdimg.exe,
    downloaded with Get-Tiny11Tools.ps1 when missing. Works with Windows PowerShell 5.1 and
    PowerShell 7.

.PARAMETER SourceIso
    The Windows ISO to start from (tiny11, Microsoft's...). It is not changed. Default:
    iso\tiny11.iso at the root of the repository (New-Tiny11Iso.ps1 makes it).

.PARAMETER OutputIso
    The ISO to create. Default: next to the source, named <source>-install.iso:
    iso\tiny11-install.iso for iso\tiny11.iso, the ISO Write-IsoToUsb.ps1 writes.

.PARAMETER WorkPath
    Working copy of the ISO content, kept between runs. Default: iso\work\installer,
    removed at the end.

.PARAMETER Architecture
    PowerShell 7 builds to copy, as for Copy-InstallerToUsb.ps1: x64 (default), arm64,
    or both.

.PARAMETER SkipPowerShell
    Does not copy PowerShell 7 (install.cmd then lets the bootstrap download it).

.PARAMETER SkipAutounattend
    Leaves autounattend.xml alone.

.PARAMETER VolumeLabel
    Volume label of the new ISO. Default: the label of the source ISO.

.PARAMETER Oscdimg
    Path to oscdimg.exe. Default: PATH, Windows ADK, then iso\oscdimg.exe.

.PARAMETER Force
    Overwrites -OutputIso if it exists.

.EXAMPLE
    .\scripts\New-InstallerIso.ps1
    .\scripts\New-InstallerIso.ps1 D:\iso\Win11.iso -OutputIso D:\iso\Win11-serardlab.iso -Force
    .\scripts\New-InstallerIso.ps1 D:\iso\tiny11.iso -WorkPath D:\work\tiny11 -Architecture x64, arm64
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$SourceIso = (Join-Path (Split-Path -Parent $PSScriptRoot) 'iso\tiny11.iso'),
    [string]$OutputIso,
    [string]$WorkPath,
    [ValidateSet('x64', 'arm64')]
    [string[]]$Architecture = 'x64',
    [switch]$SkipPowerShell,
    [switch]$SkipAutounattend,
    [string]$VolumeLabel,
    [string]$Oscdimg,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$copyScript = Join-Path $PSScriptRoot 'Copy-InstallerToUsb.ps1'
$isoFolder  = Join-Path (Split-Path -Parent $PSScriptRoot) 'iso'

# PATH, Windows ADK (signed), then the copy of Get-Tiny11Tools.ps1
function Find-Oscdimg {
    $command = Get-Command oscdimg.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $arch = 'amd64'
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { $arch = 'arm64' }
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} "Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\$arch\Oscdimg\oscdimg.exe"),
        (Join-Path $isoFolder 'oscdimg.exe')
    )
    return $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}

# --- 0. Inputs ----------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $SourceIso -PathType Leaf)) { throw "ISO not found: $SourceIso" }
$SourceIso = (Resolve-Path -LiteralPath $SourceIso).ProviderPath
if (-not (Test-Path -LiteralPath $copyScript)) { throw "Copy-InstallerToUsb.ps1 not found: $copyScript" }

if (-not $OutputIso) {
    $OutputIso = Join-Path (Split-Path -Parent $SourceIso) ([IO.Path]::GetFileNameWithoutExtension($SourceIso) + '-install.iso')
}
$OutputIso = [IO.Path]::GetFullPath($OutputIso)
if ($OutputIso -eq $SourceIso) { throw 'The output ISO cannot be the source ISO.' }
if ((Test-Path -LiteralPath $OutputIso) -and -not $Force) { throw "$OutputIso already exists. Use -Force to overwrite it." }

if (-not $Oscdimg) {
    $Oscdimg = Find-Oscdimg
    if (-not $Oscdimg) {
        & (Join-Path $PSScriptRoot 'Get-Tiny11Tools.ps1') -Destination $isoFolder -SkipRufus -SkipTiny11Maker | Out-Null
        $Oscdimg = Find-Oscdimg
    }
}
if (-not $Oscdimg -or -not (Test-Path -LiteralPath $Oscdimg)) {
    throw 'oscdimg.exe not found: run Get-Tiny11Tools.ps1, or give it with -Oscdimg.'
}

$temporary = -not $WorkPath
if ($temporary) { $WorkPath = Join-Path $isoFolder 'work\installer' }
$WorkPath = [IO.Path]::GetFullPath($WorkPath)

try {
    # --- 1. Copy of the ISO ---------------------------------------------------------
    Write-Host "Copying $SourceIso into $WorkPath..."
    $image = Mount-DiskImage -ImagePath $SourceIso -Access ReadOnly -PassThru
    try {
        $volume = $image | Get-Volume
        if (-not $volume.DriveLetter) { throw "$SourceIso is mounted without a drive letter." }
        if (-not $VolumeLabel) { $VolumeLabel = $volume.FileSystemLabel }
        # /MIR: what Copy-InstallerToUsb.ps1 added last time goes away, except the
        # PowerShell folder (download cache); /A-:R: files from an ISO are read-only
        robocopy "$($volume.DriveLetter):\" $WorkPath /MIR /XD PowerShell /A-:R /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Host
        if ($LASTEXITCODE -ge 8) { throw "robocopy failed (code $LASTEXITCODE)." }
    }
    finally {
        Dismount-DiskImage -ImagePath $SourceIso | Out-Null
    }

    # --- 2. Copy-InstallerToUsb.ps1, as on the USB drive ----------------------------
    $arguments = @{ Path = $WorkPath; Architecture = $Architecture }
    if ($SkipPowerShell) { $arguments.SkipPowerShell = $true }
    if ($SkipAutounattend) { $arguments.SkipAutounattend = $true }
    & $copyScript @arguments
    # The backup of the original answer file has no use on the ISO
    Remove-Item -LiteralPath (Join-Path $WorkPath 'autounattend.xml.bak') -ErrorAction SilentlyContinue

    # --- 3. ISO ---------------------------------------------------------------------
    # BIOS (etfsboot.com) and UEFI (efisys.bin) boot, as on Microsoft's ISOs; both keep
    # the "Press any key to boot from CD or DVD" prompt, so that the machine boots from
    # its disk after Setup's first reboot
    $etfs = Join-Path $WorkPath 'boot\etfsboot.com'
    $efi  = Join-Path $WorkPath 'efi\microsoft\boot\efisys.bin'
    if (-not (Test-Path -LiteralPath $efi)) { throw "UEFI boot file not found: $efi. Is $SourceIso Windows install media?" }
    if (Test-Path -LiteralPath $etfs) { $bootData = "-bootdata:2#p0,e,b$etfs#pEF,e,b$efi" }
    else { $bootData = "-bootdata:1#pEF,e,b$efi" }

    # oscdimg: label of 32 characters at most, without spaces
    $label = ($VolumeLabel -replace '[^A-Za-z0-9_-]', '_')
    if (-not $label) { $label = 'WINDOWS' }
    if ($label.Length -gt 32) { $label = $label.Substring(0, 32) }

    $outputFolder = Split-Path -Parent $OutputIso
    if (-not (Test-Path -LiteralPath $outputFolder)) { New-Item -ItemType Directory -Path $outputFolder | Out-Null }
    # Built under a temporary name: an interrupted build never looks complete
    $partial = "$OutputIso.partial"
    Remove-Item -LiteralPath $partial -ErrorAction SilentlyContinue
    Write-Host "Building $OutputIso with $Oscdimg..."
    # -m: no size limit; -o: identical files stored once; -u2 -udfver102: UDF, for
    # install.wim over 4 GB
    & $Oscdimg -m -o -u2 -udfver102 "-l$label" $bootData $WorkPath $partial
    if ($LASTEXITCODE -ne 0) { throw "oscdimg failed (code $LASTEXITCODE)." }
    Move-Item -LiteralPath $partial -Destination $OutputIso -Force
}
finally {
    Remove-Item -LiteralPath "$OutputIso.partial" -Force -ErrorAction SilentlyContinue
    if ($temporary -and (Test-Path -LiteralPath $WorkPath)) {
        Remove-Item -LiteralPath $WorkPath -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
Write-Host "[+] $OutputIso is ready. Next:" -ForegroundColor Green
Write-Host '    .\scripts\Write-IsoToUsb.ps1'
Write-Host '    or the test VM: .\test\packer\windows11\New-Tiny11TestIso.ps1, then packer build'
