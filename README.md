# SErardLab.PoSh

<!-- markdownlint-disable MD033 -->
<p align="center">
  <img src="serard.png" width="150" alt="SErardLab.PoSh"/>
</p>
<!-- markdownlint-enable MD033 -->

PowerShell scripts to set up a Windows machine.

## Setting up a machine

Setup runs in three phases. Only the first one is manual; the second and third run one after the other from a single command.

### Preparation: the USB drive

Copy [`install.cmd`](install.cmd) to the root of the USB drive you use to install Windows (for example `D:\install.cmd`).

This file only launches the setup: it downloads the latest `bootstrap.ps1` from GitHub every time. The drive never needs updating, and no web browser is needed on the machine.

### Phase 1: install Windows

Install Windows 10 or 11 (tiny11 works), create your account (it must be an administrator of the machine) and connect the machine to the Internet, preferably over Ethernet: tiny11 does not always include the Wi-Fi driver.

### Phase 2: Windows updates, with reboots

Sign in and double-click `D:\install.cmd`: it asks for administrator rights, then starts the bootstrap. You can remove the drive once the bootstrap has started.

Without the drive, the same thing in one line, in a **Windows PowerShell console run as administrator** (`Win + R`, `powershell`, `Ctrl + Shift + Enter`):

```powershell
irm https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/develop/bootstrap.ps1 | iex
```

[`bootstrap.ps1`](bootstrap.ps1) copies the repository to `C:\ProgramData\SErardLab.PoSh`, then runs [`Update-Windows.ps1`](#scriptsupdate-windowsps1), which installs Windows updates. When a reboot is needed:

1. a scheduled task `\SErardLab.PoSh\Resume-WindowsUpdate` is created to restart the bootstrap;
2. the machine reboots after 30 seconds (`shutdown /a` to cancel);
3. **sign in**: the bootstrap resumes on its own in a console and checks for updates again.

The cycle repeats until Windows is up to date (10 passes at most). The scheduled task is then deleted and the bootstrap moves on to phase 3, with no action needed.

### Phase 3: installation and configuration

In the same console, the bootstrap goes on with:

1. **winget**, if missing: registers App Installer, or else installs it through the [`Microsoft.WinGet.Client`](https://www.powershellgallery.com/packages/Microsoft.WinGet.Client) module (`Repair-WinGetPackageManager -Latest`);
2. **PowerShell 7**, latest version available on winget (upgraded if already installed);
3. [`Install-Winget.ps1`](#scriptsinstall-wingetps1), under Windows PowerShell 5.1: installs the software at pinned versions, Git included;
4. [`Register-StartupApps.ps1`](#scriptsregister-startupappsps1), under PowerShell 7: GestureSign and AltSnap at startup;
5. [`Initialize-Git.ps1`](#scriptsinitialize-gitps1), under PowerShell 7: global Git configuration.

If winget cannot be installed, the bootstrap stops. Otherwise, a failed step does not stop the following ones: errors are listed at the end. Then sign in to a new Windows session so that GestureSign and AltSnap start.

### Variants

```powershell
# Skip phase 2 (Windows already up to date)
D:\install.cmd -SkipWindowsUpdate
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/develop/bootstrap.ps1))) -SkipWindowsUpdate

# From a local clone: uses the clone's scripts instead of downloading the repository
.\bootstrap.ps1
```

Running the bootstrap again is safe: each step skips what is already done.

## Requirements

- Windows 10 or 11, with an administrator account
- [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) (`pwsh`), installed by the bootstrap

Scripts are plain ASCII, so Windows PowerShell 5.1 and PowerShell 7 both read them correctly. The one exception, `Initialize-Git.ps1`, contains an accented name and is saved as UTF-8 with BOM, which both versions also read correctly. Keep it that way when editing: Windows PowerShell 5.1 misreads UTF-8 files without BOM.

## Scripts

### `scripts/Update-Windows.ps1`

Installs Windows updates through the built-in Windows Update API (no module to install), rebooting as many times as needed.

- Like Windows Update, it installs only important and recommended updates. `-IncludeOptional` adds optional ones, optional drivers in particular.
- Software updates that might wait for user input are skipped, so as not to block an unattended setup.
- Before each reboot, the script creates the scheduled task `\SErardLab.PoSh\Resume-WindowsUpdate`, which runs the script given by `-ResumeScript` (itself by default) at sign-in. It deletes the task once Windows is up to date, or on error.
- The pass count is kept in `HKLM:\SOFTWARE\SErardLab.PoSh` and capped by `-MaxPasses` (10 by default), so that a failing update cannot cause an endless reboot loop.

```powershell
# On its own, in a Windows PowerShell console run as administrator
powershell -ExecutionPolicy Bypass -File .\scripts\Update-Windows.ps1

# Including optional updates, with 60 s before each reboot
powershell -ExecutionPolicy Bypass -File .\scripts\Update-Windows.ps1 -IncludeOptional -RebootDelay 60
```

Exit codes: `0` Windows is up to date; `1` error or failed updates; `3010` reboot scheduled.

### `scripts/Install-Winget.ps1`

Installs the machine's software with winget, each at a pinned version. The list was extracted on 2026-12-20 with `winget export --include-versions`.

- A package that is already installed is skipped, even at another version: the script neither upgrades nor downgrades anything. It shows a warning when the installed version differs from the pinned one.
- When the installed version was no longer available on winget, the closest available version is pinned; a comment in the script says so.
- Components that ship with Windows (Edge, OneDrive, App Installer) and dependencies that winget installs on its own (VCLibs, UI.Xaml, Windows App Runtime…) are left out, as is PowerShell 7, which the bootstrap installs at its latest version.
- Visual Studio is installed without workloads: add them afterwards with the Visual Studio Installer.

```powershell
# Install everything
powershell -ExecutionPolicy Bypass -File .\scripts\Install-Winget.ps1

# Show what would be installed, without changing anything
.\scripts\Install-Winget.ps1 -WhatIf

# Install only part of the list (wildcards allowed)
.\scripts\Install-Winget.ps1 -Id 'Microsoft.DotNet.*', 'Git.Git'
```

The script exits with code 1 if at least one installation fails, and lists the failures.

### `scripts/Register-StartupApps.ps1`

Starts [GestureSign](https://github.com/TransposonY/GestureSign) and [AltSnap](https://github.com/RamonUnch/AltSnap) as administrator at sign-in, without a UAC prompt.

To do so, the script creates one scheduled task per application in the `\StartupApps\` folder of Task Scheduler. These tasks run at the current user's sign-in, with the highest privileges.

- **GestureSign** is started through `pwsh -Command "& '...\GestureSign.exe'"`. The script starts the `GestureSign.exe` daemon, not the `GestureSign.ControlPanel.exe` settings window, so no GestureSign window appears at startup.
- **AltSnap** is started directly. The script looks for `AltSnap.exe` in `%APPDATA%\AltSnap`, then in `Program Files`.

Creating these tasks requires administrator rights: if needed, the script restarts itself as administrator.

```powershell
# Create the startup tasks
.\scripts\Register-StartupApps.ps1

# Show what would be done, without changing anything
.\scripts\Register-StartupApps.ps1 -WhatIf

# Remove the startup tasks
.\scripts\Register-StartupApps.ps1 -Remove
```

Running the script again creates no duplicates: it updates the existing tasks.

> **Security:** the tasks run, as administrator, the executables found at setup time. If one of them sits in a folder that can be modified without administrator rights (`%APPDATA%`, `Documents`…), a non-elevated program could replace it and gain administrator rights at the next sign-in. Prefer installing `pwsh` and AltSnap under `Program Files`.

### `scripts/Initialize-Git.ps1`

Applies the machine's global Git configuration:

- `init.defaultObjectFormat sha256`: new repositories created with `git init` use SHA-256. The remote server must support it.
- `user.name` and `user.email`: the identity used for commits.

```powershell
.\scripts\Initialize-Git.ps1
```

## Repository conventions

- The repository uses SHA-256 as its Git hash algorithm.
- Line endings: LF everywhere, enforced by [`.gitattributes`](.gitattributes), except for `.bat` and `.cmd` files, which are stored as CRLF without conversion (`cmd.exe` misreads LF line endings).
