
<!-- markdownlint-disable MD033 -->

<picture>
  <source
    media="(prefers-color-scheme: dark)"
    srcset="./icons/SErardLab.PoSh-banner-dark.webp">
  <img
    src="./icons/SErardLab.PoSh-banner-light.webp"
    width="100%"
    alt="SErardLab.PoSh — Hardware changes. Your setup lives on.">
</picture>

## Windows Workstation-as-Code

Your hardware is replaceable.
Your development environment is a version-controlled asset.

SErardLab.PoSh automates the provisioning of Windows development
workstations, from installation media preparation to a fully
configured development environment.

Built for developer productivity, reproducibility,
disaster recovery and business continuity.

<p align="center">
  Windows Workstation-as-Code.<br>
  Version your development environment.
  Rebuild it on a new machine.
</p>
<!-- markdownlint-enable MD033 -->

> From bare metal to a development-ready Windows workstation.  
> SErardLab.PoSh automates the provisioning of Windows development workstations, from installation media preparation to developer tools, operating system configuration and source code repositories.  
> It applies software engineering practices to workstation provisioning, including version control, automated testing, disposable test environments and mutation testing.  
> Originally built to reproduce my own development environment, this project explores how workstation setup can become a repeatable, testable and maintainable engineering process.

>> From bare metal to a development-ready Windows workstation.  
>> SErardLab.PoSh automates the provisioning of Windows development workstations, from installation media preparation to developer tools, operating system configuration and source code repositories.  
>> It applies software engineering practices to workstation provisioning, including version control, automated testing, disposable test environments and mutation testing.  
>> Originally built to reproduce my own development environment, this project explores how workstation setup can become a repeatable, testable and maintainable engineering process.

## Setting up a machine

Setup runs in three phases. Only the first one is manual; the second and third run one after the other from a single command.

```mermaid
flowchart TD
    subgraph P0["Preparation: the USB drive (once per Windows 11 release)"]
        MSISO[/"Windows 11 ISO of Microsoft"/]
        U11["Update-Tiny11Iso.ps1 -WriteUsb"]
        GT["Get-Tiny11Tools.ps1"]
        NT["New-Tiny11Iso.ps1"]
        NI["New-InstallerIso.ps1"]
        TI["Test-InstallIso.ps1"]
        WU["Write-IsoToUsb.ps1"]
        CU["Copy-InstallerToUsb.ps1"]
        USB[("USB drive<br/>install.cmd + PowerShell 7 zip")]

        MSISO -- "iso\" --> U11
        U11 -- "1. downloads Rufus, tiny11maker, oscdimg" --> GT
        GT -- "2. tools in iso\" --> NT
        NT -- "3. iso\tiny11.iso" --> NI
        NI -- "4. iso\tiny11-install.iso" --> TI
        TI -- "5. ISO checked" --> WU
        WU -- "writes with Rufus" --> USB
        CU -. "existing drive: copies install.cmd,<br/>pwsh zip, edits autounattend.xml" .-> USB
    end

    subgraph P1["Phase 1: install Windows (manual)"]
        WIN["Install Windows 10/11 or tiny11<br/>administrator account + Internet"]
    end

    subgraph P2["Phase 2: PowerShell 7, then Windows updates"]
        IC["install.cmd"]
        IRM["irm .../bootstrap.ps1 | iex"]
        BS["bootstrap.ps1"]
        PWSH["PowerShell 7 installed<br/>bootstrap restarts under pwsh"]
        UW["Update-Windows.ps1"]
        RB{"Reboot needed?"}
        TASK["Scheduled task<br/>\SErardLab.PoSh\Resume-WindowsUpdate"]

        IC -- "downloads latest" --> BS
        IRM -. "without the drive" .-> BS
        BS -- "step 1/13: pwsh" --> PWSH
        PWSH -- "step 2/13" --> UW
        UW --> RB
        RB -- "yes: reboot, sign in" --> TASK
        TASK -- "resumes the bootstrap" --> UW
    end

    subgraph P3["Phase 3: installation and configuration"]
        S3["Enable-WindowsLongPaths.ps1<br/>Enable-WindowsPerformanceMode.ps1<br/>Enable-WindowsHibernation.ps1"]
        WG["winget<br/>Repair-WinGetPackageManager"]
        S5["Install-WingetApps.ps1"]
        S6["Install-VSCodeExtensions.ps1"]
        S7["Set-StartPins.ps1"]
        S8["Set-TaskbarLinks.ps1"]
        S9["Register-StartupApps.ps1"]
        S10["Initialize-Git.ps1"]
        S11["Initialize-GitHub.ps1<br/>(device code: needs you)"]
        S12["Clone-Repositories.ps1"]
        S13["Fix-WindowsDefender.ps1"]

        S3 -- "4/13" --> WG
        WG -- "5/13 software" --> S5
        S5 -- "6/13 extensions" --> S6
        S6 -- "7/13 Start menu" --> S7
        S7 -- "8/13 taskbar" --> S8
        S8 -- "9/13 startup tasks" --> S9
        S9 -- "10/13 git config" --> S10
        S10 -- "11/13 gh + SSH" --> S11
        S11 -- "12/13 into C:\code" --> S12
        S12 -- "13/13 exclusions" --> S13
    end

    USB -- "boot the machine" --> WIN
    WIN -- "sign in, double-click D:\install.cmd" --> IC
    WIN -. "or admin Windows PowerShell" .-> IRM
    RB -- "no: up to date<br/>step 3/13" --> S3
    S13 --> DONE(["Sign in again: workstation ready"])
```

### Preparation: the USB drive

With tiny11, at each new Windows 11 release: download the Windows 11 ISO of Microsoft (<https://www.microsoft.com/software-download/windows11>) into `iso\` (ignored by git), then, in an administrator console:

```powershell
.\scripts\Update-Tiny11Iso.ps1 -WriteUsb
```

[`Update-Tiny11Iso.ps1`](#scriptsupdate-tiny11isops1) runs the other scripts, which also work on their own:

```powershell
.\scripts\Get-Tiny11Tools.ps1                       # Rufus, tiny11maker.ps1, oscdimg.exe into iso\
.\scripts\New-Tiny11Iso.ps1 .\iso\Win11_French_x64.iso  # Microsoft ISO -> iso\tiny11.iso
.\scripts\New-InstallerIso.ps1                      # -> iso\tiny11-install.iso, with install.cmd
.\scripts\Test-InstallIso.ps1 .\iso\tiny11-install.iso -Installer  # checks an ISO or a drive
.\scripts\Write-IsoToUsb.ps1                        # -> USB drive, with Rufus
```

 The [test VM](#test-vm-a-pc-from-scratch) installs that same `iso\tiny11-install.iso`.

On a drive you already have, copy [`install.cmd`](install.cmd) to the root of the USB drive you use to install Windows (for example `D:\install.cmd`). [`Copy-InstallerToUsb.ps1`](#scriptscopy-installertousbps1) does it for you, finds the drive on its own, also copies PowerShell 7 to the drive, and edits the drive's `autounattend.xml` so that the setup starts by itself at the first sign-in:

```powershell
.\scripts\Copy-InstallerToUsb.ps1
```

`install.cmd` only launches the setup: it downloads the latest `bootstrap.ps1` from GitHub every time, so no web browser is needed on the machine. Only the copy of PowerShell 7 ages: run the script again from time to time to refresh it.

### Phase 1: install Windows

Install Windows 10 or 11 (tiny11 works), create your account (it must be an administrator of the machine) and connect the machine to the Internet, preferably over Ethernet: tiny11 does not always include the Wi-Fi driver.

### Phase 2: PowerShell 7, then Windows updates with reboots

Sign in and double-click `D:\install.cmd`: it asks for administrator rights, then starts the bootstrap. You can remove the drive once the bootstrap has started.

Without the drive, the same thing in one line, in a **Windows PowerShell console run as administrator** (`Win + R`, `powershell`, `Ctrl + Shift + Enter`):

```powershell
irm https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/main/bootstrap.ps1 | iex
```

[`bootstrap.ps1`](bootstrap.ps1) starts under Windows PowerShell 5.1, the only PowerShell on a fresh Windows, and leaves it as soon as it can:

1. it copies the repository to `C:\ProgramData\SErardLab.PoSh`;
2. it installs **PowerShell 7**, latest release, from the official zip published on GitHub (SHA-256 checked) into `C:\Program Files\PowerShell\7`, adds it to the machine `PATH` and to the Start menu; an older version found there is upgraded;
3. it **restarts itself under `pwsh`**: everything that follows runs under PowerShell 7.

Started from `install.cmd`, Windows PowerShell is not needed at all (except for the administrator rights prompt): `install.cmd` uses `pwsh` when it is already installed, or else installs it from the zip copied to the drive (checksum checked with `certutil`, extracted with `tar`), then starts the bootstrap directly under `pwsh`, which adds it to the `PATH` and the Start menu. Only when neither is available does the bootstrap go through Windows PowerShell as above. If GitHub cannot be reached for the zip, the bootstrap falls back on winget, when present.

> The zip is used rather than the MSIX package (the only installer the latest releases ship besides the zip): MSIX installs PowerShell per user, in a sandbox that redirects some registry and file writes the setup relies on. The zip installation is not updated by Windows or the Store: run the bootstrap again to upgrade it (it then replaces the folder, once every `pwsh` window is closed).

Then [`Update-Windows.ps1`](#scriptsupdate-windowsps1) installs Windows updates. When a reboot is needed:

1. a scheduled task `\SErardLab.PoSh\Resume-WindowsUpdate` is created to restart the bootstrap under `pwsh`;
2. the machine reboots after 30 seconds (`shutdown /a` to cancel);
3. **sign in**: the bootstrap resumes on its own in a console and checks for updates again.

The cycle repeats until Windows is up to date (10 passes at most). The scheduled task is then deleted and the bootstrap moves on to phase 3, with no action needed.

### Phase 3: installation and configuration

In the same console, still under PowerShell 7, the bootstrap goes on with:

1. [Windows settings](#windows-settings): long paths, High performance power plan, hibernation;
2. **winget**, if missing: installed through the [`Microsoft.WinGet.Client`](https://www.powershellgallery.com/packages/Microsoft.WinGet.Client) module (`Repair-WinGetPackageManager -Latest`);
3. [`Install-WingetApps.ps1`](#scriptsinstall-wingetappsps1): installs the software at pinned versions, including Git and the Chrome and Firefox browsers;
4. [`Install-VSCodeExtensions.ps1`](#scriptsinstall-vscodeextensionsps1): VS Code and VS Code Insiders extensions;
5. [`Set-StartPins.ps1`](#scriptsset-startpinsps1): Start menu pins;
6. [`Set-TaskbarLinks.ps1`](#scriptsset-taskbarlinksps1): web links pinned to the taskbar, opening in Firefox;
7. [`Register-StartupApps.ps1`](#scriptsregister-startupappsps1): GestureSign, AltSnap and TMOG at startup;
8. [`Initialize-Git.ps1`](#scriptsinitialize-gitps1): global Git configuration;
9. [`Initialize-GitHub.ps1`](#scriptsinitialize-githubps1): GitHub CLI and SSH access. **This step needs you**: gh shows a one-time code to enter at <https://github.com/login/device>, from the machine or from your phone;
10. [`Clone-Repositories.ps1`](#scriptsclone-repositoriesps1): clones the repositories into `C:\code` over SSH (skipped if step 9 failed);
11. [`Fix-WindowsDefender.ps1`](#windows-settings): Microsoft Defender exclusions for development (skipped when Defender is absent). It comes last because it only excludes folders that exist.

The bootstrap numbers its steps 1/13 to 13/13: PowerShell 7, Windows updates, then these eleven. If winget cannot be installed, the bootstrap stops. Otherwise, a failed step does not stop the following ones: errors are listed at the end. Then sign in to a new Windows session so that GestureSign, AltSnap and TMOG start.

### Variants

```powershell
# Skip the Windows updates (Windows already up to date)
D:\install.cmd -SkipWindowsUpdate
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/main/bootstrap.ps1))) -SkipWindowsUpdate

# Test a pull request's branch before merging it: its bootstrap, and its scripts (-Branch)
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/my-branch/bootstrap.ps1))) -Branch my-branch

# From a local clone: uses the clone's scripts instead of downloading the repository
.\bootstrap.ps1
```

Running the bootstrap again is safe: each step skips what is already done.

## Requirements

- Windows 10 or 11, with an administrator account
- [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) (`pwsh`): installed by the bootstrap before anything else

The bootstrap runs every script under PowerShell 7. The scripts still work under Windows PowerShell 5.1 and are plain ASCII, so both versions read them correctly; `bootstrap.ps1` must stay 5.1-compatible, since that is where it starts. The one exception to ASCII, `Initialize-Git.ps1`, contains an accented name and is saved as UTF-8 with BOM, which both versions also read correctly. Keep it that way when editing: Windows PowerShell 5.1 misreads UTF-8 files without BOM.

## Scripts

### `scripts/Update-Windows.ps1`

Installs Windows updates through the built-in Windows Update API (no module to install), rebooting as many times as needed.

- Like Windows Update, it installs only important and recommended updates. `-IncludeOptional` adds optional ones, optional drivers in particular.
- Software updates that might wait for user input are skipped, so as not to block an unattended setup.
- Before each reboot, the script creates the scheduled task `\SErardLab.PoSh\Resume-WindowsUpdate`, which runs the script given by `-ResumeScript` (itself by default) at sign-in. It deletes the task once Windows is up to date, or on error.
- The pass count is kept in `HKLM:\SOFTWARE\SErardLab.PoSh` and capped by `-MaxPasses` (10 by default), so that a failing update cannot cause an endless reboot loop.

```powershell
# On its own, in a console run as administrator
pwsh -ExecutionPolicy Bypass -File .\scripts\Update-Windows.ps1

# Including optional updates, with 60 s before each reboot
pwsh -ExecutionPolicy Bypass -File .\scripts\Update-Windows.ps1 -IncludeOptional -RebootDelay 60
```

Exit codes: `0` Windows is up to date; `1` error or failed updates; `3010` reboot scheduled.

### Windows settings

Four scripts copied from [Quietly](https://github.com/serard-lab/Quietly), each a thin wrapper around its module in `scripts/lib/`. They need PowerShell 7.7 or later and administrator rights, and accept `-WhatIf`.

| Script | Effect |
| --- | --- |
| `Enable-WindowsLongPaths.ps1` | Sets `LongPathsEnabled` to 1 in `HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem`, for applications that support paths over 260 characters. |
| `Enable-WindowsPerformanceMode.ps1` | Activates the High performance power plan (`powercfg /setactive SCHEME_MIN`). |
| `Enable-WindowsHibernation.ps1` | Enables hibernation (`powercfg /hibernate on`). |
| `Fix-WindowsDefender.ps1` | Adds Microsoft Defender exclusions: the folders `C:\code`, `~\source\repos`, `~\.nuget\packages`, npm cache, VS Code Insiders and `Program Files\dotnet` (those that exist), the processes `dotnet`, `MSBuild`, `VBCSCompiler`, `node`, `code`, `git`, `codex`, `claude`, and the `vhdx` extension. |

```powershell
# Show what would be done, without changing anything
pwsh -File .\scripts\Fix-WindowsDefender.ps1 -WhatIf
```

> **Security:** excluded folders and processes are no longer scanned by Defender. That is the point (builds and clones are much faster), but malware dropped in `C:\code` or run as `node.exe` would not be detected either.

### `scripts/Profile-MsMpEng.ps1`

Finds what Microsoft Defender's real-time scanning (`MsMpEng.exe`) spends its time on, to choose the exclusions of `Fix-WindowsDefender.ps1`. It records a Defender performance trace while you reproduce the slow work (a build, a clone...), then prints the processes, files and extensions that cost the most scanning time (top 10, 20 and 10). The bootstrap does not run it.

- It needs PowerShell 7.7 or later, administrator rights and the `ConfigDefenderPerformance` module, which comes with Defender.
- Press Enter to stop recording. The trace is saved to `-OutputFile` (`.\defender.etl` by default); `Get-MpPerformanceReport` can read it again later.

```powershell
pwsh -File .\scripts\Profile-MsMpEng.ps1
pwsh -File .\scripts\Profile-MsMpEng.ps1 -OutputFile C:\temp\build.etl
```

### `scripts/Install-WingetApps.ps1`

Installs the machine's software with winget, each at a pinned version. The list was extracted on 2026-12-20 with `winget export --include-versions`.

- A package that is already installed is skipped, even at another version: the script neither upgrades nor downgrades anything. It shows a warning when the installed version differs from the pinned one.
- When the installed version was no longer available on winget, the closest available version is pinned; a comment in the script says so.
- Firefox (`Mozilla.Firefox.fr`) was added by hand: it was installed outside winget, so the export missed it. Together with Chrome, it gives a browser to Windows editions that ship without one, such as tiny11.
- Components that ship with Windows (Edge, OneDrive, App Installer) and dependencies that winget installs on its own (VCLibs, UI.Xaml, Windows App Runtime…) are left out, as is PowerShell 7, which the bootstrap installs first, at its latest version, from the official zip.
- Visual Studio Build Tools 2022 and Visual Studio Community 2026 are installed with the workloads and components of their configuration file, in [`data/`](data/) (`visual-studio-build-tools-2022.vsconfig`, `visual-studio-community-2026.vsconfig`), passed to the Visual Studio installer with `winget --custom "--config <file>"`. To change them: Visual Studio Installer, **More > Export configuration**, then replace the file. An edition that is already installed is skipped: its configuration is not applied.

```powershell
# Install everything
pwsh -ExecutionPolicy Bypass -File .\scripts\Install-WingetApps.ps1

# Show what would be installed, without changing anything
.\scripts\Install-WingetApps.ps1 -WhatIf

# Install only part of the list (wildcards allowed)
.\scripts\Install-WingetApps.ps1 -Id 'Microsoft.DotNet.*', 'Git.Git'
```

The script exits with code 1 if at least one installation fails, and lists the failures.

### `scripts/Install-VSCodeExtensions.ps1`

Installs the extensions of VS Code and VS Code Insiders, from one list per edition in [`data/`](data/): [`vscode-extensions.txt`](data/vscode-extensions.txt) (used with `code`) and [`vscode-insiders-extensions.txt`](data/vscode-insiders-extensions.txt) (used with `code-insiders`), extracted on 2026-12-20.

- An edition that is not installed is skipped, with a warning; an extension that is already installed is skipped, whatever its version.
- The lists record each extension's version, but the latest one is installed by default: VS Code stops updating an extension installed at an explicit version. `-ExactVersion` installs the recorded versions.
- To refresh a list: `code --list-extensions --show-versions` (or `code-insiders ...`), keeping the comment lines at the top.

```powershell
# Both editions
.\scripts\Install-VSCodeExtensions.ps1

# Show what would be installed, without changing anything
.\scripts\Install-VSCodeExtensions.ps1 -WhatIf

# One edition, part of the list, at the recorded versions
.\scripts\Install-VSCodeExtensions.ps1 -Edition Insiders -Id 'ms-python.*' -ExactVersion
```

The script exits with code 1 if at least one installation fails, and lists the failures.

### `scripts/Set-StartPins.ps1`

Pins to the Start menu the applications pinned on the reference machine (12 of them: Firefox, VS Code and VS Code Insiders, Windows Terminal, Visual Studio, GestureSign, AltSnap…).

Windows 11 keeps each user's Start menu pins in a file, `start2.bin`, in the Start menu's package folder. Apart from an MDM policy, which locks the layout, there is no supported way to pin an application from a script: the script restores that file, saved in [`data/start2.bin`](data/start2.bin), then restarts the Start menu. [`data/start-pins.json`](data/start-pins.json) lists the same pins in readable form (`Export-StartLayout`); the script uses it to report the pinned applications that are not installed, which the Start menu does not show.

- The pins **replace** the current ones. The current file is saved as `start2.bin.bak` the first time.
- The Firefox pin is the Microsoft Store version of Firefox (`Mozilla.Firefox_n80bbvh6b1yt2!App`), not the one `Install-WingetApps.ps1` installs: it is reported as missing until the Store version is installed.
- `-Export` saves the current machine's pins to `data/`, to update them in the repository (preferably under PowerShell 7, which writes a tidier JSON).

```powershell
# Restore the saved pins
.\scripts\Set-StartPins.ps1

# Check which pinned applications are missing, without changing anything
.\scripts\Set-StartPins.ps1 -WhatIf

# Save this machine's pins to data/
.\scripts\Set-StartPins.ps1 -Export
```

### `scripts/Set-TaskbarLinks.ps1`

Pins web links to the taskbar, each opening in a new Firefox window. The links are listed in [`data/taskbar-links.json`](data/taskbar-links.json) (`{ "links": [ { "name": "...", "url": "https://..." } ] }`).

1. For each link, creates a shortcut in the Start menu, under `Web links`, that runs `firefox.exe -new-window <url>`, with the site's icon (its `favicon.ico`, or Firefox's) and an AppUserModelID of its own (`SErardLab.PoSh.WebLink.<name>`): without it, Windows would take every shortcut to `firefox.exe` for Firefox itself and pin only one.
2. Pins the shortcuts through a Windows 11 taskbar layout file (`%LOCALAPPDATA%\SErardLab.PoSh\TaskbarLayout.xml`), set by the user's "Start Layout" policy (`HKCU\Software\Policies\Microsoft\Windows\Explorer`: `StartLayoutFile`, `LockedStartLayout`). The links are added after the current pins.
3. Restarts the taskbar (`explorer.exe`).

- Firefox's own "Taskbar Tabs" cannot be created from a script: these links open an ordinary Firefox window.
- Firefox is looked for in Program Files, then as the Microsoft Store version; without it, nothing is pinned (warning). `-BrowserPath` names another `firefox.exe`.
- `-NoPin` only creates the shortcuts; `-Remove` deletes the shortcuts, the layout file and the policy values (the pins stay until unpinned by hand).

```powershell
# Create and pin the links
.\scripts\Set-TaskbarLinks.ps1

# Show what would be done, without changing anything
.\scripts\Set-TaskbarLinks.ps1 -WhatIf

# Remove the shortcuts and the policy
.\scripts\Set-TaskbarLinks.ps1 -Remove
```

### `scripts/Register-StartupApps.ps1`

Starts [GestureSign](https://github.com/TransposonY/GestureSign), [AltSnap](https://github.com/RamonUnch/AltSnap) and Task Manager TMOG as administrator at sign-in, without a UAC prompt.

To do so, the script creates one scheduled task per application in the `\StartupApps\` folder of Task Scheduler. These tasks run at the current user's sign-in, with the highest privileges.

- **GestureSign** is started through `pwsh -Command "& '...\GestureSign.exe'"`. The script starts the `GestureSign.exe` daemon, not the `GestureSign.ControlPanel.exe` settings window, so no GestureSign window appears at startup.
- **AltSnap** is started directly. The script looks for `AltSnap.exe` in `%APPDATA%\AltSnap`, then in `Program Files`.
- **Task Manager TMOG** is started directly, from `Program Files\Task Manager TMOG\Task Manager.exe` (task `TMOG`).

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
- `user.name` and `user.email`: the identity used for commits, set by `-UserName` and `-UserEmail`. The email defaults to the GitHub noreply address, so that commits do not expose a real address.

```powershell
# Default identity
.\scripts\Initialize-Git.ps1

# Another identity
.\scripts\Initialize-Git.ps1 -UserName 'Jane Doe' -UserEmail 'jane@example.com'
```

### `scripts/Initialize-GitHub.ps1`

Installs and configures [GitHub CLI](https://cli.github.com/) and SSH access to GitHub:

1. installs `gh` with winget if it is missing;
2. creates an ed25519 SSH key (`~\.ssh\id_ed25519`) if there is none, with the `ssh-keygen` bundled with Git, since tiny11 may lack the Windows OpenSSH client;
3. adds GitHub's SSH host keys to `known_hosts`, taken from <https://api.github.com/meta> over HTTPS rather than trusted on first connection;
4. signs in with `gh auth login` using SSH as the Git protocol (interactive: one-time code at <https://github.com/login/device>);
5. adds the public key to the GitHub account, named after the computer, then checks access with `ssh -T git@github.com`.

Each step is skipped when already done.

> **Security:** the SSH key is created **without a passphrase**, so that the setup can run unattended. Add one afterwards if you want: `ssh-keygen -p -f ~\.ssh\id_ed25519`.

```powershell
.\scripts\Initialize-GitHub.ps1

# Another key, with another name on GitHub
.\scripts\Initialize-GitHub.ps1 -KeyPath ~\.ssh\id_work -KeyTitle 'WORK-PC'
```

### `scripts/Clone-Repositories.ps1`

Clones the repositories into `C:\code` over SSH (`git@github.com:serard-lab/...`): Quietly, PoSh.PoSh, Requirements and SErardLab.PoSh.

- The `develop` branch is checked out (currently Quietly and Requirements). A repository without a `develop` branch is cloned on its default branch, with a warning (currently PoSh.PoSh and SErardLab.PoSh, on `main`).
- A repository whose folder already exists is skipped: nothing is overwritten.
- SSH access must be set up first, with [`Initialize-GitHub.ps1`](#scriptsinitialize-githubps1).

```powershell
.\scripts\Clone-Repositories.ps1

# Another folder, branch or list
.\scripts\Clone-Repositories.ps1 -Root D:\src -Branch main -Repositories 'Quietly', 'Requirements'
```

### `scripts/Copy-InstallerToUsb.ps1`

Prepares the Windows install USB drive:

1. copies [`install.cmd`](install.cmd) to its root, when it differs from the one already there;
2. copies the official zip of the latest **PowerShell 7** release to `PowerShell\` on the drive (`PowerShell-<version>-win-x64.zip`, about 110 MB), with a `.sha256` file that `install.cmd` checks before extracting it. The download is checked against the release's `hashes.sha256`; the zip is replaced only when a newer release is out, and older ones are removed;
3. adds a first sign-in command to `autounattend.xml`, at the root of the drive, so that the setup starts on its own at the first sign-in on the new Windows. The command looks for `install.cmd` on every drive and runs it; if the USB drive has been removed meanwhile, it runs the bootstrap straight from GitHub (`irm | iex`) in an administrator console.

Details:

- By default, the drive is detected: a removable drive holding `setup.exe` and `sources\boot.wim`. This avoids relying on a drive letter, which can change from one plug-in to the next, and skips the tiny `UEFI_NTFS` partition that Rufus adds to the drive.
- `-Drive` forces the target. A drive that does not look like Windows install media is refused, unless `-Force` is given.
- `-Path` targets a folder instead of a drive: the content of an ISO copied to disk, as [`New-InstallerIso.ps1`](#scriptsnew-installerisops1) does.
- The first sign-in command is recognized by its description: running the script again updates it, never duplicates it. The rest of `autounattend.xml` (tiny11 settings, for instance) is kept.
- The `autounattend.xml` of `tiny11maker.ps1` holds a `<component>` (`ConfigureChatAutoInstall`) right under `<unattend>`, outside any `<settings pass>`, which the answer file schema does not allow: the script moves it into the `specialize` pass, where that setting belongs.
- Before the first change, the original `autounattend.xml` is saved as `autounattend.xml.bak`; an existing backup is never overwritten. If there is no `autounattend.xml`, a minimal one is created, holding only this command.
- `-SkipAutounattend` leaves `autounattend.xml` alone; `-SkipPowerShell` does not copy PowerShell 7.
- `-Architecture arm64` (or `x64, arm64`) copies the ARM64 build; `install.cmd` picks the one matching the machine.

> Run the script again after recreating the drive (with Rufus or the tiny11 builder): that resets `autounattend.xml`.

```powershell
# Detect the drive, copy install.cmd and PowerShell 7, update autounattend.xml
.\scripts\Copy-InstallerToUsb.ps1

# Force the drive, or show what would be done
.\scripts\Copy-InstallerToUsb.ps1 -Drive D:
.\scripts\Copy-InstallerToUsb.ps1 -WhatIf
```

### `scripts/Update-Tiny11Iso.ps1`

Remakes `iso\tiny11.iso` and `iso\tiny11-install.iso` from a Windows 11 ISO of Microsoft, checks them, and replaces the previous ones only when both are good. Run it as administrator, at each new Windows 11 release:

0. excludes the working folder `iso\work` from Microsoft Defender and from the VS Code file watcher (`files.watcherExclude` in `.vscode\settings.json`), until the end, even on failure: during the build it holds a mounted Windows image, hundreds of thousands of files. An exclusion already there (`C:\code` by [`Fix-WindowsDefender.ps1`](#windows-settings), for instance) is used and left alone; only what the script added is removed ([`scripts/lib/Tiny11WorkExclusion.psm1`](scripts/lib/Tiny11WorkExclusion.psm1));
1. [`New-Tiny11Iso.ps1`](#scriptsnew-tiny11isops1): Microsoft ISO → `tiny11.iso`;
2. [`Test-InstallIso.ps1`](#scriptstest-installisops1) `-Edition`: install media, a single image of the edition;
3. [`New-InstallerIso.ps1`](#scriptsnew-installerisops1): `tiny11.iso` → `tiny11-install.iso`;
4. `Test-InstallIso.ps1 -Edition -Installer`: the same, plus `install.cmd`, PowerShell 7 and the first sign-in command;
5. replaces the previous ISOs. Until then the new ones are `tiny11.new.iso` and `tiny11-install.new.iso`: on failure they are removed, and the previous ISOs are kept;
6. with `-WriteUsb`, [`Write-IsoToUsb.ps1`](#scriptswrite-isotousbps1) writes `tiny11-install.iso` to a USB drive.

- The Microsoft ISO is the first argument, or else the newest `iso\*.iso` not named `tiny11*`.
- `-Edition` (`Professional` by default) is the edition kept; `-OutputFolder` replaces `iso\`.
- `-SkipTiny11` reuses the existing `tiny11.iso` and remakes only `tiny11-install.iso` (a few minutes): to refresh `install.cmd` and PowerShell 7.

```powershell
.\scripts\Update-Tiny11Iso.ps1
.\scripts\Update-Tiny11Iso.ps1 .\iso\Win11_25H2_French_x64.iso -WriteUsb
.\scripts\Update-Tiny11Iso.ps1 -SkipTiny11
```

### `scripts/Test-InstallIso.ps1`

Checks install media made by the scripts, an ISO (mounted read-only, as administrator) or a folder or drive, and prints each check with `[+]` or `[-]`; exits with code 1 when one fails:

- always: `setup.exe`, `sources\boot.wim`, the UEFI boot file, an `install.wim`/`install.esd` that dism can read;
- `-Edition`: a single image, of that edition;
- `-Installer`: what `New-InstallerIso.ps1` adds (`install.cmd`, the PowerShell 7 zip with its `.sha256`, the first sign-in command in `autounattend.xml`), no `autounattend.xml.bak`, and no answer file added by Rufus.

`Update-Tiny11Iso.ps1` runs it on both ISOs, `Write-IsoToUsb.ps1` on the ISO and on the drive written.

```powershell
.\scripts\Test-InstallIso.ps1 .\iso\tiny11-install.iso -Edition Professional -Installer
.\scripts\Test-InstallIso.ps1 E:\ -Installer
```

### `scripts/Get-Tiny11Tools.ps1`

Downloads into `iso\` (ignored by git) the tools that make the install media:

- [Rufus](https://github.com/pbatard/rufus), the latest release, checked against the SHA-256 GitHub publishes and against its Authenticode signature;
- [`tiny11maker.ps1`](https://github.com/ntdevlabs/tiny11builder) and its `autounattend.xml`, the script version of tiny11, into `iso\tiny11maker-<commit>`. They come from a fixed commit and are checked against fixed SHA-256 hashes, since the script runs as administrator: a newer version is adopted by updating the commit and the hashes in the script, after reading its changes;
- `oscdimg.exe` 2.56 from Microsoft's symbol server (the copy `tiny11maker.ps1` itself downloads), checked against a fixed SHA-256: it is not Authenticode-signed. The Windows ADK has a signed one ([`Initialize-HyperVHost.ps1`](#scriptsinitialize-hypervhostps1) installs it), which the scripts prefer.

Older versions are removed; files already up to date are not downloaded again. The other scripts call it when a tool is missing.

```powershell
.\scripts\Get-Tiny11Tools.ps1
.\scripts\Get-Tiny11Tools.ps1 -SkipRufus -WhatIf
```

### `scripts/New-Tiny11Iso.ps1`

Makes `iso\tiny11.iso` from a Windows 11 ISO of Microsoft, by running `tiny11maker.ps1` without any prompt. Run it as administrator; it takes from 20 minutes to an hour and about 25 GB in the working folder.

- The image kept is the one of `-Edition` (`Professional` by default: `Core`, `Education`...), or `-ImageIndex`; a wrong value lists the images of the ISO.
- `tiny11maker.ps1` runs under Windows PowerShell 5.1, from a copy in a working folder (`iso\work\tiny11` by default, `-WorkPath`, without spaces): without `-SCRATCH`, it works in its own folder. What an interrupted run left in `iso\work\tiny11` (mounted image, registry hives, files) is cleaned up at the next run. Its questions (the image index, "Press Enter" at the end) are answered by a `Read-Host` function defined before it runs, which takes precedence over the cmdlet; any other question stops it.
- Its log is kept as `iso\tiny11maker.log`. On failure, the image left mounted is discarded, the registry hives left loaded are unloaded, and the working folder is removed.
- It makes the "tiny11" flavour: the list of removed apps is fixed in `tiny11maker.ps1`, not read from a Tiny11 Builder recipe. Windows Update and Defender are kept.

```powershell
.\scripts\New-Tiny11Iso.ps1 .\iso\Win11_French_x64.iso
.\scripts\New-Tiny11Iso.ps1 D:\Win11.iso -Edition Core -OutputIso D:\tiny11-home.iso -Force
```

### `scripts/New-InstallerIso.ps1`

Makes a copy of a Windows ISO prepared like the install USB drive: it copies the ISO's content into a working folder, runs [`Copy-InstallerToUsb.ps1`](#scriptscopy-installertousbps1) on it (`-Path`: a folder instead of a drive), then builds the new ISO with `oscdimg`, bootable in BIOS and UEFI, with the label of the original. The source ISO is not changed.

- By default, `iso\tiny11.iso` becomes `iso\tiny11-install.iso`: the ISO [`Write-IsoToUsb.ps1`](#scriptswrite-isotousbps1) writes and the test VM installs. Any Windows ISO works (`<source>-install.iso`, or `-OutputIso`); `-Force` overwrites it.
- Needs administrator rights (mounting the ISO) and `oscdimg.exe`: the Windows ADK's, or else `iso\oscdimg.exe` ([`Get-Tiny11Tools.ps1`](#scriptsget-tiny11toolsps1), called when missing).
- The working folder is `iso\work\installer`, removed at the end, unless `-WorkPath` is given: it is then kept, and the next run copies only what changed and does not download PowerShell 7 again.
- `-Architecture`, `-SkipPowerShell` and `-SkipAutounattend` are passed to `Copy-InstallerToUsb.ps1`.

```powershell
.\scripts\New-InstallerIso.ps1
.\scripts\New-InstallerIso.ps1 D:\iso\Win11.iso -OutputIso D:\iso\Win11-serardlab.iso -Force
```

### `scripts/Write-IsoToUsb.ps1`

Writes `iso\tiny11-install.iso` to a USB drive with Rufus, then checks the drive. Rufus has no command line to write a drive: the script prepares it, starts it with the ISO selected, and waits for it to close.

1. Checks the ISO with `Test-InstallIso.ps1 -Installer` (warns when a check fails), and that a USB disk is plugged in (lists them).
2. Runs Rufus in portable mode, with a `rufus.ini` beside it: the options of the "Windows User Experience" dialog are all unchecked (the answer file of the ISO already does what they do, and the one Rufus would add in `sources\$OEM$` could take precedence over it), and the update check is disabled (no prompt at first start). `-KeepRufusOptions` leaves `rufus.ini` alone.
3. In Rufus: choose the drive under *Device*, click *START*, *OK* in "Windows User Experience" with every option unchecked, *OK* to erase the drive, wait for *READY*, close Rufus.
4. Checks the drive with `Test-InstallIso.ps1 -Installer`: `install.cmd`, the PowerShell 7 zip, the first sign-in command, and no answer file added by Rufus.

```powershell
.\scripts\Write-IsoToUsb.ps1
.\scripts\Write-IsoToUsb.ps1 -IsoPath D:\iso\Win11-install.iso -FileSystem NTFS
```

### `scripts/Initialize-HyperVHost.ps1`

Prepares the machine, once, to build the Packer test VMs of [`test/packer`](#test-vm-a-pc-from-scratch) with Hyper-V; it also installs the signed `oscdimg.exe` of the Windows ADK, which [`New-InstallerIso.ps1`](#scriptsnew-installerisops1) prefers. Run it as administrator:

1. checks that Hyper-V can run (hardware virtualization enabled, an edition with Hyper-V: not Home);
2. enables Hyper-V (WSL2 keeps working; VirtualBox then runs on top of Hyper-V, more slowly);
3. adds the user to Hyper-V Administrators, so that `packer build` runs without elevation (from the next sign-in);
4. installs Packer with winget when missing, then the plugins of the templates under `test\packer` (`packer init`), and Vagrant;
5. finds `oscdimg.exe`, or installs the Deployment Tools of the Windows ADK with winget;
6. checks the `Default Switch` virtual switch.

Each step skips what is already done. When Hyper-V has just been enabled, restart (or use `-Restart`), then run it again.

```powershell
.\scripts\Initialize-HyperVHost.ps1
.\scripts\Initialize-HyperVHost.ps1 -Restart
.\scripts\Initialize-HyperVHost.ps1 -WhatIf
```

### `scripts/Invoke-VmTest.ps1`

The entry point of the [test VM](#test-vm-a-pc-from-scratch): tests the whole chain in Hyper-V VMs, from the Windows 11 ISO of Microsoft to a machine set up and checked, with Packer and Vagrant (not to be confused with the Pester tests, `test\*.Tests.ps1`, which it runs among other things). Run it as administrator, after [`Initialize-HyperVHost.ps1`](#scriptsinitialize-hypervhostps1), with the ISO of Microsoft in `iso\` (`Windows11_*.iso`):

1. [`Update-Tiny11Iso.ps1`](#scriptsupdate-tiny11isops1) on the latest `iso\Windows11_*.iso` (by the build number of its name: `..._26300_9457.iso`): `iso\tiny11.iso` with `tiny11maker.ps1`, then `iso\tiny11-install.iso`, the same with `install.cmd`, PowerShell 7 and the first sign-in command that runs `install.cmd` at the end of OOBE; both checked;
2. the test ISO, with `test\packer\windows11\New-Tiny11TestIso.ps1`: what a person answers during Windows Setup, and WinRM for Packer; only when it is older than `iso\tiny11-install.iso`;
3. removes the Packer VM the previous build kept in Hyper-V, with its disks;
4. `packer init`, then `packer build`: the VM installs tiny11, runs `install.cmd` and the whole bootstrap (hours: Windows updates, Visual Studio...; enter the GitHub CLI code in the VM console at step 11), then becomes a new Vagrant box. The previous box is kept until the build works;
5. destroys the Vagrant copies of the previous box and adds the new box (`vagrant box add --force`);
6. `vagrant up --provision`: a disposable copy of the box gets the working copy of the repository, checks that everything is installed ([`Test-Installation.ps1`](test/packer/windows11/provision/Test-Installation.ps1): the winget packages of `Install-WingetApps.ps1`, the VS Code extensions of `data\`, Git, the GitHub CLI signed in, the repositories of `Clone-Repositories.ps1`), then runs `test\Invoke-Tests.ps1 -Include System` (`-TestTags` for other tags);
7. destroys the copy when all passes (`-KeepVm` keeps it); otherwise keeps it, to look at it, and exits with 1.

```powershell
# Everything: from the Windows 11 ISO to the checks (hours)
.\scripts\Invoke-VmTest.ps1
.\scripts\Invoke-VmTest.ps1 -SourceIso D:\Win11_25H2_French_x64.iso -Edition Professional

# With the current iso\tiny11-install.iso
.\scripts\Invoke-VmTest.ps1 -SkipIso

# The checks and tests only, in a copy of the current box (minutes): after a change of the scripts
.\scripts\Invoke-VmTest.ps1 -SkipBuild
.\scripts\Invoke-VmTest.ps1 -SkipBuild -TestTags System, Network -KeepVm

# The box only; keeps the VM on error, to look at it
.\scripts\Invoke-VmTest.ps1 -SkipTests -OnError abort
```

`-Headless` runs the build without the VM console. On error the Packer VM is kept (`-OnError abort`): the Packer log is in `test\packer\windows11\logs\`, and [`Get-VmSetupLog.ps1`](test/packer/windows11/README.md#when-it-fails-the-logs) copies the Windows Setup logs from its disk.

## Tests

Pester tests, in [`test/`](test/). Run them under PowerShell 7.7 or later, with Pester 6.3.0 or later (installed for the current user if missing; the GitHub workflows use the latest one):

```powershell
# Default: changes nothing on the machine, no download
.\test\Invoke-Tests.ps1

# Also download PowerShell 7 for real (about 110 MB, twice)
.\test\Invoke-Tests.ps1 -Include Network

# One file
.\test\Invoke-Tests.ps1 -Path .\test\bootstrap.Tests.ps1

# Update-Tiny11Iso.ps1 for real, from a Windows 11 ISO of Microsoft (administrator console)
.\test\Invoke-Tests.ps1 -Tag Iso
```

The scripts are run in a new process under both Windows PowerShell 5.1 and PowerShell 7 wherever they claim to work with both. What would change the machine is replaced: `winget`, Defender and `powercfg` are mocked, Git remotes are local repositories in a test folder (`url.<base>.insteadOf`), the Git configuration goes to a test file (`GIT_CONFIG_GLOBAL`), and the USB drive is a test folder mounted with `subst`. `install.cmd` is not run as a whole: its PowerShell 7 extraction routine is run on its own.

Tagged tests run on GitHub Actions only (`.github/workflows/tests.yml`, on pull requests to `main` or to a `feature/`, `chore/` or `fix/` branch, or run by hand), since the runner is thrown away after the job:

| Tag | What it does |
| --- | --- |
| `Network` | Downloads and installs PowerShell 7 for real, into a test folder. |
| `System` | Applies the Windows settings for real (long paths, power plan, Defender exclusions, startup tasks, machine `PATH`). Also runs in the [Vagrant copy of the test VM](test/packer/windows11/README.md#vagrant-the-tests-that-change-the-machine): `vagrant up` sends the working copy there and runs them. |
| `GitHub` | Runs `Initialize-GitHub.ps1` against the GitHub account: creates an SSH key, adds it to the account, checks SSH access, clones over SSH, then deletes the key from the account. Needs the `GH_TOKEN` repository secret: a classic token with the `admin:public_key` scope, or a fine-grained token with the "Git SSH keys" account permission (read and write). Without the secret, these tests are skipped. |

One tag runs on this machine only, never on GitHub Actions:

| Tag | What it does |
| --- | --- |
| `Iso` | [`Update-Tiny11Iso.Tests.ps1`](test/Update-Tiny11Iso.Tests.ps1): runs [`Update-Tiny11Iso.ps1`](#scriptsupdate-tiny11isops1) for real, checks that both ISOs pass [`Test-InstallIso.ps1`](#scriptstest-installisops1), that `tiny11maker.ps1` got no unexpected prompt, and that nothing is left behind (mounted image, registry hives, working folder). Without the tag, the same file tests `Update-Tiny11Iso.ps1` in a few seconds, with fake scripts in place of the ones it runs. The Windows 11 ISO of Microsoft is `TINY11_SOURCE_ISO`, or else the newest `iso\*.iso` not named `tiny11*`. Needs administrator rights, about 40 GB free, and from 20 minutes to an hour; skipped without the ISO or the rights. The ISOs are made in a test folder, removed afterwards. |

### Test VM: a PC from scratch

[`test/packer/windows11`](test/packer/windows11/README.md) installs `iso\tiny11-install.iso`, the ISO the [scripts](#preparation-the-usb-drive) make for the USB drive, in a Hyper-V VM with Packer, then waits for `install.cmd` and the whole bootstrap to finish, and makes a Vagrant box of the result. Its [`Vagrantfile`](test/packer/windows11/Vagrantfile) starts disposable copies of that box to run the `System` tests on the current files. [`scripts/Initialize-HyperVHost.ps1`](#scriptsinitialize-hypervhostps1) prepares the host (Hyper-V, Packer, Vagrant, `oscdimg`); [`scripts/Invoke-VmTest.ps1`](#scriptsinvoke-vmtestps1) runs it all.

### Mutation testing

[PSMutant](https://www.powershellgallery.com/packages/PSMutant) checks that the tests actually catch bugs. It copies the repository into a temporary folder, injects one small fault at a time into a script (a mutant: `-eq` turned into `-ne`, a condition forced to `$true`, a `-not` removed...) and runs that script's tests. A mutant the tests do not notice survives: it points to a missing assertion. The score is the share of mutants killed.

Mutants run on GitHub Actions only, with the latest Pester and PSMutant from the PowerShell Gallery (the tests job uses the latest Pester too):

- on each pull request, the "Mutation testing of the changed scripts" job of the Tests workflow mutates the scripts the pull request changes;
- the "Mutation testing" workflow ([`.github/workflows/mutation.yml`](.github/workflows/mutation.yml)) mutates every script, or the files given, when started by hand or by [`test/Invoke-Mutations.ps1`](test/Invoke-Mutations.ps1).

From a workstation, `Invoke-Mutations.ps1` runs nothing locally: it starts that workflow on the current branch (which must be pushed as it is) with the GitHub CLI, and prints the run's link.

```powershell
# What would be mutated, per file and operator, without running anything
.\test\Invoke-Mutations.ps1 -ListOnly

# Only some scripts, following the run until it ends
.\test\Invoke-Mutations.ps1 -File scripts/Set-TaskbarLinks.ps1 -Wait

# Everything (several hundred mutants)
.\test\Invoke-Mutations.ps1
```

- [`test/psmutant.config.json`](test/psmutant.config.json) lists the files to mutate, the tests of each one and the operators. `Initialize-Git.ps1` (no logic), `Initialize-GitHub.ps1` (tested against the GitHub account only) and the `Enable-Windows*.ps1` and `Fix-WindowsDefender.ps1` wrappers (their logic is in `scripts/lib`, which is mutated) are left out.
- The tests run the scripts in child processes, which Pester's coverage cannot see, so every mutant is evaluated (`coveredLinesOnly` is off).
- During a campaign, the `Network`, `System` and `GitHub` tests skip themselves (PSMutant does not filter by tag).
- Survivors appear as warnings on the run (and on the pull request); the reports (JSON, and SARIF for the survivors) are the run's `mutation-reports` artifact.

## Repository conventions

- The repository uses SHA-256 as its Git hash algorithm.
- Branches: `main` is the default branch and the only long-lived one. Each change is made on its own branch, named with a `feature/`, `chore/` or `fix/` prefix (`feature/taskbar-links`, `fix/clone-branch`...), and reaches `main` through a pull request, squash-merged; GitHub then deletes the branch. The tests run on pull requests to `main`, and to a `feature/`, `chore/` or `fix/` branch when one pull request is based on another. The setup (`install.cmd`, the `irm` one-liner, the scripts the bootstrap downloads) always comes from `main`.
- Line endings: LF everywhere, enforced by [`.gitattributes`](.gitattributes), except for `.bat` and `.cmd` files, which are stored as CRLF without conversion (`cmd.exe` misreads LF line endings).

<!-- markdownlint-disable MD033 -->
<p align="center">
    <h3 align="center">A Workstation-as-code developed by Stéphane Erard</h3>
</p>
<p align="center">    <picture>
        <img src="icons/serard.png" width="150" alt="SErardLab.PoSh"/>
    </picture></p>
<!-- markdownlint-enable MD033 -->