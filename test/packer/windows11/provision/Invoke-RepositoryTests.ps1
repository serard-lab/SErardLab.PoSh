# Run by Vagrant in the VM, as administrator, under Windows PowerShell 5.1. Unzips the
# working copy sent by the Vagrantfile (New-RepositoryArchive.ps1), then:
#   1. Test-Installation.ps1: checks that the bootstrap installed everything the
#      repository lists (winget packages, VS Code extensions, repositories...);
#   2. the tests, with the tags that change the machine: the VM is a disposable copy of
#      the box, so SERARDLAB_DISPOSABLE_MACHINE lets them run, as on a GitHub Actions
#      runner.
# The tests run even when the check fails. Exits with 1 when either fails: Vagrant then
# reports a failure.

param(
    [string]$ZipPath = 'C:\Windows\Temp\SErardLab.PoSh.zip',
    [string]$Destination = 'C:\SErardLab.PoSh-tests',
    # Comma-separated: Vagrant passes it as one string
    [string]$Include = 'System'
)

$ErrorActionPreference = 'Stop'
$pwshExe = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
if (-not (Test-Path -LiteralPath $pwshExe)) { throw "PowerShell 7 is missing ($pwshExe): did the bootstrap finish when the box was made?" }
if (-not (Test-Path -LiteralPath $ZipPath)) { throw "$ZipPath is missing: the Vagrantfile uploads it." }

if (Test-Path -LiteralPath $Destination) { Remove-Item -LiteralPath $Destination -Recurse -Force }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory($ZipPath, $Destination)
Write-Host "Repository unzipped in $Destination."

Write-Host ''
Write-Host 'Checking the installation...'
try {
    $global:LASTEXITCODE = 0
    & (Join-Path $Destination 'test\packer\windows11\provision\Test-Installation.ps1') -RepositoryPath $Destination
    $installed = ($LASTEXITCODE -eq 0)
}
catch {
    Write-Host "The check failed: $($_.Exception.Message)"
    $installed = $false
}

Write-Host ''
$env:SERARDLAB_DISPOSABLE_MACHINE = '1'
$tags = @($Include -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$tests = Join-Path $Destination 'test\Invoke-Tests.ps1'
Write-Host "Running the tests, with $($tags -join ', ')..."
& $pwshExe -NoProfile -ExecutionPolicy Bypass -File $tests -Include $tags
$code = $LASTEXITCODE
Write-Host "Tests finished with exit code $code."
if (-not $installed) {
    Write-Host 'The installation is incomplete (see the checks above).'
    exit 1
}
exit $code
