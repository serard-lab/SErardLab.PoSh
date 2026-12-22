# Bootstraps a Windows machine. PowerShell 7 comes first: as soon as it is installed,
# the bootstrap restarts itself under pwsh, and every following step runs under
# PowerShell 7. Windows PowerShell 5.1 is only used to get that far.
#
#   1. PowerShell 7 (latest official zip, in C:\Program Files\PowerShell\7)
#   2. Windows updates, with reboots
#   3. Windows settings: long paths, High performance power plan, hibernation
#   4. winget
#   5. software (winget)
#   6. VS Code and VS Code Insiders extensions
#   7. Start menu pins
#   8. taskbar web links (Firefox)
#   9. startup applications
#  10. Git configuration
#  11. GitHub CLI and SSH access
#  12. repositories cloned into C:\code
#  13. Microsoft Defender exclusions for development
#
# Run it from a console opened as administrator (install.cmd does that for you):
#   irm https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/main/bootstrap.ps1 | iex
#
# If the repository is ever private again: set $env:GITHUB_TOKEN first.
#
# The repository is copied to %ProgramData%\SErardLab.PoSh: after each reboot
# caused by updates, a scheduled task runs this copy again under pwsh at sign-in,
# until Windows is up to date; the setup then carries on.
#
# This file must stay compatible with Windows PowerShell 5.1 (it starts there on a
# fresh machine) and plain ASCII.

[CmdletBinding()]
param(
    [string]$Branch = 'main',
    [switch]$SkipWindowsUpdate
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'   # makes downloads much faster in 5.1
$repo       = 'serard-lab/SErardLab.PoSh'
$installDir = Join-Path $env:ProgramData 'SErardLab.PoSh'
$pwshDir    = Join-Path $env:ProgramFiles 'PowerShell\7'
$isCore     = $PSVersionTable.PSEdition -eq 'Core'

function Write-Step([string]$Message) {
    Write-Host ''
    Write-Host "=== $Message ===" -ForegroundColor Cyan
}

# Reloads the machine + user PATH, to find programs that were just installed
function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user    = [Environment]::GetEnvironmentVariable('Path', 'User')
    # winget.exe is an execution alias located in WindowsApps
    $apps    = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
    $env:Path = (@($machine, $user, $apps) | Where-Object { $_ }) -join ';'
}

function Get-PwshVersion([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    $text = & $Path -NoProfile -Command '$PSVersionTable.PSVersion.ToString()'
    return [version](($text -split '-')[0])
}

# Adds a folder to the machine PATH, keeping the other entries unexpanded (%SystemRoot%...)
function Add-MachinePath([string]$Folder) {
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $true)
    try {
        $raw = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
        if (($raw -split ';') -notcontains $Folder) {
            $key.SetValue('Path', ($raw.TrimEnd(';') + ';' + $Folder), 'ExpandString')
            Write-Host "Added to the machine PATH: $Folder"
        }
    }
    finally { $key.Close() }
}

# Start menu shortcut for all users (the zip does not create one)
function New-PwshShortcut([string]$Exe) {
    $shortcut = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\PowerShell 7.lnk'
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
    $link.TargetPath = $Exe
    $link.WorkingDirectory = '%USERPROFILE%'
    $link.Save()
}

# Installs or upgrades PowerShell 7 from the official zip of the latest GitHub release.
# The zip is used rather than the MSIX package: MSIX is per user and runs in a sandbox
# that virtualizes some HKLM and file writes, which the setup scripts need for real.
function Install-LatestPwsh {
    $headers = @{ 'User-Agent' = 'bootstrap.ps1' }
    $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/PowerShell/PowerShell/releases/latest' `
        -Headers $headers -UseBasicParsing
    $tag     = $release.tag_name.TrimStart('v')
    $latest  = [version]$tag
    $exe     = Join-Path $pwshDir 'pwsh.exe'
    $current = Get-PwshVersion $exe
    if ($current -and $current -ge $latest) {
        Write-Host "PowerShell $current already installed in $pwshDir (latest: $latest)."
        return
    }

    $arch  = 'x64'
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { $arch = 'arm64' }
    $name  = "PowerShell-$tag-win-$arch.zip"
    $asset = $release.assets | Where-Object { $_.name -eq $name } | Select-Object -First 1
    $sums  = $release.assets | Where-Object { $_.name -eq 'hashes.sha256' } | Select-Object -First 1
    if (-not $asset -or -not $sums) { throw "$name or hashes.sha256 not found in PowerShell release v$tag." }

    if ($current) { Write-Host "Upgrading PowerShell $current to $latest..." }
    else { Write-Host "Installing PowerShell $latest..." }

    $temp    = Join-Path ([IO.Path]::GetTempPath()) ("pwsh-" + [Guid]::NewGuid().ToString('N'))
    $zip     = Join-Path $temp $name
    $sumFile = Join-Path $temp 'hashes.sha256'
    $staging = "$pwshDir.new"
    $old     = "$pwshDir.old"
    New-Item -ItemType Directory -Path $temp | Out-Null
    try {
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -UseBasicParsing
        Invoke-WebRequest -Uri $sums.browser_download_url -OutFile $sumFile -UseBasicParsing

        # Integrity: "<sha256> *<file name>" lines
        $line = Get-Content -LiteralPath $sumFile | Where-Object { $_ -match "^\s*([0-9a-fA-F]{64})\s+\*?$([regex]::Escape($name))\s*$" } | Select-Object -First 1
        if (-not $line) { throw "No checksum for $name in hashes.sha256." }
        $expected = ($line.Trim() -split '\s+')[0]
        $actual   = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
        if ($actual -ne $expected) { throw "Checksum mismatch for $name." }

        # Extract next to the target, then swap folders: a failed upgrade leaves the
        # current installation untouched
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $staging)

        if (Test-Path -LiteralPath $pwshDir) {
            if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force }
            try { Rename-Item -LiteralPath $pwshDir -NewName (Split-Path -Leaf $old) }
            catch {
                Remove-Item -LiteralPath $staging -Recurse -Force
                Write-Warning "PowerShell $current is in use (close every pwsh window to upgrade it). Keeping it."
                return
            }
        }
        Rename-Item -LiteralPath $staging -NewName (Split-Path -Leaf $pwshDir)
        if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue }
    }
    finally {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }

    Add-MachinePath $pwshDir
    New-PwshShortcut $exe

    Write-Host "PowerShell $(Get-PwshVersion $exe) installed in $pwshDir." -ForegroundColor Green
}

function Test-WinGet {
    return [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
}

# Installs winget if missing (fresh machine, tiny11, Windows LTSC/Server, Sandbox...)
# with the method documented by Microsoft: the Microsoft.WinGet.Client module installs
# or repairs winget and its dependencies (VCLibs, UI.Xaml, Windows App Runtime).
function Install-WinGet {
    if (Test-WinGet) {
        Write-Host "winget already present ($(winget --version))."
        return
    }
    Write-Host 'Installing winget through the Microsoft.WinGet.Client module...'
    if (Get-Command Install-PSResource -ErrorAction SilentlyContinue) {
        Install-PSResource -Name Microsoft.WinGet.Client -Repository PSGallery -TrustRepository -Scope AllUsers
    }
    else {
        Install-Module -Name Microsoft.WinGet.Client -Repository PSGallery -Force -AllowClobber -Scope AllUsers
    }
    Import-Module Microsoft.WinGet.Client
    Repair-WinGetPackageManager -AllUsers -Latest -Force

    Update-SessionPath
    if (-not (Test-WinGet)) {
        throw 'winget still not found after installation. Open a new administrator console and run the bootstrap again.'
    }
    Write-Host "winget installed ($(winget --version))."
}

# --- Prerequisites ------------------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
    IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'Run this script from a console opened as administrator.'
}

# Windows PowerShell 5.1 does not always enable TLS 1.2, which GitHub requires
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# --- Getting the scripts ------------------------------------------------------------
# Run from a file (local clone, or the %ProgramData% copy run again under pwsh): use
# its scripts. Otherwise (irm | iex): download the repository to %ProgramData%.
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

# --- 1. PowerShell 7, then restart under pwsh ---------------------------------------
if (-not $isCore) {
    Write-Step '1/13 PowerShell 7'
    try {
        Install-LatestPwsh
    }
    catch {
        # GitHub unreachable or rate-limited: fall back on winget, if present
        if (-not (Test-WinGet)) { throw }
        Write-Warning "Official zip not available ($($_.Exception.Message)): installing PowerShell with winget."
        winget install --id Microsoft.PowerShell --exact --source winget `
            --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
        Update-SessionPath
    }

    $pwsh = Join-Path $pwshDir 'pwsh.exe'
    if (-not (Test-Path -LiteralPath $pwsh)) {
        $cmd = Get-Command pwsh.exe -ErrorAction SilentlyContinue
        if (-not $cmd) { throw 'PowerShell 7 (pwsh) not found after installation.' }
        $pwsh = $cmd.Source
    }

    Write-Host ''
    Write-Host "Restarting the bootstrap under PowerShell 7: $pwsh" -ForegroundColor Cyan
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $root 'bootstrap.ps1'), '-Branch', $Branch)
    if ($SkipWindowsUpdate) { $arguments += '-SkipWindowsUpdate' }
    & $pwsh @arguments
    return
}

# From here on: PowerShell 7
$hostExe = (Get-Process -Id $PID).Path
$errors  = New-Object System.Collections.Generic.List[string]
Write-Step "1/13 PowerShell 7: running PowerShell $($PSVersionTable.PSVersion) ($hostExe)"
# install.cmd may have extracted pwsh from the USB drive, which registers nothing
if ($hostExe -like "$pwshDir\*") {
    Add-MachinePath $pwshDir
    New-PwshShortcut $hostExe
}

# Each script runs in its own pwsh process, called directly (not captured): its output
# goes straight to the console, which interactive steps such as gh auth login need
$run = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File')

# --- 2. Windows updates -------------------------------------------------------------
# Update-Windows.ps1 reboots the machine as many times as needed. Before each reboot,
# it creates a scheduled task that runs this bootstrap again under pwsh at sign-in; it
# deletes the task once Windows is up to date, and the bootstrap carries on.
if ($SkipWindowsUpdate) {
    Write-Step '2/13 Windows updates: skipped (-SkipWindowsUpdate)'
}
else {
    Write-Step '2/13 Windows updates'
    & $hostExe @run (Join-Path $scripts 'Update-Windows.ps1') -ResumeScript (Join-Path $root 'bootstrap.ps1')
    $code = $LASTEXITCODE
    switch ($code) {
        0       { }
        3010    { Write-Host 'Rebooting: the bootstrap will resume at the next sign-in.'; return }
        default { $errors.Add("Update-Windows.ps1 (code $code)") }
    }
}

# --- 3. Windows settings ------------------------------------------------------------
# Long paths come before anything is cloned or installed. A failed setting does not
# stop the others.
Write-Step '3/13 Windows settings (long paths, High performance, hibernation)'
foreach ($name in 'Enable-WindowsLongPaths', 'Enable-WindowsPerformanceMode', 'Enable-WindowsHibernation') {
    & $hostExe @run (Join-Path $scripts "$name.ps1")
    $code = $LASTEXITCODE
    if ($code -ne 0) { $errors.Add("$name.ps1 (code $code)") }
}

# --- 4. winget ----------------------------------------------------------------------
# Without winget nothing else can be installed: an error here stops the bootstrap
Write-Step '4/13 winget'
Install-WinGet

# --- 5. Software (winget) -----------------------------------------------------------
Write-Step '5/13 Installing software (winget)'
& $hostExe @run (Join-Path $scripts 'Install-WingetApps.ps1')
$code = $LASTEXITCODE
if ($code -ne 0) { $errors.Add("Install-WingetApps.ps1 (code $code)") }
Update-SessionPath

# --- 6. VS Code extensions ---------------------------------------------------------
Write-Step '6/13 VS Code and VS Code Insiders extensions'
& $hostExe @run (Join-Path $scripts 'Install-VSCodeExtensions.ps1')
$code = $LASTEXITCODE
if ($code -ne 0) { $errors.Add("Install-VSCodeExtensions.ps1 (code $code)") }

# --- 7. Start menu pins -------------------------------------------------------------
# After the software and before anything else is pinned: replaces the current pins
Write-Step '7/13 Start menu pins'
& $hostExe @run (Join-Path $scripts 'Set-StartPins.ps1')
$code = $LASTEXITCODE
if ($code -ne 0) { $errors.Add("Set-StartPins.ps1 (code $code)") }

# --- 8. Taskbar web links -----------------------------------------------------------
Write-Step '8/13 Taskbar web links (Firefox)'
& $hostExe @run (Join-Path $scripts 'Set-TaskbarLinks.ps1')
$code = $LASTEXITCODE
if ($code -ne 0) { $errors.Add("Set-TaskbarLinks.ps1 (code $code)") }

# --- 9. Startup applications --------------------------------------------------------
Write-Step '9/13 Startup applications (GestureSign, AltSnap, TMOG)'
& $hostExe @run (Join-Path $scripts 'Register-StartupApps.ps1')
$code = $LASTEXITCODE
if ($code -ne 0) { $errors.Add("Register-StartupApps.ps1 (code $code)") }

# --- 10. Git -------------------------------------------------------------------------
Write-Step '10/13 Git configuration'
if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) {
    $errors.Add('git not found: Initialize-Git.ps1 not run')
}
else {
    & $hostExe @run (Join-Path $scripts 'Initialize-Git.ps1')
    $code = $LASTEXITCODE
    if ($code -ne 0) { $errors.Add("Initialize-Git.ps1 (code $code)") }
}

# --- 11. GitHub: gh CLI and SSH access -----------------------------------------------
# Interactive: gh asks to enter a one-time code at https://github.com/login/device
Write-Step '11/13 GitHub CLI and SSH access (sign-in required)'
& $hostExe @run (Join-Path $scripts 'Initialize-GitHub.ps1')
$code = $LASTEXITCODE
$githubOk = ($code -eq 0)
if (-not $githubOk) { $errors.Add("Initialize-GitHub.ps1 (code $code)") }

# --- 12. Repositories ----------------------------------------------------------------
Write-Step '12/13 Cloning repositories into C:\code'
if (-not $githubOk) {
    $errors.Add('Clone-Repositories.ps1 not run: SSH access to GitHub is not set up')
}
else {
    & $hostExe @run (Join-Path $scripts 'Clone-Repositories.ps1')
    $code = $LASTEXITCODE
    if ($code -ne 0) { $errors.Add("Clone-Repositories.ps1 (code $code)") }
}

# --- 13. Microsoft Defender exclusions ----------------------------------------------
# Last: only folders that exist are excluded (C:\code, Program Files\dotnet, VS Code
# Insiders...), so they must be cloned and installed first
Write-Step '13/13 Microsoft Defender exclusions for development'
if (-not (Get-Command Add-MpPreference -ErrorAction SilentlyContinue)) {
    Write-Host 'Microsoft Defender is not available on this machine: skipped.'
}
else {
    & $hostExe @run (Join-Path $scripts 'Fix-WindowsDefender.ps1')
    $code = $LASTEXITCODE
    if ($code -ne 0) { $errors.Add("Fix-WindowsDefender.ps1 (code $code)") }
}

# --- Summary ------------------------------------------------------------------------
Write-Host ''
if ($errors.Count -eq 0) {
    Write-Host 'Setup complete.' -ForegroundColor Green
    Write-Host 'Sign in to a new Windows session to start GestureSign, AltSnap and TMOG as administrator.'
}
else {
    Write-Host 'Setup complete, with errors:' -ForegroundColor Yellow
    $errors | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
}
