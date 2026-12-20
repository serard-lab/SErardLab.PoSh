# Bootstraps a Windows machine: updates Windows (with reboots), installs winget and
# the latest PowerShell 7, then the software (winget), registers the startup
# applications and configures Git.
#
# Meant for Windows PowerShell 5.1, in a console run as administrator:
#   irm https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/develop/bootstrap.ps1 | iex
#
# If the repository is ever private again: set $env:GITHUB_TOKEN first.
#
# The repository is copied to %ProgramData%\SErardLab.PoSh: after each reboot
# caused by updates, a scheduled task runs this copy again at sign-in, until Windows
# is up to date; the setup then carries on.

[CmdletBinding()]
param(
    [string]$Branch = 'develop',
    [switch]$SkipWindowsUpdate
)

$ErrorActionPreference = 'Stop'
$repo       = 'serard-lab/SErardLab.PoSh'
$installDir = Join-Path $env:ProgramData 'SErardLab.PoSh'

function Write-Step([string]$Message) {
    Write-Host ''
    Write-Host "=== $Message ===" -ForegroundColor Cyan
}

# Reloads the machine + user PATH, to find programs that winget just installed
function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user    = [Environment]::GetEnvironmentVariable('Path', 'User')
    # winget.exe is an execution alias located in WindowsApps
    $apps    = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
    $env:Path = (@($machine, $user, $apps) | Where-Object { $_ }) -join ';'
}

function Test-WinGet {
    return [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
}

# Installs winget if missing (fresh machine, tiny11, Windows LTSC/Server, Sandbox...)
function Install-WinGet {
    if (Test-WinGet) {
        Write-Host "winget already present ($(winget --version))."
        return
    }

    # On a fresh machine, App Installer is often present but not registered yet
    Write-Host 'Registering App Installer...'
    try {
        Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop
    }
    catch {
        Write-Host "  Failed: $($_.Exception.Message)"
    }
    Update-SessionPath
    if (Test-WinGet) {
        Write-Host "winget installed ($(winget --version))."
        return
    }

    # Method documented by Microsoft: the Microsoft.WinGet.Client module installs
    # winget and its dependencies (VCLibs, UI.Xaml, Windows App Runtime)
    Write-Host 'Installing winget through the Microsoft.WinGet.Client module...'
    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null
    Install-Module -Name Microsoft.WinGet.Client -Repository PSGallery -Force -AllowClobber
    Import-Module Microsoft.WinGet.Client
    Repair-WinGetPackageManager -AllUsers -Latest -Force

    Update-SessionPath
    if (-not (Test-WinGet)) {
        throw 'winget still not found after installation. Open a new administrator console and run the bootstrap again.'
    }
    Write-Host "winget installed ($(winget --version))."
}

function Find-Pwsh {
    # Prefer the machine-wide installation made by winget
    $default = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
    if (Test-Path -LiteralPath $default) { return $default }
    $cmd = Get-Command pwsh.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

# --- Prerequisites ------------------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
    IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'Run this script from a Windows PowerShell console opened as administrator.'
}

# Windows PowerShell 5.1 does not always enable TLS 1.2, which GitHub requires
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# --- Getting the scripts ------------------------------------------------------------
# Run from a file (local clone, or the %ProgramData% copy run again by the scheduled
# task after a reboot): use its scripts. Otherwise (irm | iex): download the
# repository to %ProgramData%\SErardLab.PoSh.
if ($PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'scripts'))) {
    $root = $PSScriptRoot
    Write-Step "Local scripts: $root"
}
else {
    Write-Step "Downloading $repo ($Branch)"
    $headers = @{ 'User-Agent' = 'bootstrap.ps1' }
    if ($env:GITHUB_TOKEN) { $headers['Authorization'] = "token $env:GITHUB_TOKEN" }

    $work = Join-Path ([IO.Path]::GetTempPath()) ("SErardLab.PoSh-" + [Guid]::NewGuid().ToString('N'))
    $zip  = "$work.zip"
    New-Item -ItemType Directory -Path $work | Out-Null

    $ProgressPreference = 'SilentlyContinue'   # makes Invoke-WebRequest much faster in 5.1
    Invoke-WebRequest -Uri "https://api.github.com/repos/$repo/zipball/$Branch" `
        -Headers $headers -OutFile $zip -UseBasicParsing
    Expand-Archive -LiteralPath $zip -DestinationPath $work
    Remove-Item -LiteralPath $zip

    # The archive holds a single <owner>-<repo>-<commit> folder
    $extracted = (Get-ChildItem -LiteralPath $work -Directory | Select-Object -First 1).FullName

    # Copy to a folder that survives reboots, replaced on each download
    if (Test-Path -LiteralPath $installDir) { Remove-Item -LiteralPath $installDir -Recurse -Force }
    New-Item -ItemType Directory -Path $installDir | Out-Null
    # These scripts run as administrator: only administrators and SYSTEM may modify
    # them (by default, users can write to ProgramData)
    icacls.exe $installDir /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
    Get-ChildItem -LiteralPath $extracted -Force | Copy-Item -Destination $installDir -Recurse -Force
    Remove-Item -LiteralPath $work -Recurse -Force

    $root = $installDir
    Get-ChildItem -LiteralPath $root -Recurse -File | Unblock-File
    Write-Host "Scripts in: $root"
}

$scripts = Join-Path $root 'scripts'
$errors  = New-Object System.Collections.Generic.List[string]

# --- 1. Windows updates -------------------------------------------------------------
# Update-Windows.ps1 reboots the machine as many times as needed. Before each reboot,
# it creates a scheduled task that runs this bootstrap again at sign-in; it deletes
# the task once Windows is up to date, and the bootstrap carries on.
if ($SkipWindowsUpdate) {
    Write-Step '1/6 Windows updates: skipped (-SkipWindowsUpdate)'
}
else {
    Write-Step '1/6 Windows updates'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scripts 'Update-Windows.ps1') `
        -ResumeScript (Join-Path $root 'bootstrap.ps1')
    switch ($LASTEXITCODE) {
        0       { }
        3010    { Write-Host 'Rebooting: the bootstrap will resume at the next sign-in.'; return }
        default { $errors.Add("Update-Windows.ps1 (code $LASTEXITCODE)") }
    }
}

# --- 2. winget ----------------------------------------------------------------------
# Without winget nothing else can be installed: an error here stops the bootstrap
Write-Step '2/6 winget'
Install-WinGet

# --- 3. PowerShell 7 (latest available version) -------------------------------------
# `winget install` upgrades the package if an older version is already installed
Write-Step '3/6 PowerShell 7 (latest version)'
winget install --id Microsoft.PowerShell --exact --source winget --scope machine `
    --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
$code = $LASTEXITCODE
# 0x8A150061: already installed; 0x8A15002B: no applicable upgrade
if ($code -ne 0 -and $code -ne -1978335135 -and $code -ne -1978335189) {
    $errors.Add("PowerShell 7: winget install failed (code 0x{0:X8})" -f $code)
}

# --- 4. Software (winget) -----------------------------------------------------------
Write-Step '4/6 Installing software (winget)'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scripts 'Install-Winget.ps1')
if ($LASTEXITCODE -ne 0) { $errors.Add("Install-Winget.ps1 (code $LASTEXITCODE)") }

Update-SessionPath
$pwsh = Find-Pwsh

# The next two scripts run under PowerShell 7
if (-not $pwsh) {
    $errors.Add('PowerShell 7 (pwsh) not found: Register-StartupApps.ps1 and Initialize-Git.ps1 not run')
}
else {
    Write-Host "pwsh: $pwsh ($(& $pwsh -NoProfile -Command '$PSVersionTable.PSVersion.ToString()'))"

    # --- 5. Startup applications ----------------------------------------------------
    Write-Step '5/6 Startup applications (GestureSign, AltSnap)'
    & $pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scripts 'Register-StartupApps.ps1')
    if ($LASTEXITCODE -ne 0) { $errors.Add("Register-StartupApps.ps1 (code $LASTEXITCODE)") }

    # --- 6. Git ---------------------------------------------------------------------
    Write-Step '6/6 Git configuration'
    if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) {
        $errors.Add('git not found: Initialize-Git.ps1 not run')
    }
    else {
        & $pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scripts 'Initialize-Git.ps1')
        if ($LASTEXITCODE -ne 0) { $errors.Add("Initialize-Git.ps1 (code $LASTEXITCODE)") }
    }
}

# --- Summary ------------------------------------------------------------------------
Write-Host ''
if ($errors.Count -eq 0) {
    Write-Host 'Setup complete.' -ForegroundColor Green
    Write-Host 'Sign in to a new Windows session to start GestureSign and AltSnap as administrator.'
}
else {
    Write-Host 'Setup complete, with errors:' -ForegroundColor Yellow
    $errors | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
}
