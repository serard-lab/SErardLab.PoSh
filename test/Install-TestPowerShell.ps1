<#
.SYNOPSIS
    Installs the latest PowerShell 7 on a GitHub Actions runner, for the tests.

.DESCRIPTION
    The runner's pwsh may be older than the 7.7 that some scripts require. Downloads the
    official zip of the latest release (SHA-256 checked against hashes.sha256), extracts
    it to $env:RUNNER_TEMP\pwsh and puts it first in the PATH of the following steps.
    Uses GITHUB_TOKEN, when set, for the GitHub API (rate limit).
#>
[CmdletBinding()]
param(
    [string]$Destination = (Join-Path $env:RUNNER_TEMP 'pwsh')
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$headers = @{ 'User-Agent' = 'SErardLab.PoSh-tests' }
if ($env:GITHUB_TOKEN) { $headers['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
$release = Invoke-RestMethod -Uri 'https://api.github.com/repos/PowerShell/PowerShell/releases/latest' -Headers $headers
$tag = $release.tag_name.TrimStart('v')
$name = "PowerShell-$tag-win-x64.zip"
$asset = $release.assets | Where-Object { $_.name -eq $name }
$sums = $release.assets | Where-Object { $_.name -eq 'hashes.sha256' }
if (-not $asset -or -not $sums) { throw "$name or hashes.sha256 not found in PowerShell release v$tag." }

$zip = Join-Path $env:RUNNER_TEMP $name
$sumFile = Join-Path $env:RUNNER_TEMP 'hashes.sha256'
Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip
Invoke-WebRequest -Uri $sums.browser_download_url -OutFile $sumFile
$line = Get-Content -LiteralPath $sumFile | Where-Object { $_ -match "^([0-9a-fA-F]{64})\s+\*?$([regex]::Escape($name))\s*$" }
if (-not $line) { throw "No checksum for $name." }
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne ($line -split '\s+')[0]) { throw "Checksum mismatch for $name." }

Expand-Archive -LiteralPath $zip -DestinationPath $Destination -Force
if ($env:GITHUB_PATH) { Add-Content -LiteralPath $env:GITHUB_PATH -Value $Destination -Encoding utf8 }
& (Join-Path $Destination 'pwsh.exe') -NoProfile -Command '"Installed PowerShell $($PSVersionTable.PSVersion) in $PSHOME"'
