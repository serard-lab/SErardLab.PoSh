<#
.SYNOPSIS
    Installs all available Windows updates, rebooting as many times as needed.

.DESCRIPTION
    Uses the Windows Update API built into Windows (no module to install).

    Each pass searches for, downloads and installs updates.
    When a reboot is needed, the script:
      1. creates the scheduled task \SErardLab.PoSh\Resume-WindowsUpdate, which runs
         -ResumeScript as administrator at the current user's next sign-in;
      2. reboots the machine after -RebootDelay seconds (cancel with `shutdown /a`);
      3. exits with code 3010.
    When Windows is up to date, the task is deleted and the script exits with code 0.

    Exit codes:
      0     Windows is up to date.
      1     Error, or updates failed and a reboot would not help.
      3010  Reboot scheduled; work resumes at the next sign-in.

    Run by the bootstrap under PowerShell 7; also works with Windows PowerShell 5.1.
    The resume task uses the same PowerShell as the one running this script.

.PARAMETER ResumeScript
    Script run at sign-in after each reboot. Defaults to this script itself.
    bootstrap.ps1 passes its own path, to resume the whole setup once Windows is
    up to date.

.PARAMETER IncludeOptional
    Also installs optional updates (optional drivers in particular). By default,
    like Windows Update, only important and recommended updates are installed.

.PARAMETER MaxPasses
    Maximum number of passes (search + install), reboots included. Guards against
    an update that keeps failing.

.PARAMETER RebootDelay
    Delay in seconds before each reboot.

.EXAMPLE
    .\Update-Windows.ps1
#>
[CmdletBinding()]
param(
    [string]$ResumeScript,
    [switch]$IncludeOptional,
    [int]$MaxPasses = 10,
    [int]$RebootDelay = 30
)

$ErrorActionPreference = 'Stop'

# In Windows PowerShell 5.1, $PSCommandPath is empty in param() default values
if (-not $ResumeScript) { $ResumeScript = $PSCommandPath }

$taskPath  = '\SErardLab.PoSh\'
$taskName  = 'Resume-WindowsUpdate'
$stateKey  = 'HKLM:\SOFTWARE\SErardLab.PoSh'
$stateName = 'WindowsUpdatePass'

# --- State: pass count, kept across reboots -----------------------------------------
function Get-PassCount {
    $value = (Get-ItemProperty -Path $stateKey -Name $stateName -ErrorAction SilentlyContinue).$stateName
    if ($value) { return [int]$value }
    return 0
}

function Set-PassCount([int]$Count) {
    if (-not (Test-Path -LiteralPath $stateKey)) { New-Item -Path $stateKey | Out-Null }
    Set-ItemProperty -Path $stateKey -Name $stateName -Value $Count -Type DWord
}

# Deletes the resume task and resets the pass count
function Clear-UpdateState {
    if (Get-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskPath $taskPath -TaskName $taskName -Confirm:$false
    }
    Remove-ItemProperty -Path $stateKey -Name $stateName -ErrorAction SilentlyContinue
}

# --- Reboot, resuming at sign-in ----------------------------------------------------
function Restart-ForUpdates {
    $userId = [Security.Principal.WindowsIdentity]::GetCurrent().Name

    $arguments = "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$ResumeScript`""
    # When this script resumes itself, it keeps its options
    if ($ResumeScript -eq $PSCommandPath) {
        $arguments += " -MaxPasses $MaxPasses -RebootDelay $RebootDelay"
        if ($IncludeOptional) { $arguments += ' -IncludeOptional' }
    }

    # Resume with the PowerShell running this script (pwsh when run by the bootstrap)
    $action    = New-ScheduledTaskAction -Execute (Get-Process -Id $PID).Path `
        -Argument $arguments `
        -WorkingDirectory (Split-Path -Parent $ResumeScript)
    $trigger   = New-ScheduledTaskTrigger -AtLogOn -User $userId
    $principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -Priority 4

    Register-ScheduledTask -TaskPath $taskPath -TaskName $taskName `
        -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
        -Description 'Resumes the setup after a reboot caused by Windows updates. Deleted automatically once Windows is up to date.' `
        -Force | Out-Null

    Write-Host ''
    Write-Host "Rebooting in $RebootDelay s to finish installing updates." -ForegroundColor Yellow
    Write-Host 'After the reboot, sign in: the setup will resume automatically.'
    Write-Host 'To cancel the reboot: shutdown /a'
    shutdown.exe /r /t $RebootDelay /c 'Windows updates: rebooting to continue the setup.'
    exit 3010
}

$resultNames = @{ 0 = 'Not started'; 1 = 'In progress'; 2 = 'Succeeded'; 3 = 'Succeeded with errors'; 4 = 'Failed'; 5 = 'Aborted' }

# --- Prerequisites ------------------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
    IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'Administrator rights required: run this script from a console opened as administrator.'
}
if (-not $ResumeScript -or -not (Test-Path -LiteralPath $ResumeScript)) {
    throw "Resume script not found: '$ResumeScript'."
}

# --- Updates ------------------------------------------------------------------------
try {
    $session = New-Object -ComObject Microsoft.Update.Session
    $session.ClientApplicationID = 'SErardLab.PoSh'

    while ($true) {
        $pass = (Get-PassCount) + 1
        Set-PassCount $pass
        Write-Host ''
        Write-Host "--- Pass $pass / $MaxPasses ---" -ForegroundColor Cyan

        if ($pass -gt $MaxPasses) {
            Write-Warning "Maximum number of passes reached ($MaxPasses): stopping updates."
            Clear-UpdateState
            exit 1
        }

        if ((New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired) {
            Write-Host 'A reboot is already pending.'
            Restart-ForUpdates
        }

        # Search; the network may not be ready right after sign-in
        Write-Host 'Searching for updates (may take several minutes)...'
        $searcher = $session.CreateUpdateSearcher()
        $result = $null
        for ($try = 1; $try -le 3; $try++) {
            try {
                $result = $searcher.Search('IsInstalled=0 and IsHidden=0')
                break
            }
            catch {
                if ($try -eq 3) { throw }
                Write-Warning "Search failed ($($_.Exception.Message)). Retrying in 30 s..."
                Start-Sleep -Seconds 30
            }
        }

        $updates = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($update in $result.Updates) {
            # Like Windows Update: only important and recommended updates
            if (-not $update.AutoSelectOnWebSites -and -not $IncludeOptional) {
                Write-Host "  [skipped, optional] $($update.Title)"
                continue
            }
            # Software waiting for user input would block an unattended setup.
            # Drivers (Type 2) are nearly all flagged this way but install without asking anything.
            if ($update.Type -eq 1 -and $update.InstallationBehavior.CanRequestUserInput) {
                Write-Host "  [skipped, interactive] $($update.Title)"
                continue
            }
            if (-not $update.EulaAccepted) { $update.AcceptEula() }
            [void]$updates.Add($update)
        }

        if ($updates.Count -eq 0) {
            Write-Host 'Windows is up to date.' -ForegroundColor Green
            Clear-UpdateState
            exit 0
        }

        Write-Host "$($updates.Count) update(s) to install:"
        foreach ($update in $updates) { Write-Host "  - $($update.Title)" }

        Write-Host 'Downloading...'
        $downloader = $session.CreateUpdateDownloader()
        $downloader.Updates = $updates
        [void]$downloader.Download()

        $toInstall = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($update in $updates) {
            if ($update.IsDownloaded) { [void]$toInstall.Add($update) }
            else { Write-Warning "Not downloaded: $($update.Title)" }
        }
        if ($toInstall.Count -eq 0) {
            Write-Warning 'No update could be downloaded.'
            Clear-UpdateState
            exit 1
        }

        Write-Host 'Installing...'
        $installer = $session.CreateUpdateInstaller()
        $installer.ForceQuiet = $true
        $installer.Updates = $toInstall
        $install = $installer.Install()

        $succeeded = 0
        for ($i = 0; $i -lt $toInstall.Count; $i++) {
            $code = $install.GetUpdateResult($i).ResultCode
            if ($code -eq 2 -or $code -eq 3) { $succeeded++ }
            Write-Host ("  [{0}] {1}" -f $resultNames[[int]$code], $toInstall.Item($i).Title)
        }

        if ($install.RebootRequired -or (New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired) {
            Restart-ForUpdates
        }

        # Nothing succeeded and no reboot pending: another pass would change nothing
        if ($succeeded -eq 0) {
            Write-Warning 'No update could be installed.'
            Clear-UpdateState
            exit 1
        }
        # Otherwise, run another pass: more updates may show up after these ones
    }
}
catch {
    Write-Warning "Error while updating Windows: $($_.Exception.Message)"
    Clear-UpdateState
    exit 1
}
