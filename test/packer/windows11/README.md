# tiny11 test VM (Packer, Hyper-V)

Installs a PC from scratch in a Hyper-V VM, the way a new machine is set up: tiny11 installed from its answer file, then `install.cmd` at the first sign-in, then the whole bootstrap (Windows updates with reboots, apps, settings). It installs `iso\tiny11-install.iso`, the very ISO the [scripts](../../../README.md#preparation-the-usb-drive) make and write to the USB drive, and tests three things at once:

- the tiny11 ISO made by [`New-Tiny11Iso.ps1`](../../../scripts/New-Tiny11Iso.ps1) (`tiny11maker.ps1`) and its answer file (`autounattend.xml`);
- what [`New-InstallerIso.ps1`](../../../scripts/New-InstallerIso.ps1) added to it with [`Copy-InstallerToUsb.ps1`](../../../scripts/Copy-InstallerToUsb.ps1): `install.cmd`, PowerShell 7 and the first sign-in command;
- [`install.cmd`](../../../install.cmd) and the [bootstrap](../../../bootstrap.ps1), downloaded from `main` as on a real machine.

The scripts that make the ISO are in [`scripts/`](../../../scripts); this folder holds only what the test adds.

## Files

| File | Role |
| --- | --- |
| [`scripts/Initialize-HyperVHost.ps1`](../../../scripts/Initialize-HyperVHost.ps1) | Prepares the host, once: Hyper-V, Hyper-V Administrators, Packer and its plugins, Vagrant, `oscdimg.exe`. |
| [`New-Tiny11TestIso.ps1`](New-Tiny11TestIso.ps1) | Makes `iso/tiny11-test.iso` from `iso\tiny11-install.iso` (root of the repository): adds what Windows Setup would ask a person, and WinRM for Packer. |
| [`windows11.pkr.hcl`](windows11.pkr.hcl) | The Packer template (`hyperv-iso`: generation 2, Secure Boot, TPM); makes the Vagrant box `box/tiny11-serardlab.box`. |
| [`Vagrantfile`](Vagrantfile) | Disposable copies of the VM, from the box, to run the tests that change the machine (see [Vagrant](#vagrant-the-tests-that-change-the-machine)). |
| [`Get-VmSetupLog.ps1`](Get-VmSetupLog.ps1) | On the host, when the installation fails: copies the Windows Setup logs (`Panther`) from the disk of the VM Packer kept, and shows their errors. |
| [`New-RepositoryArchive.ps1`](New-RepositoryArchive.ps1) | On the host: zips the working copy of the repository (`work/repository.zip`) for the Vagrant VM. |
| [`provision/Test-Tiny11Unattend.ps1`](provision/Test-Tiny11Unattend.ps1) | In the VM, at the first sign-in: checks the answer file used, the install media and the account, and shows what tiny11 removed. |
| [`provision/Wait-Bootstrap.ps1`](provision/Wait-Bootstrap.ps1) | In the VM: waits for install.cmd and the bootstrap to finish, across the reboots, then lists what they installed. |
| [`provision/Invoke-RepositoryTests.ps1`](provision/Invoke-RepositoryTests.ps1) | In the Vagrant VM: unzips the working copy, runs `Test-Installation.ps1`, then the tests, `System` included. |
| [`provision/Test-Installation.ps1`](provision/Test-Installation.ps1) | In the Vagrant VM: checks that everything the repository lists is installed (winget packages, VS Code extensions, Git, GitHub CLI, repositories). |

## Running it

In a console run as administrator (PowerShell 7 or Windows PowerShell 5.1):

```powershell
# 1. Once: Hyper-V, Packer and its plugins, Vagrant, oscdimg; restart when asked, then run it again
.\scripts\Initialize-HyperVHost.ps1

# 2. Everything, from the Windows 11 ISO of Microsoft in iso\ (Windows11_*.iso)
.\scripts\Invoke-VmTest.ps1
```

[`scripts/Invoke-VmTest.ps1`](../../../scripts/Invoke-VmTest.ps1) is the entry point: it runs `Update-Tiny11Iso.ps1` on the latest `iso\Windows11_*.iso` (the ISOs of the USB drive, `install.cmd` at the end of OOBE), `New-Tiny11TestIso.ps1` when the test ISO is out of date, removes the VM of the previous build, runs `packer init` and `packer build`, replaces the box in Vagrant, then `vagrant up`, which checks the installation and runs the tests (see [Vagrant](#vagrant-the-tests-that-change-the-machine)). By hand, the same steps are:

```powershell
.\scripts\Update-Tiny11Iso.ps1
.\test\packer\windows11\New-Tiny11TestIso.ps1
cd .\test\packer\windows11
packer init .
packer build .
vagrant destroy -f
vagrant box add serardlab/tiny11 box\tiny11-serardlab.box --force
vagrant up --provision
```

Packer opens the VM console. Then, with nothing to do except step 11 of the bootstrap:

1. Packer presses the key of "Press any key to boot from CD or DVD"; Windows Setup runs from the answer file (language, disk, edition, license), then OOBE without any screen.
2. At the first sign-in (automatic), the answer file enables WinRM, then runs the command of `Copy-InstallerToUsb.ps1`: `install.cmd` from the ISO, which elevates itself, installs PowerShell 7 from the zip on the ISO and starts the bootstrap.
3. Packer connects over WinRM and runs `Test-Tiny11Unattend.ps1`.
4. `Wait-Bootstrap.ps1` waits. At each reboot for Windows updates the WinRM connection drops: Packer reconnects (`install_retries`) once the VM has signed in again on its own.
5. **Step 11 (GitHub CLI)** shows a code to enter at <https://github.com/login/device>: enter it from the VM console, or from your phone. Until then, the setup waits (at most `install_timeout`).
6. When the bootstrap has finished, Packer shuts the VM down, exports it to `output`, makes the Vagrant box `box/tiny11-serardlab.box` from it (then deletes `output`), and leaves the VM in Hyper-V (`keep_vm`) to look at. `Invoke-VmTest.ps1` deletes it, with its disks, before the next build; by hand: Hyper-V Manager, or `Remove-VM tiny11-serardlab`.

Without the box (the export into `output` is still made, and kept): `packer build -except=box .`.

## When it fails: the logs

- **Packer**: `Invoke-VmTest.ps1` writes Packer's detailed log (`PACKER_LOG`) to `logs\packer-<date>.log`, and prints its path. By hand: `$env:PACKER_LOG = '1'; $env:PACKER_LOG_PATH = 'logs\packer.log'; packer build -on-error=abort .`.
- **Windows Setup**: on error, `Invoke-VmTest.ps1` keeps the VM (`-OnError abort`, the default; the next run removes it). [`Get-VmSetupLog.ps1`](Get-VmSetupLog.ps1) turns it off, mounts its disk read-only, copies `Windows\Panther` (specialize, OOBE, `UnattendGC`: the first sign-in commands), `$WINDOWS.~BT\Sources\Panther` (the copy of Windows to the disk) and `Windows\System32\Sysprep\Panther` into `logs\setup-<date>`, then shows `setuperr.log` and the errors of `setupact.log`:

  ```powershell
  .\test\packer\windows11\Get-VmSetupLog.ps1 -Force
  ```

- **An error shown by Windows Setup before its first reboot** (language, disk, edition, "Windows could not parse or process the unattend answer file"): its logs are in the VM's memory, not on the disk, and are lost when the VM is turned off. Read them in the VM console first (Hyper-V Manager, Connect): **Shift+F10** opens a command prompt, then `notepad X:\Windows\Panther\setuperr.log` (and `setupact.log`). The answer file used is `work\media\autounattend.xml`.
- **After the first sign-in** (`install.cmd`, the bootstrap): the VM is up, Packer's output shows the provisioners; the bootstrap's own output is in the VM console.

## Variables

Give them with `-var name=value`, for example `packer build -var memory=16384 -var headless=true .`.

| Variable | Default | Meaning |
| --- | --- | --- |
| `iso_path` | `iso/tiny11-test.iso` | ISO made by `New-Tiny11TestIso.ps1`. |
| `vm_name` | `tiny11-serardlab` | Name of the VM in Hyper-V. |
| `cpus`, `memory`, `disk_size` | 4, 8192 MB, 131072 MB | VM size (the disk is a dynamic VHDX). |
| `switch_name` | `Default Switch` | Virtual switch (DHCP and NAT). |
| `winrm_username`, `winrm_password` | `packer`, `packer` | Account created by the answer file: the same as `-UserName` and `-Password` of `New-Tiny11TestIso.ps1`. |
| `headless` | `false` | `true`: no VM console. |
| `install_timeout` | `8h` | Maximum wait for the whole setup. |
| `install_retries` | `60` | WinRM reconnections allowed during the wait. |
| `keep_vm` | `true` | Keeps the VM in Hyper-V after the build. |
| `output_directory` | `output` | Where the VM is exported, for the box; deleted once the box is made. |
| `box_path` | `box/tiny11-serardlab.box` | The Vagrant box (gzip level 1: tens of GB, Visual Studio included). |

## Vagrant: the tests that change the machine

The tests tagged `System` (registry, power plan, Defender, Start menu pins, scheduled tasks) only run on a machine thrown away afterwards: a GitHub Actions runner, or a copy of this VM. The [`Vagrantfile`](Vagrantfile) starts such copies from the box made by Packer, already set up by `install.cmd` and the bootstrap: a linked clone (a differencing disk on the box's), ready in a few minutes.

`.\scripts\Invoke-VmTest.ps1 -SkipBuild` runs them in a new copy, then destroys it when they pass. By hand, in a console run as administrator (Vagrant drives Hyper-V), from this folder:

```powershell
vagrant up              # adds the box if missing, starts a copy, runs the tests
vagrant provision       # the tests again, with the current files
vagrant destroy -f      # throws the copy away
```

At `vagrant up` and `vagrant provision`:

1. [`New-RepositoryArchive.ps1`](New-RepositoryArchive.ps1) zips the working copy, on the host: the files git knows of or would add, changes not committed included, so that a branch is tested before it is merged.
2. Vagrant sends the zip over WinRM, then runs [`provision/Invoke-RepositoryTests.ps1`](provision/Invoke-RepositoryTests.ps1) as administrator: it unzips the repository to `C:\SErardLab.PoSh-tests`, runs [`provision/Test-Installation.ps1`](provision/Test-Installation.ps1), which checks that the bootstrap finished and installed every winget package of `Install-WingetApps.ps1` and every VS Code extension of `data\`, that Git is configured, the GitHub CLI signed in and the repositories of `Clone-Repositories.ps1` cloned (the lists of the working copy: a package added on a branch shows as missing until the box is built again), then sets `SERARDLAB_DISPOSABLE_MACHINE=1` (which lets the `System` tests run) and runs `test\Invoke-Tests.ps1 -Include System`.
3. Vagrant fails when a check or a test fails.

Other tags, comma-separated: `$env:SERARDLAB_TEST_TAGS = 'System,Network'; vagrant provision`.

After a new `packer build`, replace the box (and destroy the copies made from the old one first):

```powershell
vagrant destroy -f
vagrant box add serardlab/tiny11 box\tiny11-serardlab.box --force
```

The copy uses the account `packer` and WinRM of the test ISO, on the Default Switch; it has no shared folder (Vagrant would ask for the host's credentials for SMB). It is named `tiny11-vagrant` in Hyper-V.

## What the test VM changes compared with a real machine

`New-Tiny11TestIso.ps1` keeps every setting of `iso\tiny11-install.iso` (tiny11's answer file, `install.cmd`, PowerShell 7, the first sign-in command), and only adds what a person does by hand on a real machine:

- the Setup language, the partitioning of the whole disk, the edition and its generic installation key (it does not activate Windows), the license;
- the local administrator account `packer`, created by SID (whatever the Windows language), with automatic sign-in for the reboots;
- UAC without prompt for administrators: on a real machine you accept the prompt of `install.cmd` (`-KeepUacPrompt` keeps it: you then answer it in the VM console);
- WinRM over unencrypted HTTP with basic authentication, for Packer.

These additions make the VM insecure: keep it on the Default Switch, and do not reuse the ISO for a real machine.

The setup comes from `main` on GitHub, as on a real machine: to test a branch, merge it first, or start its bootstrap by hand in the VM (see [Variants](../../../README.md#variants)).

## Hyper-V, WSL and VirtualBox

Hyper-V, WSL2 and Windows' virtualization-based security share the same hypervisor: enabling Hyper-V changes nothing for WSL2. VirtualBox still works, but on top of Hyper-V (green turtle icon in the VM window), more slowly; it needs the "Windows Hypervisor Platform" feature.
