<#
.SYNOPSIS
    Checks, in the VM, that the bootstrap installed everything the repository lists.

.DESCRIPTION
    Run in the Vagrant copy of the test VM by Invoke-RepositoryTests.ps1, before the
    tests. The lists come from the working copy sent to the VM, so a package added on a
    branch and not yet in the box shows as missing:

      - PowerShell 7, and the bootstrap finished (no resume task, no bootstrap running);
      - each winget package of scripts\Install-WingetApps.ps1;
      - each VS Code and VS Code Insiders extension of data\vscode-*extensions.txt;
      - Git configured (user.name), the GitHub CLI signed in;
      - the repositories of scripts\Clone-Repositories.ps1 cloned into C:\code.

    Prints one [+] or [-] line per check; exits with 1 when one fails.

.PARAMETER RepositoryPath
    The repository the lists are read from. Default: the root of this repository.

.PARAMETER CodeRoot
    Where Clone-Repositories.ps1 clones. Default: C:\code.
#>
param(
    [string]$RepositoryPath,
    [string]$CodeRoot = 'C:\code'
)

$ErrorActionPreference = 'Stop'
if (-not $RepositoryPath) { $RepositoryPath = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..\..')).ProviderPath }

# --- The lists of the repository ----------------------------------------------------

# The keys of the $packages table of Install-WingetApps.ps1, read without running it
function Get-WingetPackageId([string]$ScriptPath) {
    $ast = [Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$null)
    $assignment = $ast.Find({
            param($node)
            $node -is [Management.Automation.Language.AssignmentStatementAst] -and
            $node.Left.Extent.Text -eq '$packages'
        }, $true)
    if (-not $assignment) { throw "No `$packages table in $ScriptPath." }
    $table = $assignment.Right.Find({ param($node) $node -is [Management.Automation.Language.HashtableAst] }, $true)
    return @($table.KeyValuePairs | ForEach-Object { $_.Item1.SafeGetValue() })
}

# The default value of a parameter of a script, read without running it
function Get-ScriptDefault([string]$ScriptPath, [string]$Name) {
    $ast = [Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$null)
    $parameter = $ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq $Name }
    if (-not $parameter) { throw "No -$Name in $ScriptPath." }
    return @(& ([scriptblock]::Create($parameter.DefaultValue.Extent.Text)))
}

# The extension identifiers of a list (<publisher>.<name>@<version>), in lower case
function Get-ExtensionId([string]$ListPath) {
    return @(Get-Content -LiteralPath $ListPath | ForEach-Object { $_.Trim() } |
        Where-Object { $_ -and -not $_.StartsWith('#') } |
        ForEach-Object { ($_ -split '@', 2)[0].ToLowerInvariant() })
}

# --- What is on the machine ---------------------------------------------------------

# Runs a command line, its stderr included, without stopping on it (Windows
# PowerShell 5.1 turns stderr into errors under Stop)
function Invoke-Native([string]$Exe) {
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $Exe @args 2>&1 | ForEach-Object { "$_" } }
    finally { $ErrorActionPreference = $saved }
}

function Find-Winget {
    $command = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    # Not in the PATH of a WinRM session: the App Installer's own folder
    return Get-ChildItem -Path "$env:ProgramFiles\WindowsApps\Microsoft.DesktopAppInstaller_*\winget.exe" -ErrorAction SilentlyContinue |
        Sort-Object FullName | Select-Object -Last 1 -ExpandProperty FullName
}

# The identifiers winget knows as installed: its export, then winget list for the ones
# it leaves out
function Get-MissingWingetPackage([string]$Winget, [string[]]$Wanted) {
    $file = Join-Path ([IO.Path]::GetTempPath()) "winget-check-$PID.json"
    $installed = @{}
    try {
        Invoke-Native $Winget export --output $file --source winget --accept-source-agreements --disable-interactivity | Out-Null
        if (Test-Path -LiteralPath $file) {
            foreach ($source in (Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).Sources) {
                foreach ($package in $source.Packages) { $installed[$package.PackageIdentifier] = $true }
            }
        }
    }
    finally {
        Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue
    }
    return @($Wanted | Where-Object {
            if ($installed.ContainsKey($_)) { return $false }
            Invoke-Native $Winget list --id $_ --exact --accept-source-agreements --disable-interactivity | Out-Null
            return ($LASTEXITCODE -ne 0)
        })
}

function Find-CodeCli([string]$Command, [string]$Folder) {
    $found = Get-Command "$Command.cmd" -ErrorAction SilentlyContinue
    if ($found) { return $found.Source }
    return @(
        (Join-Path $env:LOCALAPPDATA "Programs\$Folder\bin\$Command.cmd")
        (Join-Path $env:ProgramFiles "$Folder\bin\$Command.cmd")
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}

# --- Checks -------------------------------------------------------------------------
$failed = 0
function Write-Check([bool]$Ok, [string]$Text, [string[]]$Detail) {
    if ($Ok) {
        Write-Host "[+] $Text" -ForegroundColor Green
    }
    else {
        Write-Host "[-] $Text" -ForegroundColor Red
        $Detail | Where-Object { $_ } | ForEach-Object { Write-Host "      $_" }
        $script:failed++
    }
}

$pwshExe = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
Write-Check (Test-Path -LiteralPath $pwshExe) "PowerShell 7 ($pwshExe)"

$running = @(Get-CimInstance Win32_Process -Filter "Name = 'pwsh.exe' OR Name = 'powershell.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match 'bootstrap\.ps1' })
$resume = Get-ScheduledTask -TaskPath '\SErardLab.PoSh\' -ErrorAction SilentlyContinue
$copied = Test-Path -LiteralPath (Join-Path $env:ProgramData 'SErardLab.PoSh')
Write-Check ($copied -and $running.Count -eq 0 -and -not $resume) 'The bootstrap ran and finished' @(
    $(if (-not $copied) { "No $env:ProgramData\SErardLab.PoSh: install.cmd did not start it." })
    $(if ($running.Count) { 'A bootstrap is still running.' })
    $(if ($resume) { 'Its resume task is still there: it stopped before the end.' }))

$wanted = Get-WingetPackageId (Join-Path $RepositoryPath 'scripts\Install-WingetApps.ps1')
$winget = Find-Winget
if (-not $winget) {
    Write-Check $false "winget packages ($($wanted.Count))" @('winget not found.')
}
else {
    $missing = Get-MissingWingetPackage $winget $wanted
    Write-Check ($missing.Count -eq 0) "winget packages: $($wanted.Count - $missing.Count) of $($wanted.Count) installed" ($missing | ForEach-Object { "missing: $_" })
}

foreach ($edition in @(
        @{ Name = 'VS Code'; Command = 'code'; Folder = 'Microsoft VS Code'; List = 'vscode-extensions.txt' }
        @{ Name = 'VS Code Insiders'; Command = 'code-insiders'; Folder = 'Microsoft VS Code Insiders'; List = 'vscode-insiders-extensions.txt' })) {
    $wantedExtensions = Get-ExtensionId (Join-Path $RepositoryPath "data\$($edition.List)")
    $cli = Find-CodeCli $edition.Command $edition.Folder
    if (-not $cli) {
        Write-Check $false "$($edition.Name) extensions ($($wantedExtensions.Count))" @("$($edition.Name) not found.")
        continue
    }
    $installedExtensions = @(Invoke-Native $cli --list-extensions | ForEach-Object { $_.Trim().ToLowerInvariant() })
    $missing = @($wantedExtensions | Where-Object { $installedExtensions -notcontains $_ })
    Write-Check ($missing.Count -eq 0) "$($edition.Name) extensions: $($wantedExtensions.Count - $missing.Count) of $($wantedExtensions.Count) installed" ($missing | ForEach-Object { "missing: $_" })
}

$git = Get-Command git.exe -ErrorAction SilentlyContinue
$gitName = if ($git) { (Invoke-Native $git.Source config --global user.name) -join '' }
Write-Check ([bool]$gitName) "Git configured (user.name: $gitName)" @($(if (-not $git) { 'git not found.' }))

$gh = Get-Command gh.exe -ErrorAction SilentlyContinue
$ghOk = $false
if ($gh) {
    Invoke-Native $gh.Source auth status | Out-Null
    $ghOk = ($LASTEXITCODE -eq 0)
}
Write-Check $ghOk 'GitHub CLI signed in' @($(if (-not $gh) { 'gh not found.' } else { 'gh auth status failed: was the code of step 11 entered?' }))

$repositories = Get-ScriptDefault (Join-Path $RepositoryPath 'scripts\Clone-Repositories.ps1') 'Repositories'
$notCloned = @($repositories | Where-Object { -not (Test-Path -LiteralPath (Join-Path $CodeRoot "$_\.git")) })
Write-Check ($notCloned.Count -eq 0) "Repositories in ${CodeRoot}: $($repositories.Count - $notCloned.Count) of $($repositories.Count) cloned" ($notCloned | ForEach-Object { "missing: $_" })

Write-Host ''
if ($failed) {
    Write-Host "$failed check(s) failed: the installation is incomplete." -ForegroundColor Red
    exit 1
}
Write-Host 'Everything is installed.' -ForegroundColor Green
