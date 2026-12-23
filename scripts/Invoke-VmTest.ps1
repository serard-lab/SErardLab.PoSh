<#
.SYNOPSIS
    Tests the whole chain, from a Windows 11 ISO of Microsoft to a machine set up and
    checked: tiny11 ISO, install.cmd at the first sign-in, Packer build, Vagrant checks.

.DESCRIPTION
    Not to be confused with the Pester tests (test\*.Tests.ps1, test\Invoke-Tests.ps1):
    this script runs them, among other things, in a VM set up from scratch.

    1. The ISOs of the USB drive: Update-Tiny11Iso.ps1 makes iso\tiny11.iso from the
       latest iso\Windows11_*.iso (tiny11maker.ps1), then iso\tiny11-install.iso: the
       same with install.cmd, PowerShell 7 and the first sign-in command that runs
       install.cmd at the end of OOBE (New-InstallerIso.ps1), and checks both.
    2. The test ISO: test\packer\windows11\New-Tiny11TestIso.ps1 makes
       test\packer\windows11\iso\tiny11-test.iso from iso\tiny11-install.iso, adding
       what a person would answer during Windows Setup, and WinRM for Packer; only when
       it is missing or older than that ISO or than New-Tiny11TestIso.ps1.
    3. The previous Packer VM (tiny11-serardlab), kept in Hyper-V by the last build, is
       removed with its disks.
    4. packer init, then packer build: the VM installs tiny11 from its answer file, runs
       install.cmd and the whole bootstrap (hours: Windows updates, Visual Studio...),
       then becomes a new Vagrant box. The previous box is kept until the build works.
       Packer's detailed log goes to test\packer\windows11\logs\packer-<date>.log.
    5. The copies made from the previous box are destroyed (vagrant destroy), and the
       new box replaces it (vagrant box add --force).
    6. vagrant up --provision: a disposable copy of the box gets the working copy of the
       repository, checks that everything the repository lists is installed
       (provision\Test-Installation.ps1: winget packages, VS Code extensions, Git, GitHub
       CLI, repositories), then runs test\Invoke-Tests.ps1 with -TestTags.
    7. When both pass, the copy is destroyed (unless -KeepVm); otherwise it is kept, to
       look at it (vagrant destroy -f when done), and the script exits with 1.

    Run it in a console as administrator (or as a member of Hyper-V Administrators, but
    New-Tiny11TestIso.ps1 needs administrator rights). Prepare the host first, once, with
    scripts\Initialize-HyperVHost.ps1. Step 11 of the bootstrap (GitHub CLI) shows a code to
    enter at https://github.com/login/device, in the VM console.

    Works with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER SourceIso
    The Windows 11 ISO of Microsoft. Default: the latest iso\Windows11_*.iso, by the
    build number in its name (Windows11_Client_x64_fr-fr_26300_9457.iso: 26300.9457).

.PARAMETER Edition
    The edition tiny11 keeps, for Update-Tiny11Iso.ps1. Default: Professional.

.PARAMETER SkipIso
    Skips step 1: uses the current iso\tiny11-install.iso.

.PARAMETER SkipBuild
    Skips steps 1 to 5: checks and tests a copy of the current box (minutes, not hours).

.PARAMETER SkipTests
    Skips steps 6 and 7: makes the new box and adds it to Vagrant, without the checks.

.PARAMETER TestTags
    The tags added to the default test run in the copy. Default: System.

.PARAMETER KeepVm
    Keeps the Vagrant copy after the tests, even when they pass.

.PARAMETER Headless
    Runs the Packer build without the VM console.

.PARAMETER OnError
    What packer build does on error: abort (default: keeps the VM, to look at it and to
    read its Windows Setup logs with test\packer\windows11\Get-VmSetupLog.ps1; the next
    run removes it), cleanup (deletes it), ask.

.EXAMPLE
    .\scripts\Invoke-VmTest.ps1
    .\scripts\Invoke-VmTest.ps1 -SourceIso D:\Win11_25H2_French_x64.iso
    .\scripts\Invoke-VmTest.ps1 -SkipIso
    .\scripts\Invoke-VmTest.ps1 -SkipBuild
    .\scripts\Invoke-VmTest.ps1 -SkipBuild -TestTags System, Network -KeepVm
    .\scripts\Invoke-VmTest.ps1 -SkipTests -OnError abort
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$SourceIso,
    [string]$Edition = 'Professional',
    [switch]$SkipIso,
    [switch]$SkipBuild,
    [switch]$SkipTests,
    [ValidateSet('System', 'Network', 'GitHub')]
    [string[]]$TestTags = @('System'),
    [switch]$KeepVm,
    [switch]$Headless,
    [ValidateSet('cleanup', 'abort', 'ask')]
    [string]$OnError = 'abort'
)

$ErrorActionPreference = 'Stop'
if ($SkipBuild -and $SkipTests) { throw '-SkipBuild and -SkipTests together leave nothing to do.' }

$repoRoot   = Split-Path -Parent $PSScriptRoot
$packerDir  = Join-Path $repoRoot 'test\packer\windows11'
$isoFolder  = Join-Path $repoRoot 'iso'
$installIso = Join-Path $isoFolder 'tiny11-install.iso'
$testIsoScript = Join-Path $packerDir 'New-Tiny11TestIso.ps1'
$testIso    = Join-Path $packerDir 'iso\tiny11-test.iso'
# Relative to the Packer template folder, as box_path wants
$newBoxPath = 'box/tiny11-serardlab.new.box'
$newBox     = Join-Path $packerDir 'box\tiny11-serardlab.new.box'
$box        = Join-Path $packerDir 'box\tiny11-serardlab.box'
$boxName    = 'serardlab/tiny11'
$packerVm   = 'tiny11-serardlab'
$started    = Get-Date

function Write-Step([string]$Text) {
    Write-Host ''
    Write-Host "=== $Text ===" -ForegroundColor Cyan
}

# The latest Windows11_*.iso, by the build number at the end of its name, then by date
function Find-WindowsIso([string]$Folder) {
    $isos = @(Get-ChildItem -LiteralPath $Folder -Filter 'Windows11_*.iso' -File -ErrorAction SilentlyContinue)
    if ($isos.Count -eq 0) {
        throw "No Windows11_*.iso in ${Folder}: download the Windows 11 ISO from https://www.microsoft.com/software-download/windows11 there, or give -SourceIso."
    }
    $latest = $isos | Sort-Object -Property @(
        @{ Expression = { if ($_.Name -match '_(\d+)_(\d+)\.iso$') { [version]"$($Matches[1]).$($Matches[2])" } else { [version]'0.0' } } }
        @{ Expression = { $_.LastWriteTime } }) | Select-Object -Last 1
    return $latest.FullName
}

function Get-Tool([string]$Name) {
    $command = Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) { throw "$Name not found: run .\scripts\Initialize-HyperVHost.ps1 first, as administrator." }
    return $command.Source
}

# Runs a tool from the Packer template folder (the Vagrantfile is found there), and
# throws when it fails
function Invoke-Tool([string]$Tool, [string[]]$Arguments, [switch]$NoThrow) {
    Write-Host "> $([IO.Path]::GetFileNameWithoutExtension($Tool)) $($Arguments -join ' ')" -ForegroundColor DarkGray
    $global:LASTEXITCODE = 0
    Push-Location -LiteralPath $packerDir
    # Out-Host: the output shows as it comes, and is not returned
    try { & $Tool @Arguments | Out-Host } finally { Pop-Location }
    if (-not $NoThrow -and $LASTEXITCODE -ne 0) {
        throw "$([IO.Path]::GetFileNameWithoutExtension($Tool)) $($Arguments[0]) failed (exit code $LASTEXITCODE)."
    }
    return ($LASTEXITCODE -eq 0)
}

# The VM a previous build kept in Hyper-V (keep_vm), with its disks: Packer creates its
# folder in the temporary folder, removed too
function Remove-PackerVm {
    if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) { return }
    $vm = Get-VM -Name $packerVm -ErrorAction SilentlyContinue
    if (-not $vm) { return }
    if (-not $PSCmdlet.ShouldProcess($packerVm, 'Remove the Hyper-V VM of the previous build, with its disks')) { return }
    $disks = @($vm.HardDrives | ForEach-Object { $_.Path } | Where-Object { $_ })
    $folder = $vm.Path
    if ($vm.State -ne 'Off') { Stop-VM -Name $packerVm -TurnOff -Force }
    Remove-VM -Name $packerVm -Force
    foreach ($disk in $disks) {
        if (Test-Path -LiteralPath $disk) { Remove-Item -LiteralPath $disk -Force }
    }
    $temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if ($folder -and (Test-Path -LiteralPath $folder) -and [IO.Path]::GetFullPath($folder).StartsWith($temp, [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $folder -Recurse -Force
    }
    Write-Host "Removed the VM $packerVm of the previous build."
}

$packer  = if (-not $SkipBuild) { Get-Tool 'packer' }
$vagrant = Get-Tool 'vagrant'
$built = $false

if (-not $SkipBuild) {
    # --- 1. ISOs of the USB drive ---------------------------------------------------
    if ($SkipIso) {
        Write-Step '1/7 tiny11 ISOs: skipped (-SkipIso)'
    }
    else {
        if (-not $SourceIso) { $SourceIso = Find-WindowsIso $isoFolder }
        Write-Step "1/7 tiny11 ISOs from $(Split-Path -Leaf $SourceIso) (20 minutes to an hour)"
        if ($PSCmdlet.ShouldProcess($installIso, "Make tiny11.iso and tiny11-install.iso from $SourceIso")) {
            $global:LASTEXITCODE = 0
            & (Join-Path $PSScriptRoot 'Update-Tiny11Iso.ps1') -SourceIso $SourceIso -Edition $Edition -OutputFolder $isoFolder
            if ($LASTEXITCODE -ne 0) { throw "Update-Tiny11Iso.ps1 failed (exit code $LASTEXITCODE)." }
        }
    }

    # --- 2. Test ISO ----------------------------------------------------------------
    Write-Step '2/7 Test ISO'
    if (-not (Test-Path -LiteralPath $installIso)) {
        if ($WhatIfPreference -and -not $SkipIso) { Write-Host "$installIso would be made at step 1." }
        else { throw "$installIso is missing: make it first with .\scripts\Update-Tiny11Iso.ps1, or without -SkipIso." }
    }
    $stale = -not (Test-Path -LiteralPath $testIso) -or -not (Test-Path -LiteralPath $installIso)
    if (-not $stale) {
        $testTime = (Get-Item -LiteralPath $testIso).LastWriteTime
        $stale = ((Get-Item -LiteralPath $installIso).LastWriteTime -gt $testTime) -or
            ((Get-Item -LiteralPath $testIsoScript).LastWriteTime -gt $testTime)
    }
    if (-not $stale) {
        Write-Host "$testIso is up to date."
    }
    elseif ($PSCmdlet.ShouldProcess($testIso, 'Make the test ISO')) {
        $global:LASTEXITCODE = 0
        & $testIsoScript -SourceIso $installIso -OutputIso $testIso
        if ($LASTEXITCODE -ne 0) { throw "New-Tiny11TestIso.ps1 failed (exit code $LASTEXITCODE)." }
    }

    # --- 3. Previous Packer VM ------------------------------------------------------
    Write-Step '3/7 Previous Packer VM'
    Remove-PackerVm

    # --- 4. Packer ------------------------------------------------------------------
    Write-Step '4/7 packer build: tiny11, install.cmd and the bootstrap (hours)'
    if ($PSCmdlet.ShouldProcess($packerDir, 'packer build')) {
        Invoke-Tool $packer @('init', '.') | Out-Null
        if (Test-Path -LiteralPath $newBox) { Remove-Item -LiteralPath $newBox -Force }
        $arguments = @('build', '-force', "-on-error=$OnError", "-var=box_path=$newBoxPath")
        if ($Headless) { $arguments += '-var=headless=true' }
        $arguments += '.'
        # Packer's detailed log (PACKER_LOG): what it sent to the VM, WinRM, errors
        $logFolder = Join-Path $packerDir 'logs'
        New-Item -ItemType Directory -Path $logFolder -Force | Out-Null
        $packerLog = Join-Path $logFolder ('packer-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
        $savedLog = $env:PACKER_LOG, $env:PACKER_LOG_PATH
        $env:PACKER_LOG = '1'
        $env:PACKER_LOG_PATH = $packerLog
        Write-Host "Packer log: $packerLog"
        try {
            Invoke-Tool $packer $arguments | Out-Null
            if (-not (Test-Path -LiteralPath $newBox)) { throw "packer build made no box ($newBox)." }
        }
        catch {
            if (Test-Path -LiteralPath $newBox) { Remove-Item -LiteralPath $newBox -Force }
            Write-Host ''
            Write-Host "The build failed. Packer log: $packerLog" -ForegroundColor Red
            if ($OnError -ne 'cleanup') {
                Write-Host "Windows Setup logs of the VM ${packerVm}: .\test\packer\windows11\Get-VmSetupLog.ps1" -ForegroundColor Red
            }
            throw
        }
        finally {
            $env:PACKER_LOG, $env:PACKER_LOG_PATH = $savedLog
        }
        $built = $true
    }
}

# --- 5. New box ---------------------------------------------------------------------
if ($built) {
    # The copies of the previous box first: they are linked clones of its disk
    Write-Step '5/7 New box'
    Invoke-Tool $vagrant @('destroy', '-f') | Out-Null
    Move-Item -LiteralPath $newBox -Destination $box -Force
    Invoke-Tool $vagrant @('box', 'add', $boxName, $box, '--force') | Out-Null
}
elseif (-not $SkipBuild) {
    Write-Step '5/7 New box: none (-WhatIf)'
}
else {
    Write-Step '5/7 New box: skipped (-SkipBuild)'
    # Without the box file, Vagrant needs the box already added
    if (-not (Test-Path -LiteralPath $box)) {
        $listed = @(& $vagrant box list) -match ('^' + [regex]::Escape($boxName) + '\s')
        if (-not $listed) { throw "No box ${boxName}: make it first, without -SkipBuild." }
    }
}

if ($SkipTests) {
    Write-Step '6/7 and 7/7 Checks and tests: skipped (-SkipTests)'
}
else {
    # --- 6. Checks and tests in a copy ----------------------------------------------
    Write-Step "6/7 vagrant up: what is installed, then the tests, with $($TestTags -join ', ')"
    if ($PSCmdlet.ShouldProcess($packerDir, 'vagrant up --provision')) {
        $previousTags = $env:SERARDLAB_TEST_TAGS
        $env:SERARDLAB_TEST_TAGS = $TestTags -join ','
        try {
            $passed = Invoke-Tool $vagrant @('up', '--provision', '--provider', 'hyperv') -NoThrow
        }
        finally {
            $env:SERARDLAB_TEST_TAGS = $previousTags
        }

        # --- 7. The copy ------------------------------------------------------------
        Write-Step '7/7 The Vagrant copy'
        if (-not $passed) {
            Write-Host "The installation is incomplete or a test failed: the copy is kept, to look at it (Hyper-V Manager, VM tiny11-vagrant)." -ForegroundColor Red
            Write-Host "Run them again with .\scripts\Invoke-VmTest.ps1 -SkipBuild; throw the copy away with 'vagrant destroy -f' in $packerDir."
            exit 1
        }
        if ($KeepVm) {
            Write-Host "Kept (-KeepVm): 'vagrant destroy -f' in $packerDir throws it away."
        }
        else {
            Invoke-Tool $vagrant @('destroy', '-f') | Out-Null
        }
    }
}

Write-Host ''
Write-Host ("Done in {0:hh\:mm\:ss}." -f ((Get-Date) - $started)) -ForegroundColor Green
