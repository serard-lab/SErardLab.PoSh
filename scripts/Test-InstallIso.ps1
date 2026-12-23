<#
.SYNOPSIS
    Checks Windows install media made by the scripts: an ISO, a folder, or a USB drive.

.DESCRIPTION
    Checks, and prints with [+] or [-]:
      - Windows install media: setup.exe, sources\boot.wim, the UEFI boot file, an
        install.wim/install.esd that dism can read;
      - with -Edition: a single image, of that edition (tiny11 keeps one);
      - with -Installer: what New-InstallerIso.ps1 / Copy-InstallerToUsb.ps1 add:
        install.cmd, the PowerShell 7 zip with its .sha256, autounattend.xml with the first
        sign-in command, no autounattend.xml.bak, and no answer file added by Rufus
        (sources\$OEM$\$$\Panther\unattend.xml).

    An ISO is mounted read-only (administrator rights), then dismounted. Exits with code 1
    when a check fails. Works with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER Path
    An .iso file, or the root of install media (folder or drive, for example E:\).

.PARAMETER Edition
    Edition id the media must hold, alone: Professional, Core...

.PARAMETER Installer
    Checks what New-InstallerIso.ps1 adds.

.EXAMPLE
    .\scripts\Test-InstallIso.ps1 .\iso\tiny11.iso -Edition Professional
    .\scripts\Test-InstallIso.ps1 .\iso\tiny11-install.iso -Edition Professional -Installer
    .\scripts\Test-InstallIso.ps1 E:\ -Installer
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [string]$Path,
    [string]$Edition,
    [switch]$Installer
)

$ErrorActionPreference = 'Stop'

# Images of a WIM/ESD (Index, EditionId), read with dism.exe. Throws when dism cannot
# read it.
function Get-WimImage([string]$ImagePath) {
    $output = & dism.exe /English /Get-WimInfo "/WimFile:$ImagePath"
    if ($LASTEXITCODE -ne 0) { throw "dism cannot read it (code $LASTEXITCODE)" }
    $images = @()
    foreach ($line in $output) {
        if ($line -match '^Index\s*:\s*(\d+)') { $images += [pscustomobject]@{ Index = [int]$Matches[1]; EditionId = '' } }
    }
    foreach ($image in $images) {
        $details = & dism.exe /English /Get-WimInfo "/WimFile:$ImagePath" "/Index:$($image.Index)"
        $line = $details | Where-Object { $_ -match '^Edition\s*:' } | Select-Object -First 1
        if ($line -match '^Edition\s*:\s*(.*)$') { $image.EditionId = $Matches[1].Trim() }
    }
    return $images
}

# What install media at Root holds
function Get-MediaFact([string]$Root) {
    $installImage = @('install.wim', 'install.esd') | ForEach-Object { Join-Path $Root "sources\$_" } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    $images = @()
    $imageError = $null
    if ($installImage) {
        try { $images = @(Get-WimImage $installImage) } catch { $imageError = $_.Exception.Message }
    }
    $unattend = Join-Path $Root 'autounattend.xml'
    $zips = @(Get-ChildItem -LiteralPath (Join-Path $Root 'PowerShell') -Filter 'PowerShell-*.zip' -ErrorAction SilentlyContinue)
    return [pscustomobject]@{
        Setup         = (Test-Path -LiteralPath (Join-Path $Root 'setup.exe')) -and (Test-Path -LiteralPath (Join-Path $Root 'sources\boot.wim'))
        UefiBoot      = Test-Path -LiteralPath (Join-Path $Root 'efi\microsoft\boot\efisys.bin')
        InstallImage  = $installImage
        Images        = $images
        ImageError    = $imageError
        Unattend      = if (Test-Path -LiteralPath $unattend) { [IO.File]::ReadAllText($unattend) } else { $null }
        InstallCmd    = Test-Path -LiteralPath (Join-Path $Root 'install.cmd')
        PowerShellZip = @($zips | Where-Object { Test-Path -LiteralPath "$($_.FullName).sha256" }).Count
        Backup        = Test-Path -LiteralPath (Join-Path $Root 'autounattend.xml.bak')
        RufusAnswers  = Test-Path -LiteralPath (Join-Path $Root 'sources\$OEM$\$$\Panther\unattend.xml')
    }
}

# The checks: Text, and Ok ($true/$false)
function Get-MediaCheck($Fact, [string]$Edition, [switch]$Installer) {
    $checks = New-Object System.Collections.Generic.List[object]
    $add = { param($Ok, $Text) $checks.Add([pscustomobject]@{ Ok = [bool]$Ok; Text = $Text }) }

    & $add $Fact.Setup 'Windows install media (setup.exe, sources\boot.wim)'
    & $add $Fact.UefiBoot 'UEFI boot file (efi\microsoft\boot\efisys.bin)'
    if (-not $Fact.InstallImage) { & $add $false 'sources\install.wim or install.esd' }
    elseif ($Fact.ImageError) { & $add $false "$(Split-Path -Leaf $Fact.InstallImage) readable: $($Fact.ImageError)" }
    else { & $add $true "$(Split-Path -Leaf $Fact.InstallImage): $(@($Fact.Images).Count) image(s)" }

    if ($Edition -and -not $Fact.ImageError -and $Fact.InstallImage) {
        $editions = @($Fact.Images | ForEach-Object { $_.EditionId })
        & $add ($editions.Count -eq 1 -and $editions[0] -eq $Edition) "a single image, of the edition $Edition (found: $($editions -join ', '))"
    }

    if ($Installer) {
        $hasMarker = $Fact.Unattend -and $Fact.Unattend -match [regex]::Escape('SErardLab.PoSh setup')
        & $add $Fact.InstallCmd 'install.cmd'
        & $add ($Fact.PowerShellZip -ge 1) 'PowerShell 7 zip with its .sha256 (PowerShell\)'
        & $add $hasMarker 'first sign-in command in autounattend.xml'
        & $add (-not $Fact.Backup) 'no autounattend.xml.bak'
        & $add (-not $Fact.RufusAnswers) 'no answer file added by Rufus (sources\$OEM$\$$\Panther\unattend.xml)'
    }
    return $checks
}

if (-not (Test-Path -LiteralPath $Path)) { throw "Not found: $Path" }
$item = Get-Item -LiteralPath $Path
$isIso = -not $item.PSIsContainer
if ($isIso) {
    $isoPath = $item.FullName
    # Read-only: mounted even under -WhatIf of a calling script
    $image = Mount-DiskImage -ImagePath $isoPath -Access ReadOnly -PassThru -WhatIf:$false
    try {
        $letter = ($image | Get-Volume).DriveLetter
        if (-not $letter) { throw "$isoPath is mounted without a drive letter." }
        $fact = Get-MediaFact "${letter}:\"
    }
    finally { Dismount-DiskImage -ImagePath $isoPath -WhatIf:$false | Out-Null }
}
else {
    $fact = Get-MediaFact $item.FullName
}

Write-Host "Checking $($item.FullName):"
$failed = 0
foreach ($check in Get-MediaCheck $fact $Edition -Installer:$Installer) {
    if ($check.Ok) { Write-Host "  [+] $($check.Text)" }
    else { Write-Host "  [-] $($check.Text)" -ForegroundColor Red; $failed++ }
}
if ($failed -gt 0) {
    Write-Host "$failed check(s) failed." -ForegroundColor Red
    exit 1
}
Write-Host 'All checks passed.' -ForegroundColor Green
