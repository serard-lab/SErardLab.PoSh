<#
.SYNOPSIS
    Pins to the Start menu the applications pinned on the reference machine.

.DESCRIPTION
    Windows 11 keeps the Start menu pins of each user in a file, start2.bin, in the
    package folder of the Start menu (StartMenuExperienceHost). There is no supported
    way to pin an application from a script for an existing user, apart from an MDM
    policy that locks the layout: this script restores that file instead.

    1. Saves the current start2.bin as start2.bin.bak (an existing backup is never
       overwritten), then replaces it with data\start2.bin.
    2. Restarts the Start menu (StartMenuExperienceHost) so that it reads the file.
    3. Checks the pins listed in data\start-pins.json (the same pins, exported with
       Export-StartLayout): an application that is not installed is not shown.

    The pins replace the current ones. Run it once the applications are installed.

    -Export does the opposite: it saves this machine's pins to data\ (start2.bin and
    start-pins.json), to update them in the repository.

    Run by the bootstrap under PowerShell 7; also works with Windows PowerShell 5.1.

.PARAMETER Export
    Saves the current pins to the data folder instead of restoring them.

.PARAMETER DataPath
    Folder holding start2.bin and start-pins.json (the repository's data folder by default).

.EXAMPLE
    .\Set-StartPins.ps1
    .\Set-StartPins.ps1 -WhatIf
    .\Set-StartPins.ps1 -Export
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Export,
    [string]$DataPath
)

$ErrorActionPreference = 'Stop'

# In Windows PowerShell 5.1, $PSScriptRoot is empty in param() default values
if (-not $DataPath) { $DataPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'data' }

$package  = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy'
$state    = Join-Path $package 'LocalState'
$current  = Join-Path $state 'start2.bin'
$saved    = Join-Path $DataPath 'start2.bin'
$pinsJson = Join-Path $DataPath 'start-pins.json'

function Test-SameFile([string]$Path, [string]$Reference) {
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    return [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) -eq
           [Convert]::ToBase64String([IO.File]::ReadAllBytes($Reference))
}

# Is a packaged application (package family name) installed for the current user?
function Test-PackageFamily([string]$Family) {
    $name, $publisherId = $Family -split '_', 2
    $repository = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages'
    return [bool](Get-ChildItem -LiteralPath $repository -ErrorAction SilentlyContinue |
        Where-Object { $_.PSChildName -like "$($name)_*__$publisherId" })
}

if (-not (Test-Path -LiteralPath $package)) {
    Write-Warning 'The Windows 11 Start menu (StartMenuExperienceHost) was not found for this user: pins left alone.'
    return
}

# --- Export -------------------------------------------------------------------------
if ($Export) {
    if (-not (Test-Path -LiteralPath $current)) { throw "No Start menu pins to export: $current not found." }
    if ($PSCmdlet.ShouldProcess($DataPath, 'Save the Start menu pins (start2.bin, start-pins.json)')) {
        if (-not (Test-Path -LiteralPath $DataPath)) { New-Item -ItemType Directory -Path $DataPath | Out-Null }
        Copy-Item -LiteralPath $current -Destination $saved -Force
        $temp = Join-Path ([IO.Path]::GetTempPath()) "start-layout-$PID.json"
        # A Windows PowerShell module, which PowerShell 7 loads without complaint
        if ($PSVersionTable.PSEdition -eq 'Core') { Import-Module StartLayout -SkipEditionCheck }
        try {
            Export-StartLayout -Path $temp
            $json = Get-Content -LiteralPath $temp -Raw | ConvertFrom-Json | ConvertTo-Json -Depth 5
            [IO.File]::WriteAllText($pinsJson, (($json -replace "`r`n", "`n") + "`n"), (New-Object Text.UTF8Encoding $false))
        }
        finally { Remove-Item -LiteralPath $temp -ErrorAction SilentlyContinue }
        Write-Host "[+] Start menu pins saved to $saved and $pinsJson"
    }
    return
}

# --- Restore ------------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $saved)) { throw "Saved Start menu pins not found: $saved" }

if (Test-SameFile $current $saved) {
    Write-Host '[=] The Start menu pins are already the saved ones.'
}
elseif ($PSCmdlet.ShouldProcess($current, 'Replace the Start menu pins')) {
    if (-not (Test-Path -LiteralPath $state)) { New-Item -ItemType Directory -Path $state | Out-Null }
    $backup = "$current.bak"
    if ((Test-Path -LiteralPath $current) -and -not (Test-Path -LiteralPath $backup)) {
        Copy-Item -LiteralPath $current -Destination $backup
        Write-Host "[+] Current pins saved as $backup"
    }
    # The Start menu writes this file when it closes: stop it first. Windows starts it
    # again on its own.
    Get-Process -Name StartMenuExperienceHost -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Milliseconds 500
    Copy-Item -LiteralPath $saved -Destination $current -Force
    Get-Process -Name StartMenuExperienceHost -ErrorAction SilentlyContinue | Stop-Process -Force
    Write-Host '[+] Start menu pins replaced.'
}

# --- Check --------------------------------------------------------------------------
if (Test-Path -LiteralPath $pinsJson) {
    $pins = (Get-Content -LiteralPath $pinsJson -Raw | ConvertFrom-Json).pinnedList
    $missing = foreach ($pin in $pins) {
        if ($pin.PSObject.Properties['desktopAppLink']) {
            $link = [Environment]::ExpandEnvironmentVariables($pin.desktopAppLink)
            if (-not (Test-Path -LiteralPath $link)) { $link }
        }
        elseif ($pin.PSObject.Properties['packagedAppId']) {
            $family = ($pin.packagedAppId -split '!')[0]
            if (-not (Test-PackageFamily $family)) { "$($pin.packagedAppId) (packaged application)" }
        }
    }
    $count = @($pins).Count
    if ($missing) {
        Write-Warning "$(@($missing).Count) of $count pinned application(s) not installed, not shown in the Start menu:"
        $missing | ForEach-Object { Write-Host "  - $_" }
    }
    else {
        Write-Host "[=] The $count pinned applications are installed."
    }
}
