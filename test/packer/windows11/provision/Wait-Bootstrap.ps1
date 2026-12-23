# Run by Packer in the VM, over WinRM, under Windows PowerShell 5.1. Waits for the
# setup that the first sign-in started (install.cmd, then the bootstrap) to finish,
# then reports what it left on the machine.
#
# The bootstrap reboots the VM for Windows updates: the WinRM connection then drops,
# this script fails, and Packer runs it again (max_retries) once the VM is back. The
# time the wait started is kept on the VM, so that -StartTimeoutMinutes is not reset
# by each retry.
#
# Done means: the bootstrap has started (its copy in %ProgramData%\SErardLab.PoSh is
# there), no bootstrap process is running, and the scheduled task that resumes it after
# a reboot is gone; twice in a row, -PollSeconds apart.
#
# Step 11 (GitHub CLI) waits for a code to be entered at https://github.com/login/device:
# enter it from the VM console (Hyper-V Manager, Connect), or the wait lasts until the
# Packer timeout.

param(
    [int]$StartTimeoutMinutes = 30,
    [int]$PollSeconds = 30
)

$ErrorActionPreference = 'Stop'
$installDir = Join-Path $env:ProgramData 'SErardLab.PoSh'
$pwshExe    = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
$stateFile  = Join-Path $env:SystemRoot 'Temp\packer-wait-bootstrap.txt'

function Get-BootstrapProcess {
    @(Get-CimInstance Win32_Process -Filter "Name = 'pwsh.exe' OR Name = 'powershell.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match 'bootstrap\.ps1' })
}

function Get-ResumeTask {
    Get-ScheduledTask -TaskPath '\SErardLab.PoSh\' -ErrorAction SilentlyContinue
}

if (Test-Path -LiteralPath $stateFile) {
    $start = [datetime]::Parse((Get-Content -LiteralPath $stateFile -Raw).Trim(), [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::RoundtripKind)
}
else {
    $start = Get-Date
    Set-Content -LiteralPath $stateFile -Value $start.ToString('o')
}

$quiet   = 0
$last    = ''
while ($true) {
    $started   = Test-Path -LiteralPath $installDir
    $processes = Get-BootstrapProcess
    $task      = Get-ResumeTask
    $passes    = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\SErardLab.PoSh' -ErrorAction SilentlyContinue)

    $status = "started=$started processes=$($processes.Count) resume-task=$([bool]$task)"
    if ($passes) {
        $values = $passes.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { "$($_.Name)=$($_.Value)" }
        if ($values) { $status += " ($($values -join ', '))" }
    }
    if ($status -ne $last) {
        Write-Host "$((Get-Date).ToString('HH:mm:ss')) $status"
        $last = $status
    }

    if (-not $started -and $processes.Count -eq 0) {
        $waited = ((Get-Date) - $start).TotalMinutes
        if ($waited -gt $StartTimeoutMinutes) {
            throw "The setup has not started after $StartTimeoutMinutes minutes: install.cmd did not run at the first sign-in (see Test-Tiny11Unattend.ps1)."
        }
        $quiet = 0
    }
    elseif ($started -and $processes.Count -eq 0 -and -not $task) {
        $quiet++
        if ($quiet -ge 2) { break }
    }
    else {
        $quiet = 0
    }
    Start-Sleep -Seconds $PollSeconds
}

$minutes = [math]::Round(((Get-Date) - $start).TotalMinutes)
Write-Host ''
Write-Host "The setup has finished, after about $minutes minutes. What it left:"

function Write-Result([string]$Name, [string]$Value) { Write-Host ("  {0,-28} {1}" -f $Name, $Value) }

$pwshVersion = 'absent'
if (Test-Path -LiteralPath $pwshExe) { $pwshVersion = (& $pwshExe -NoProfile -Command '$PSVersionTable.PSVersion.ToString()') }
Write-Result 'PowerShell 7:' $pwshVersion
$longPaths = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem').LongPathsEnabled
Write-Result 'Long paths:' $longPaths
Write-Result 'Power plan:' ((& powercfg.exe /getactivescheme) -join ' ')
$hibernate = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -ErrorAction SilentlyContinue).HibernateEnabled
Write-Result 'Hibernation:' $hibernate

$winget = Get-ChildItem -Path "$env:ProgramFiles\WindowsApps\Microsoft.DesktopAppInstaller_*\winget.exe" -ErrorAction SilentlyContinue |
    Sort-Object FullName | Select-Object -Last 1
Write-Result 'winget:' $(if ($winget) { $winget.FullName } else { 'absent' })

$uninstall = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
             'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
$apps = @(Get-ItemProperty -Path $uninstall -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -and -not $_.SystemComponent } | Select-Object -ExpandProperty DisplayName -Unique | Sort-Object)
Write-Result 'Installed programs:' $apps.Count
$apps | ForEach-Object { Write-Host "    $_" }

$code = 'C:\code'
$repos = @()
if (Test-Path -LiteralPath $code) { $repos = @(Get-ChildItem -LiteralPath $code -Directory | Select-Object -ExpandProperty Name) }
Write-Result 'Repositories in C:\code:' $(if ($repos) { $repos -join ', ' } else { 'none' })

Remove-Item -LiteralPath $stateFile -ErrorAction SilentlyContinue
