<#
.SYNOPSIS
    Downloads Rufus, tiny11maker.ps1 and oscdimg.exe into iso\, to make the tiny11
    install media.

.DESCRIPTION
    - Rufus (pbatard/rufus): the latest release, rufus-<version>.exe, which writes an
      ISO to a USB drive (Write-IsoToUsb.ps1). Checked against the SHA-256 GitHub
      publishes for it, and against its Authenticode signature (Akeo Consulting).
    - tiny11maker.ps1 and its autounattend.xml (ntdevlabs/tiny11builder), the script
      version of tiny11, which New-Tiny11Iso.ps1 runs without any prompt. Taken from a
      fixed commit and checked against fixed SHA-256 hashes: the script runs as
      administrator, so a new version is adopted only by changing this file. The files
      go into iso\tiny11maker-<commit>.
    - oscdimg.exe 2.56, which builds the ISOs (New-InstallerIso.ps1, tiny11maker.ps1),
      from Microsoft's symbol server, the copy tiny11maker.ps1 itself downloads. It is
      not Authenticode-signed: it is checked against a fixed SHA-256. The Windows ADK
      has a signed one (Initialize-HyperVHost.ps1 installs it): New-InstallerIso.ps1
      prefers it.

    Older versions are removed; a file already there with the right SHA-256 is not
    downloaded again. iso\ is ignored by git.

    The chain, from a Windows 11 ISO of Microsoft to a USB drive:
      New-Tiny11Iso.ps1     Microsoft ISO -> iso\tiny11.iso
      New-InstallerIso.ps1  iso\tiny11.iso -> iso\tiny11-install.iso (install.cmd...)
      Write-IsoToUsb.ps1    iso\tiny11-install.iso -> USB drive, with Rufus

    Set GH_TOKEN (or GITHUB_TOKEN) to avoid GitHub's limit of 60 API requests an hour.
    Works with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER Destination
    Download folder. Default: iso\ at the root of the repository.

.PARAMETER Architecture
    Rufus build: x64 or arm64. Default: the architecture of this machine.

.PARAMETER SkipRufus
    Does not download Rufus.

.PARAMETER SkipTiny11Maker
    Does not download tiny11maker.ps1.

.PARAMETER SkipOscdimg
    Does not download oscdimg.exe.

.EXAMPLE
    .\scripts\Get-Tiny11Tools.ps1
    .\scripts\Get-Tiny11Tools.ps1 -SkipRufus
    .\scripts\Get-Tiny11Tools.ps1 -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Destination = (Join-Path (Split-Path -Parent $PSScriptRoot) 'iso'),
    [ValidateSet('x64', 'arm64')]
    [string]$Architecture,
    [switch]$SkipRufus,
    [switch]$SkipTiny11Maker,
    [switch]$SkipOscdimg
)

$ErrorActionPreference = 'Stop'

# tiny11maker.ps1 "Release: 09-07-25", the last commit that changed it (2025-09-12).
# To adopt a newer version: read its changes, then update the commit and the hashes.
$tiny11Commit = 'af06d5ab5748183127a4d778be79dbfb322975c8'
$tiny11Files  = [ordered]@{
    'tiny11maker.ps1'  = '7A7BAFFA75742D9AE9512936D72887931C8BC2A91AC16CCD451A8869752B6F5E'
    'autounattend.xml' = 'ED9837AB4A19C812D28E20F5278CA5BB25815A6A01D1CADDBCE157BE5D519DBA'
}
# oscdimg.exe 2.56 on Microsoft's symbol server: the URL names this exact file
$oscdimgUrl    = 'https://msdl.microsoft.com/download/symbols/oscdimg.exe/3D44737265000/oscdimg.exe'
$oscdimgSha256 = 'F5129F313ED7EB46F2677CF522E64264A225F226307ED0DDB52BB14C46E7CFDD'

if (-not $Architecture) {
    $Architecture = 'x64'
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { $Architecture = 'arm64' }
}
$Destination = [IO.Path]::GetFullPath($Destination)

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$token = $env:GH_TOKEN
if (-not $token) { $token = $env:GITHUB_TOKEN }

# A new client for each request: WebClient clears its headers after a request, and the
# GitHub API refuses requests without User-Agent. The token goes to the API only:
# release files are served by another host.
function Invoke-Web([string]$Url, [string]$OutFile, [switch]$Api) {
    $web = New-Object Net.WebClient
    try {
        $web.Headers['User-Agent'] = 'Get-Tiny11Tools.ps1'
        if ($Api -and $token) { $web.Headers['Authorization'] = "Bearer $token" }
        if ($OutFile) { $web.DownloadFile($Url, $OutFile) }
        else { return $web.DownloadString($Url) }
    }
    finally { $web.Dispose() }
}

# SHA-256 of a file, in upper case. Get-FileHash would print a line under -WhatIf in 5.1.
function Get-Sha256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return (($sha.ComputeHash($stream) | ForEach-Object { $_.ToString('X2') }) -join '') }
    finally { $sha.Dispose(); $stream.Dispose() }
}

function Get-LatestRelease([string]$Repository) {
    return Invoke-Web "https://api.github.com/repos/$Repository/releases/latest" -Api | ConvertFrom-Json
}

# The release asset of that name, with its expected SHA-256: GitHub's digest, or else a
# <name>.sha256 asset of the release
function Get-ReleaseAsset($Release, [string]$Name) {
    $asset = $Release.assets | Where-Object { $_.name -eq $Name } | Select-Object -First 1
    if (-not $asset) { throw "$Name not found in release $($Release.tag_name) ($($Release.html_url))." }

    $expected = $null
    if ($asset.PSObject.Properties['digest'] -and "$($asset.digest)" -match '^sha256:([0-9a-fA-F]{64})$') {
        $expected = $Matches[1]
    }
    else {
        $sums = $Release.assets | Where-Object { $_.name -eq "$Name.sha256" } | Select-Object -First 1
        if ($sums -and (Invoke-Web $sums.browser_download_url) -match '\b([0-9a-fA-F]{64})\b') { $expected = $Matches[1] }
    }
    if (-not $expected) { throw "No SHA-256 published for $Name in release $($Release.tag_name)." }
    return [pscustomobject]@{ Name = $Name; Url = $asset.browser_download_url; Size = $asset.size; Sha256 = $expected.ToUpperInvariant() }
}

# Downloads the asset into Folder, unless the file there already has its SHA-256.
# Returns the path, and whether it was downloaded.
function Save-Asset($Asset, [string]$Folder = $Destination) {
    $path = Join-Path $Folder $Asset.Name
    if ((Test-Path -LiteralPath $path) -and (Get-Sha256 $path) -eq $Asset.Sha256) {
        Write-Host "[=] $path is already up to date."
        return [pscustomobject]@{ Path = $path; Downloaded = $false }
    }
    if (-not $PSCmdlet.ShouldProcess($path, "Download $($Asset.Url)")) {
        return [pscustomobject]@{ Path = $path; Downloaded = $false }
    }

    if (-not (Test-Path -LiteralPath $Folder)) { New-Item -ItemType Directory -Path $Folder -Force | Out-Null }
    # Downloaded under a temporary name: an interrupted download never looks complete
    $partial = "$path.partial"
    try {
        if ($Asset.Size) { Write-Host "Downloading $($Asset.Name) ($([math]::Round($Asset.Size / 1MB, 1)) MB)..." }
        else { Write-Host "Downloading $($Asset.Name)..." }
        Invoke-Web $Asset.Url -OutFile $partial
        $actual = Get-Sha256 $partial
        if ($actual -ne $Asset.Sha256) { throw "Checksum mismatch for $($Asset.Name): $actual instead of $($Asset.Sha256)." }
        Move-Item -LiteralPath $partial -Destination $path -Force
    }
    finally {
        Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
    }
    Write-Host "[+] Downloaded $path"
    return [pscustomobject]@{ Path = $path; Downloaded = $true }
}

# Removes the files and folders of Destination matching Filter, except Keep
function Remove-OlderVersion([string]$Filter, [string[]]$Keep) {
    Get-ChildItem -LiteralPath $Destination -Filter $Filter -ErrorAction SilentlyContinue |
        Where-Object { $Keep -notcontains $_.Name } |
        ForEach-Object {
            if ($PSCmdlet.ShouldProcess($_.FullName, 'Remove an older version')) {
                Remove-Item -LiteralPath $_.FullName -Recurse -Force
                Write-Host "[-] Removed $($_.FullName)"
            }
        }
}

# --- Rufus ----------------------------------------------------------------------
if (-not $SkipRufus) {
    $release = Get-LatestRelease 'pbatard/rufus'
    $version = $release.tag_name.TrimStart('v')
    $name = "rufus-$version.exe"
    if ($Architecture -eq 'arm64') { $name = "rufus-${version}_arm64.exe" }
    $file = Save-Asset (Get-ReleaseAsset $release $name)

    if (Test-Path -LiteralPath $file.Path) {
        $signature = Get-AuthenticodeSignature -LiteralPath $file.Path
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'Akeo') {
            Remove-Item -LiteralPath $file.Path -Force
            throw "$name is not signed by Akeo Consulting (signature: $($signature.Status), $($signature.SignerCertificate.Subject)): removed."
        }
    }
    Remove-OlderVersion 'rufus-*.exe' @($name)
}

# --- tiny11maker.ps1 -----------------------------------------------------------
if (-not $SkipTiny11Maker) {
    $folderName = 'tiny11maker-' + $tiny11Commit.Substring(0, 7)
    $folder = Join-Path $Destination $folderName
    foreach ($name in $tiny11Files.Keys) {
        $asset = [pscustomobject]@{
            Name   = $name
            Url    = "https://raw.githubusercontent.com/ntdevlabs/tiny11builder/$tiny11Commit/$name"
            Size   = 0
            Sha256 = $tiny11Files[$name]
        }
        Save-Asset $asset $folder | Out-Null
    }
    Remove-OlderVersion 'tiny11maker-*' @($folderName)
}

# --- oscdimg.exe ----------------------------------------------------------------
if (-not $SkipOscdimg) {
    Save-Asset ([pscustomobject]@{ Name = 'oscdimg.exe'; Url = $oscdimgUrl; Size = 0; Sha256 = $oscdimgSha256 }) | Out-Null
}

# Only when run from a console, not from another script
if (-not $MyInvocation.PSCommandPath) {
    Write-Host ''
    Write-Host 'Next steps (in an administrator console):' -ForegroundColor Green
    Write-Host '  .\scripts\New-Tiny11Iso.ps1 <Windows 11 ISO of Microsoft>'
    Write-Host '  .\scripts\New-InstallerIso.ps1'
    Write-Host '  .\scripts\Write-IsoToUsb.ps1'
}
