<#
.SYNOPSIS
    Starts GestureSign, AltSnap and Task Manager TMOG as administrator at Windows sign-in.

.DESCRIPTION
    Creates (or removes with -Remove) one scheduled task per application, triggered
    at the current user's sign-in, with the highest privileges. This is the only way
    to start an elevated program at sign-in without a UAC prompt: entries in the Run
    registry key cannot start as administrator.

    Creating these tasks requires administrator rights: the script restarts itself
    as administrator if needed (one UAC prompt, once).

    GestureSign: the script starts the GestureSign.exe daemon directly, not
    GestureSign.ControlPanel.exe (the Start menu shortcut target), which is the one
    that shows the window. The daemon runs in the background, with no window.

    Any entries with the same name in the Run key (HKCU) are removed, to avoid
    starting the applications twice.

.PARAMETER Remove
    Removes the startup tasks instead of creating them.

.EXAMPLE
    .\Register-StartupApps.ps1
    .\Register-StartupApps.ps1 -WhatIf
    .\Register-StartupApps.ps1 -Remove
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Remove
)

$ErrorActionPreference = 'Stop'

# --- Self-elevation (except with -WhatIf, which changes nothing) ---------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
    IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin -and -not $WhatIfPreference) {
    Write-Host 'Administrator rights required: restarting the script as administrator...'
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-File', "`"$PSCommandPath`"")
    if ($Remove) { $argList += '-Remove' }
    Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs -ArgumentList $argList
    return
}

# --- Configuration ------------------------------------------------------------------
$taskPath = '\StartupApps\'
$runKey   = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$userId   = [Security.Principal.WindowsIdentity]::GetCurrent().Name

$apps = [ordered]@{
    # Daemon only: no settings window
    'GestureSign' = @(
        "$env:ProgramFiles\GestureSign\GestureSign.exe"
    )
    'AltSnap'     = @(
        "$env:APPDATA\AltSnap\AltSnap.exe"
        "$env:ProgramFiles\AltSnap\AltSnap.exe"
        "${env:ProgramFiles(x86)}\AltSnap\AltSnap.exe"
    )
    'TMOG'        = @(
        "$env:ProgramFiles\Task Manager TMOG\Task Manager.exe"
    )
}

# Applications started through pwsh: pwsh -Command "& '<path to the exe>'"
$launchViaPwsh = @('GestureSign')

# --- Processing ---------------------------------------------------------------------
foreach ($name in $apps.Keys) {

    # Clean up a Run entry, if any (former, non-elevated method)
    if (Get-ItemProperty -Path $runKey -Name $name -ErrorAction SilentlyContinue) {
        if ($PSCmdlet.ShouldProcess("$runKey\$name", 'Remove the Run entry')) {
            Remove-ItemProperty -Path $runKey -Name $name
            Write-Host "[-] Run entry '$name' removed."
        }
    }

    $existing = Get-ScheduledTask -TaskPath $taskPath -TaskName $name -ErrorAction SilentlyContinue

    if ($Remove) {
        if ($existing) {
            if ($PSCmdlet.ShouldProcess("$taskPath$name", 'Remove the scheduled task')) {
                Unregister-ScheduledTask -TaskPath $taskPath -TaskName $name -Confirm:$false
                Write-Host "[-] $name removed from startup."
            }
        }
        else {
            Write-Host "[ ] $name was not set to start."
        }
        continue
    }

    $exe = $apps[$name] | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
    if (-not $exe) {
        Write-Warning "$name not found (looked in: $($apps[$name] -join ', ')). Skipped."
        continue
    }

    $workDir = Split-Path -Parent $exe
    if ($name -in $launchViaPwsh) {
        $pwsh = (Get-Command pwsh.exe -ErrorAction SilentlyContinue).Source
        if (-not $pwsh) {
            Write-Warning "pwsh.exe not found: $name cannot be started through pwsh. Skipped."
            continue
        }
        $pwshArgs = "-Command `"& '$($exe -replace "'", "''")'`""
        $action   = New-ScheduledTaskAction -Execute $pwsh -Argument $pwshArgs -WorkingDirectory $workDir
        $launch   = "$pwsh $pwshArgs"
    }
    else {
        $action = New-ScheduledTaskAction -Execute $exe -WorkingDirectory $workDir
        $launch = $exe
    }

    $trigger   = New-ScheduledTaskTrigger -AtLogOn -User $userId
    $principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) `
        -MultipleInstances IgnoreNew `
        -Priority 4   # normal priority (scheduled tasks run at low priority by default)

    if ($PSCmdlet.ShouldProcess("$taskPath$name", "Start as administrator at sign-in: $launch")) {
        Register-ScheduledTask -TaskPath $taskPath -TaskName $name `
            -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
            -Description "Starts $name as administrator when $userId signs in." `
            -Force | Out-Null
        Write-Host "[+] $name will start as administrator at sign-in: $launch"
    }
}
