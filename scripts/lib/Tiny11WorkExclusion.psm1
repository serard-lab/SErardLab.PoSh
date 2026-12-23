# Temporary exclusions of the working folder of Update-Tiny11Iso.ps1 (iso\work): while
# tiny11maker.ps1 runs, it holds a mounted Windows image, hundreds of thousands of files
# that Microsoft Defender would scan and VS Code would watch, one by one.
#
#   $state = Add-Tiny11WorkExclusion -Path <iso\work> -SettingsPath <.vscode\settings.json>
#   ...
#   Remove-Tiny11WorkExclusion $state
#
# Only what Add-Tiny11WorkExclusion added is removed: an exclusion already there (a
# Defender exclusion of the folder or of a parent, such as C:\code; the same VS Code
# pattern) is left alone. Works with Windows PowerShell 5.1 and PowerShell 7.

$script:WatcherPattern = '**/iso/work/**'

# --- Microsoft Defender -------------------------------------------------------------
function Test-Tiny11DefenderAvailable {
    if (-not (Get-Command Add-MpPreference -ErrorAction SilentlyContinue)) { return $false }
    try { return [bool](Get-MpComputerStatus -ErrorAction Stop).AntivirusEnabled }
    catch { return $false }
}

# True when Path, or one of its parents, is already a Defender exclusion
function Test-Tiny11DefenderExcluded([string]$Path) {
    $target = $Path.TrimEnd('\') + '\'
    foreach ($exclusion in @((Get-MpPreference -ErrorAction Stop).ExclusionPath)) {
        if (-not $exclusion) { continue }
        $prefix = ([string]$exclusion).TrimEnd('\') + '\'
        if ($target.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# --- VS Code ------------------------------------------------------------------------
function Get-Tiny11Text([string]$Path) {
    return [IO.File]::ReadAllText($Path)
}

function Set-Tiny11Text([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false))
}

# Adds "**/iso/work/**": true to files.watcherExclude of the settings file. Returns
# Created (new file), Inserted (with the exact text inserted), or None (already there).
function Add-Tiny11WatcherExclude([string]$SettingsPath) {
    $entry = "`"$script:WatcherPattern`": true"
    if (-not (Test-Path -LiteralPath $SettingsPath)) {
        $folder = Split-Path -Parent $SettingsPath
        $folderCreated = -not (Test-Path -LiteralPath $folder)
        if ($folderCreated) { New-Item -ItemType Directory -Path $folder | Out-Null }
        $text = "{`n    `"files.watcherExclude`": {`n        $entry`n    }`n}`n"
        Set-Tiny11Text $SettingsPath $text
        return [pscustomobject]@{ Kind = 'Created'; Text = $text; Inserted = $null; FolderCreated = $folderCreated }
    }

    $text = Get-Tiny11Text $SettingsPath
    if ($text.Contains("`"$script:WatcherPattern`"")) {
        return [pscustomobject]@{ Kind = 'None'; Text = $null; Inserted = $null; FolderCreated = $false }
    }
    $newLine = "`n"
    if ($text.Contains("`r`n")) { $newLine = "`r`n" }

    # Inside files.watcherExclude when it exists, or else at the top of the settings; a
    # comma only when something follows in the same object
    $match = [regex]::Match($text, '"files\.watcherExclude"\s*:\s*\{')
    if ($match.Success) {
        $inserted = "$newLine        $entry"
    }
    else {
        $match = [regex]::Match($text, '\{')
        if (-not $match.Success) { throw "$SettingsPath does not hold a JSON object." }
        $inserted = "$newLine    `"files.watcherExclude`": { $entry }"
    }
    $at = $match.Index + $match.Length
    if ($text.Substring($at).TrimStart() -notmatch '^\}') { $inserted += ',' }
    Set-Tiny11Text $SettingsPath ($text.Substring(0, $at) + $inserted + $text.Substring($at))
    return [pscustomobject]@{ Kind = 'Inserted'; Text = $null; Inserted = $inserted; FolderCreated = $false }
}

function Remove-Tiny11WatcherExclude([string]$SettingsPath, $State) {
    if (-not $State -or $State.Kind -eq 'None' -or -not (Test-Path -LiteralPath $SettingsPath)) { return }
    $text = Get-Tiny11Text $SettingsPath
    if ($State.Kind -eq 'Created' -and $text -eq $State.Text) {
        Remove-Item -LiteralPath $SettingsPath -Force
        $folder = Split-Path -Parent $SettingsPath
        if ($State.FolderCreated -and @(Get-ChildItem -LiteralPath $folder -Force).Count -eq 0) {
            Remove-Item -LiteralPath $folder -Force
        }
        return
    }
    # Changed meanwhile: only the line of the pattern goes away
    $remove = $State.Inserted
    if ($State.Kind -eq 'Created' -or -not $text.Contains($remove)) {
        $remove = [regex]::Match($text, "\r?\n[ \t]*`"$([regex]::Escape($script:WatcherPattern))`"\s*:\s*true,?").Value
    }
    if ($remove -and $text.Contains($remove)) {
        $index = $text.IndexOf($remove)
        Set-Tiny11Text $SettingsPath ($text.Remove($index, $remove.Length))
    }
    else {
        Write-Warning "Could not remove `"$script:WatcherPattern`" from $SettingsPath`: remove it by hand."
    }
}

# --- Both ---------------------------------------------------------------------------
function Add-Tiny11WorkExclusion {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$SettingsPath
    )
    $state = [pscustomobject]@{ Path = $Path; SettingsPath = $SettingsPath; DefenderAdded = $false; Watcher = $null }

    if (-not (Test-Tiny11DefenderAvailable)) {
        Write-Host '[=] Microsoft Defender Antivirus is not active: no exclusion to add.'
    }
    elseif (Test-Tiny11DefenderExcluded $Path) {
        Write-Host "[=] $Path is already excluded from Microsoft Defender."
    }
    else {
        Add-MpPreference -ExclusionPath $Path -ErrorAction Stop
        $state.DefenderAdded = $true
        Write-Host "[+] $Path excluded from Microsoft Defender until the end."
    }

    $state.Watcher = Add-Tiny11WatcherExclude $SettingsPath
    if ($state.Watcher.Kind -eq 'None') { Write-Host "[=] VS Code already ignores $script:WatcherPattern." }
    else { Write-Host "[+] VS Code ignores $script:WatcherPattern until the end ($SettingsPath)." }
    return $state
}

# Never throws: it runs in a finally block, after a failure as well
function Remove-Tiny11WorkExclusion {
    param($State)
    if (-not $State) { return }
    if ($State.DefenderAdded) {
        try {
            Remove-MpPreference -ExclusionPath $State.Path -ErrorAction Stop
            Write-Host "[-] $($State.Path) no longer excluded from Microsoft Defender."
        }
        catch { Write-Warning "Could not remove the Defender exclusion of $($State.Path): $($_.Exception.Message). Remove it with: Remove-MpPreference -ExclusionPath '$($State.Path)'" }
    }
    try {
        Remove-Tiny11WatcherExclude $State.SettingsPath $State.Watcher
        if ($State.Watcher -and $State.Watcher.Kind -ne 'None') { Write-Host "[-] VS Code watches $script:WatcherPattern again." }
    }
    catch { Write-Warning "Could not restore $($State.SettingsPath): $($_.Exception.Message)" }
}

Export-ModuleMember -Function Add-Tiny11WorkExclusion, Remove-Tiny11WorkExclusion
