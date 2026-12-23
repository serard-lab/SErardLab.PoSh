<#
.SYNOPSIS
    Zips the working copy of the repository, for the Vagrant VM.

.DESCRIPTION
    Puts in a zip the files git knows of or would add: the tracked files as they are
    on disk, changes not committed included, and the new files that .gitignore does not
    exclude. The ISOs, the Packer output and the test results are left out.

    The Vagrantfile runs it before "vagrant up" and "vagrant provision", so that the VM
    tests the current branch, not main.

.PARAMETER Destination
    The zip to write, replaced if it exists. Default: work\repository.zip in this folder.

.EXAMPLE
    .\test\packer\windows11\New-RepositoryArchive.ps1
#>
[CmdletBinding()]
param(
    [string]$Destination
)

$ErrorActionPreference = 'Stop'
# Here and not as the default value: Windows PowerShell 5.1 started with -File leaves
# $PSScriptRoot empty there
if (-not $Destination) { $Destination = Join-Path $PSScriptRoot 'work\repository.zip' }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).ProviderPath
# Names as they are, in UTF-8, not quoted with octal escapes
$encoding = [Console]::OutputEncoding
try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
    $names = @(git -C $root -c core.quotePath=false ls-files --cached --others --exclude-standard)
}
finally {
    [Console]::OutputEncoding = $encoding
}
if ($LASTEXITCODE -ne 0) { throw "git ls-files failed in $root." }
$Destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
$partial = "$Destination.partial"
# A file deleted but not committed yet is still in the index; the zip itself, if git
# does not ignore where it goes, is not part of the working copy
$names = @($names | Sort-Object -Unique | Where-Object {
        $full = [IO.Path]::GetFullPath((Join-Path $root $_))
        ($full -ne $Destination) -and ($full -ne $partial) -and (Test-Path -LiteralPath $full -PathType Leaf)
    })
if ($names.Count -eq 0) { throw "No file to archive in $root." }

$folder = Split-Path -Parent $Destination
if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Force }

$zip = [IO.Compression.ZipFile]::Open($partial, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($name in $names) {
        # git gives / separators, which zip entries use too
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, (Join-Path $root $name), $name,
            [IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
}
finally {
    $zip.Dispose()
}
Move-Item -LiteralPath $partial -Destination $Destination -Force
Write-Host "$($names.Count) files of $root in $Destination."
