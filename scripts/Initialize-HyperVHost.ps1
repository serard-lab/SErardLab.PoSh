<#
.SYNOPSIS
    Prepares this machine to build the Packer test VMs with Hyper-V.

.DESCRIPTION
    1. Checks that Hyper-V can run: hardware virtualization enabled in the firmware, and
       an edition of Windows that has Hyper-V (Pro, Enterprise, Education; not Home).
    2. Enables Hyper-V (Microsoft-Hyper-V-All: hypervisor, services, Hyper-V Manager and
       the Hyper-V PowerShell module). WSL2 keeps working, since it already runs on the
       same hypervisor; VirtualBox then runs on top of Hyper-V, more slowly.
    3. Adds the user to the Hyper-V Administrators group, so that packer build can run
       without elevation (from the next sign-in).
    4. Installs Packer with winget when missing, then the Packer plugins the templates
       under test\packer need (packer init), and Vagrant, which starts copies of the
       test VM (test\packer\windows11\Vagrantfile).
    5. Finds oscdimg.exe, which New-InstallerIso.ps1 and
       test\packer\windows11\New-Tiny11TestIso.ps1 need to build ISOs, or installs
       the Deployment Tools of the Windows ADK with winget.
    6. Checks the "Default Switch" virtual switch, which Windows creates with Hyper-V
       and the templates use (NAT and DHCP, nothing to configure).

    Running it again is safe: each step skips what is already done. When Hyper-V has
    just been enabled, restart the computer (or use -Restart), then run it again to
    check the switch.

    Works with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER UserName
    Account to add to Hyper-V Administrators. Default: the account running this script.
    Give yours when the script runs under another administrator account.

.PARAMETER SkipPacker
    Does not install Packer, its plugins or Vagrant.

.PARAMETER SkipOscdimg
    Does not look for oscdimg.exe nor install the Windows ADK Deployment Tools.

.PARAMETER Restart
    Restarts the computer when Hyper-V has just been enabled.

.EXAMPLE
    .\scripts\Initialize-HyperVHost.ps1
    .\scripts\Initialize-HyperVHost.ps1 -Restart
    .\scripts\Initialize-HyperVHost.ps1 -WhatIf
#>
#Requires -RunAsAdministrator
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$UserName = [Security.Principal.WindowsIdentity]::GetCurrent().Name,
    [switch]$SkipPacker,
    [switch]$SkipOscdimg,
    [switch]$Restart
)

$ErrorActionPreference = 'Stop'
$hyperVAdminsSid = 'S-1-5-32-578'   # Hyper-V Administrators, whatever the Windows language
$restartNeeded   = $false
$problems        = New-Object System.Collections.Generic.List[string]

function Add-Problem([string]$Message) {
    $problems.Add($Message)
    Write-Warning $Message
}

function Write-Step([string]$Message) {
    Write-Host ''
    Write-Host "=== $Message ===" -ForegroundColor Cyan
}

# Reloads the machine + user PATH, to find programs that were just installed
function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user    = [Environment]::GetEnvironmentVariable('Path', 'User')
    $apps    = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
    $env:Path = (@($machine, $user, $apps) | Where-Object { $_ }) -join ';'
}

# Same places as New-InstallerIso.ps1: PATH, Windows ADK, iso\oscdimg.exe
function Find-Oscdimg {
    $command = Get-Command oscdimg.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $arch = 'amd64'
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { $arch = 'arm64' }
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} "Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\$arch\Oscdimg\oscdimg.exe"),
        (Join-Path (Split-Path -Parent $PSScriptRoot) 'iso\oscdimg.exe')
    )
    return $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}

# State of the Hyper-V feature: Enabled, Disabled, Enable Pending... dism.exe rather than
# Get-WindowsOptionalFeature, whose DISM API fails with "Class not registered" under
# some PowerShell 7 installations.
function Get-HyperVState {
    $output = & dism.exe /Online /English /Get-FeatureInfo /FeatureName:Microsoft-Hyper-V-All
    if ($LASTEXITCODE -ne 0) {
        $text = ($output | Where-Object { $_ }) -join ' '
        if ($text -match '0x800f080c') {
            throw "Hyper-V is not available on this edition of Windows ($((Get-CimInstance Win32_OperatingSystem).Caption)): it needs Pro, Enterprise or Education."
        }
        throw "dism /Get-FeatureInfo failed (code $LASTEXITCODE): $text"
    }
    foreach ($line in $output) {
        if ($line -match '^\s*State\s*:\s*(.+?)\s*$') { return $Matches[1] }
    }
    throw 'dism /Get-FeatureInfo did not give the state of Hyper-V.'
}

function Install-WithWinget([string]$Id, [string[]]$Extra) {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        throw "winget not found: install $Id by hand."
    }
    winget install --id $Id --exact --source winget --accept-package-agreements --accept-source-agreements @Extra
    if ($LASTEXITCODE -ne 0) { throw "winget install $Id failed (code $LASTEXITCODE)." }
    Update-SessionPath
}

# --- 1. Can Hyper-V run here? -------------------------------------------------------
Write-Step '1/6 Hardware virtualization and Windows edition'
$computer = Get-CimInstance Win32_ComputerSystem
if ($computer.HypervisorPresent) {
    Write-Host 'A hypervisor is already running (WSL2, Hyper-V or virtualization-based security).'
}
else {
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    if (-not $cpu.VirtualizationFirmwareEnabled) {
        throw 'Hardware virtualization (Intel VT-x / AMD-V) is disabled: enable it in the UEFI/BIOS settings, then run this script again.'
    }
    if (-not $cpu.SecondLevelAddressTranslationExtensions) {
        throw 'This processor has no SLAT (EPT / RVI), which Hyper-V needs.'
    }
    Write-Host "Hardware virtualization is enabled ($($cpu.Name.Trim()))."
}

$state = Get-HyperVState
Write-Host "Hyper-V feature: $state"

# --- 2. Hyper-V ---------------------------------------------------------------------
Write-Step '2/6 Hyper-V'
if ($state -eq 'Enabled') {
    Write-Host '[=] Hyper-V is already enabled.'
}
elseif ($state -eq 'Enable Pending') {
    Write-Host '[=] Hyper-V is enabled, once the computer has restarted.'
    $restartNeeded = $true
}
elseif ($PSCmdlet.ShouldProcess('Microsoft-Hyper-V-All', 'Enable the Windows feature')) {
    $output = & dism.exe /Online /English /Enable-Feature /FeatureName:Microsoft-Hyper-V-All /All /NoRestart
    switch ($LASTEXITCODE) {
        0       { Write-Host '[+] Hyper-V enabled.' }
        3010    { Write-Host '[+] Hyper-V enabled: effective after a restart.'; $restartNeeded = $true }
        default { throw "dism /Enable-Feature failed (code $LASTEXITCODE): $(($output | Where-Object { $_ }) -join ' ')" }
    }
    if ((Get-HyperVState) -eq 'Enable Pending') { $restartNeeded = $true }
}

# --- 3. Hyper-V Administrators ------------------------------------------------------
Write-Step "3/6 Hyper-V Administrators: $UserName"
try {
    $members = @(Get-LocalGroupMember -SID $hyperVAdminsSid | ForEach-Object { $_.Name })
    if ($members -contains $UserName) {
        Write-Host "[=] $UserName is already a member."
    }
    elseif ($PSCmdlet.ShouldProcess($UserName, 'Add to Hyper-V Administrators')) {
        Add-LocalGroupMember -SID $hyperVAdminsSid -Member $UserName
        Write-Host "[+] $UserName added: effective from the next sign-in."
    }
}
catch {
    Add-Problem ("Hyper-V Administrators: $($_.Exception.Message) (run packer build as administrator instead).")
}

# --- 4. Packer ----------------------------------------------------------------------
if ($SkipPacker) {
    Write-Step '4/6 Packer: skipped (-SkipPacker)'
}
else {
    Write-Step '4/6 Packer and its plugins, Vagrant'
    try {
        if (-not (Get-Command packer.exe -ErrorAction SilentlyContinue)) {
            if ($PSCmdlet.ShouldProcess('Hashicorp.Packer', 'Install with winget')) {
                Install-WithWinget 'Hashicorp.Packer'
            }
        }
        if (Get-Command packer.exe -ErrorAction SilentlyContinue) {
            Write-Host "Packer: $((& packer.exe version | Select-Object -First 1))"
            $packerRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'test\packer'
            $templates = @(Get-ChildItem -LiteralPath $packerRoot -Recurse -Filter *.pkr.hcl |
                ForEach-Object { $_.DirectoryName } | Sort-Object -Unique)
            foreach ($folder in $templates) {
                if ($PSCmdlet.ShouldProcess($folder, 'packer init')) {
                    & packer.exe init $folder
                    if ($LASTEXITCODE -ne 0) { throw "packer init $folder failed (code $LASTEXITCODE)." }
                }
            }
        }
    }
    catch {
        Add-Problem ("Packer: $($_.Exception.Message)")
    }
    try {
        if (-not (Get-Command vagrant.exe -ErrorAction SilentlyContinue)) {
            if ($PSCmdlet.ShouldProcess('Hashicorp.Vagrant', 'Install with winget')) {
                Install-WithWinget 'Hashicorp.Vagrant'
            }
        }
        if (Get-Command vagrant.exe -ErrorAction SilentlyContinue) {
            Write-Host "Vagrant: $((& vagrant.exe --version | Select-Object -First 1))"
        }
    }
    catch {
        Add-Problem ("Vagrant: $($_.Exception.Message)")
    }
}

# --- 5. oscdimg ---------------------------------------------------------------------
if ($SkipOscdimg) {
    Write-Step '5/6 oscdimg: skipped (-SkipOscdimg)'
}
else {
    Write-Step '5/6 oscdimg (Windows ADK Deployment Tools)'
    try {
        $oscdimg = Find-Oscdimg
        if (-not $oscdimg -and $PSCmdlet.ShouldProcess('Microsoft.WindowsADK', 'Install the Deployment Tools with winget')) {
            Install-WithWinget 'Microsoft.WindowsADK' @('--override', '/quiet /norestart /features OptionId.DeploymentTools')
            $oscdimg = Find-Oscdimg
            if (-not $oscdimg) { throw 'oscdimg.exe still not found after installing the Windows ADK.' }
        }
        if ($oscdimg) { Write-Host "[=] oscdimg: $oscdimg" }
    }
    catch {
        Add-Problem ("oscdimg: $($_.Exception.Message)")
    }
}

# --- 6. Virtual switch --------------------------------------------------------------
Write-Step '6/6 Virtual switch'
if ($restartNeeded) {
    Write-Host 'Windows creates the "Default Switch" at the restart: run this script again afterwards to check it.'
}
elseif (-not (Get-Command Get-VMSwitch -ErrorAction SilentlyContinue)) {
    Write-Host 'The Hyper-V PowerShell module is not loaded yet: restart, then run this script again.'
}
else {
    $switch = Get-VMSwitch -Name 'Default Switch' -ErrorAction SilentlyContinue
    if ($switch) {
        Write-Host "[=] Default Switch ($($switch.SwitchType)): the VMs get an address by DHCP and reach the Internet through NAT."
    }
    else {
        Add-Problem ('No "Default Switch": create a virtual switch in Hyper-V Manager and give its name to packer build (-var switch_name=...).')
    }
}

# --- Summary ------------------------------------------------------------------------
Write-Host ''
if ($problems.Count -gt 0) {
    Write-Host 'To look at:' -ForegroundColor Yellow
    $problems | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
}
else {
    Write-Host 'The host is ready for Hyper-V.' -ForegroundColor Green
}

if ($restartNeeded) {
    if ($Restart) {
        if ($PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Restart to finish enabling Hyper-V')) {
            Restart-Computer -Force
        }
    }
    else {
        Write-Warning 'Restart the computer to finish enabling Hyper-V (or run again with -Restart).'
    }
}
