<#
.SYNOPSIS
    Copies the Windows Setup logs from the disk of the Packer test VM, to see why the
    installation failed.

.DESCRIPTION
    Packer keeps the VM on error (scripts\Invoke-VmTest.ps1 -OnError abort, the default,
    or packer build -on-error=abort). This script turns it off, mounts its disks read-only,
    copies the folders where Windows Setup writes its logs, then shows the errors:

      Windows\Panther                   setupact.log, setuperr.log: from the first
                                        reboot (specialize, OOBE), unattend.xml used;
                                        UnattendGC: the first sign-in commands
      $WINDOWS.~BT\Sources\Panther      the copy of Windows to the disk (WinPE)
      Windows\System32\Sysprep\Panther  the specialize pass, when it failed there

    An error shown by Windows Setup before the first reboot (language, disk, edition,
    "Windows could not parse or process the unattend answer file") may leave nothing on
    the disk: its logs are in the VM's memory, lost when it is turned off. Read them in
    the VM console first (Hyper-V Manager, Connect): Shift+F10 opens a command prompt,
    then notepad X:\Windows\Panther\setuperr.log (and setupact.log). That is why a
    running VM is only turned off with -Force.

    Run it as administrator. Works with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER VmName
    The VM. Default: tiny11-serardlab, the VM of windows11.pkr.hcl.

.PARAMETER Destination
    Where the logs go. Default: logs\setup-<date> in this folder.

.PARAMETER Force
    Turns the VM off when it is running.

.EXAMPLE
    .\test\packer\windows11\Get-VmSetupLog.ps1 -Force
#>
[CmdletBinding()]
param(
    [string]$VmName = 'tiny11-serardlab',
    [string]$Destination,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
if (-not $Destination) { $Destination = Join-Path $PSScriptRoot ('logs\setup-{0:yyyyMMdd-HHmmss}' -f (Get-Date)) }

# Folders of Windows Setup logs, from the root of a volume
$sources = @('Windows\Panther', '$WINDOWS.~BT\Sources\Panther', 'Windows\System32\Sysprep\Panther')

$vm = Get-VM -Name $VmName -ErrorAction SilentlyContinue
if (-not $vm) {
    throw "No VM $VmName in Hyper-V: Packer deleted it (-OnError cleanup?). Build again with scripts\Invoke-VmTest.ps1 (-OnError abort, the default), or run this script as administrator."
}
if ("$($vm.State)" -ne 'Off') {
    if (-not $Force) {
        throw "The VM $VmName is $($vm.State). If Windows Setup shows an error before its first reboot, read its logs in the VM console first (Shift+F10, then notepad X:\Windows\Panther\setuperr.log): they are lost when it is turned off. Then run this script again with -Force to turn it off."
    }
    Write-Host "Turning $VmName off..."
    Stop-VM -Name $VmName -TurnOff -Force
}

$disks = @($vm.HardDrives | ForEach-Object { $_.Path } | Where-Object { $_ })
if ($disks.Count -eq 0) { throw "The VM $VmName has no disk." }
New-Item -ItemType Directory -Path $Destination -Force | Out-Null
$Destination = (Resolve-Path -LiteralPath $Destination).ProviderPath

$copied = 0
foreach ($disk in $disks) {
    Write-Host "Mounting $disk read-only..."
    $mounted = Mount-VHD -Path $disk -ReadOnly -Passthru
    try {
        $partitions = @($mounted | Get-Disk | Get-Partition)
        foreach ($partition in $partitions) {
            if (-not $partition.DriveLetter -or "$($partition.DriveLetter)" -eq [char]0) { continue }
            $root = "$($partition.DriveLetter):\"
            foreach ($source in $sources) {
                $path = Join-Path $root $source
                if (-not (Test-Path -LiteralPath $path)) { continue }
                $target = Join-Path $Destination ("partition$($partition.PartitionNumber)\" + $source)
                New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
                Copy-Item -LiteralPath $path -Destination $target -Recurse -Force -ErrorAction Continue
                Write-Host "[+] $source (partition $($partition.PartitionNumber))"
                $copied++
            }
        }
    }
    finally {
        Dismount-VHD -Path $disk
    }
}

Write-Host ''
if ($copied -eq 0) {
    Write-Host 'No Windows Setup log on the disk: Setup failed before it copied Windows there (WinPE).' -ForegroundColor Yellow
    Write-Host 'Build again, and when the error shows, read X:\Windows\Panther\setuperr.log in the VM console (Shift+F10, notepad).'
    exit 1
}

Write-Host "Logs in $Destination"
# The errors: setuperr.log, and the error lines of setupact.log
foreach ($file in @(Get-ChildItem -LiteralPath $Destination -Recurse -File -Filter 'setuperr.log' | Where-Object { $_.Length -gt 0 })) {
    Write-Host ''
    Write-Host "--- $($file.FullName.Substring($Destination.Length + 1)) ---" -ForegroundColor Cyan
    Get-Content -LiteralPath $file.FullName -Tail 40 | ForEach-Object { Write-Host $_ }
}
foreach ($file in @(Get-ChildItem -LiteralPath $Destination -Recurse -File -Filter 'setupact.log')) {
    $errors = @(Select-String -LiteralPath $file.FullName -Pattern '\bError\b|\bFailed\b|\[0x[0-9a-f]{6,8}\]' | Select-Object -Last 20)
    if ($errors.Count -eq 0) { continue }
    Write-Host ''
    Write-Host "--- $($file.FullName.Substring($Destination.Length + 1)): last errors ---" -ForegroundColor Cyan
    $errors | ForEach-Object { Write-Host $_.Line }
}
