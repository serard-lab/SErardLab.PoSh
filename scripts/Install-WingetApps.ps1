<#
.SYNOPSIS
    Installs the machine's software list with winget, each package at a pinned version.

.DESCRIPTION
    List extracted on 2026-12-20 with `winget export --include-versions`.

    When the installed version was no longer available from the winget source, the
    closest available version is used (see the comments).
    Components that ship with Windows and dependencies that winget installs on its
    own are left out (commented out at the bottom of the list).

    Visual Studio Build Tools 2022 and Visual Studio Community 2026 are installed with
    the components listed in data\visual-studio-*.vsconfig.

    A package that is already installed is skipped, whatever its version: the
    script does not install another version and downgrades nothing. If the installed
    version differs from the pinned one, a warning is shown.

    Run by the bootstrap under PowerShell 7; also works with Windows PowerShell 5.1.

.PARAMETER Id
    Installs only the packages whose identifier matches (wildcards allowed).

.EXAMPLE
    .\Install-WingetApps.ps1
    .\Install-WingetApps.ps1 -WhatIf
    .\Install-WingetApps.ps1 -Id 'Microsoft.DotNet.*'
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string[]]$Id = @('*')
)

$ErrorActionPreference = 'Stop'

$packages = [ordered]@{
    # --- Utilities -------------------------------------------------------------------
    'AltSnap.AltSnap'                        = '1.68'
    'TransposonY.GestureSign'                = '8.1'               # installed: 8.1.0.0
    'NickeManarin.ScreenToGif'               = '2.43.2'            # installed: 2.43.2.0
    'PlummersSoftwareLLC.TMOG'               = '1.0.0.0'           # installed: 1.1.1.0 (not on winget)
    'Bitwarden.Bitwarden'                    = '2026.11.2'
    'PlummersSoftwareLLC.TMOG'               = '1.0.0.0'

    # --- Browser, communication, office ----------------------------------------------
    'Google.Chrome.EXE'                      = '159.0.8154.108'
    'Mozilla.Firefox.fr'                     = '162.0.1'           # not in the export (installed outside winget)
    'OpenWhisperSystems.Signal'              = '8.39.3'
    'Microsoft.Teams'                        = '26304.1207.5384.858'
    'TheDocumentFoundation.LibreOffice'      = '26.8.3.1'

    # --- AI --------------------------------------------------------------------------
    'Anysphere.Cursor'                       = '3.35.11'
    'Anomaly.OpenCode'                       = '2.4.3'
    'Anomaly.OpenCode.Desktop'               = '2.5.1'
    'ElementLabs.Bionic'                     = '1.2.6+2'
    'Ollama.Ollama'                          = '0.40.25'
    'OpenAI.ChatGPT'                         = '26.1215.2850.0'    # installed: 26.1215.5372.0 (not on winget)
    'xAI.GrokBot'                            = '1.12.1'

    # --- Development tools -----------------------------------------------------------
    'Git.Git'                                = '2.56.1'
    'GitHub.cli'                             = '2.106.0'
    'nektos.act'                             = '0.2.98'
    'Microsoft.WindowsTerminal'              = '1.25.3131.0'
    'Microsoft.VisualStudioCode'             = '1.149.0'
    'Microsoft.VisualStudioCode.Insiders'    = '1.149.0'           # installed: 1.151.0 (not on winget)
    'Microsoft.WSL'                          = '3.0.5'             # installed: 3.0.5.0
    'Docker.DockerCLI'                       = '29.10.1'
    'Podman.CLI'                             = '6.2.1'
    'RedHat.Podman-Desktop'                  = '1.31.0'
    'Hashicorp.Packer'                       = '1.16.3'
    'Hashicorp.Vagrant'                      = '2.4.9'
    'Rufus.Rufus'                            = '4.16'
    # --- Languages, SDKs and build ---------------------------------------------------
    'Microsoft.DotNet.SDK.10'                = '10.0.405'
    'Microsoft.DotNet.SDK.11'                = '11.0.101'
    'OpenJS.NodeJS.LTS'                      = '26.15.0'
    'PHP.PHP.8.6'                            = '8.6.0'
    'Rustlang.Rustup'                        = '1.29.3'
    'Kitware.CMake'                          = '4.4.4'             # installed: 4.5.1 (not on winget)
    'Ninja-build.Ninja'                      = '1.13.2'
    'Microsoft.WindowsSDK.10.0.28000'        = '10.0.28000.2957'
    'Microsoft.WebDeploy'                    = '10.0.2001'         # installed: 10.0.9419 (not on winget)

    # --- Visual Studio (with the components of its data\*.vsconfig file) ------------
    'Microsoft.VisualStudio.2022.BuildTools' = '17.14.46'
    'Microsoft.VisualStudio.Community'       = '18.13.0'

    # --- NVIDIA ----------------------------------------------------------------------
    'Nvidia.CUDA'                            = '12.8'
    'Nvidia.PhysX'                           = '9.26.0703'

    # --- Hardware --------------------------------------------------------------------
    'Honor.HonorSuite'                       = '11.0.0.736'        # installed: 11.0.0.738 (not on winget)

    # --- Runtimes --------------------------------------------------------------------
    'Microsoft.VCRedist.2013.x64'            = '12.0.40664.0'
    'Microsoft.VCRedist.2013.x86'            = '12.0.40664.0'
    'Microsoft.VCRedist.2015+.x64'           = '14.52.37029.0'
    'Microsoft.VCRedist.2015+.x86'           = '14.52.37029.0'
    'Microsoft.CLRTypesSQLServer.2019'       = '15.0.2000.5'
    'Microsoft.msodbcsql.17'                 = '17.10.6.1'

    # --- Left out --------------------------------------------------------------------
    # Ship with Windows (updated by Windows or the Store):
    #   Microsoft.AppInstaller            1.30.320.0      (winget itself)
    #   Microsoft.Edge                    159.0.4402.72
    #   Microsoft.OneDrive                26.218.1108.0006
    # Installed first by bootstrap.ps1, at its latest version, from the official zip:
    #   Microsoft.PowerShell              7.7.1.0
    # Dependencies that winget installs automatically with the packages that need them:
    #   Microsoft.UI.Xaml.2.8             8.2511.26001.0
    #   Microsoft.VCLibs.14               14.0.33519.0
    #   Microsoft.VCLibs.Desktop.14       14.0.33728.0
    #   Microsoft.WindowsAppRuntime.1.5   1.5.9
    #   Microsoft.WindowsAppRuntime.1.8   1.8.12
    #   Microsoft.WindowsAppRuntime.2     2.7.2.0
    #   Microsoft.DotNet.Native.Runtime   2.2.28604.0
    # Installed with CUDA (version unknown in the export):
    #   Nvidia.Nsight.Compute
}

# Visual Studio components: installation configurations exported from the Visual Studio
# Installer (More > Export configuration), in the repository's data folder. winget adds
# --custom to its own silent installer arguments.
$dataDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'data'
$vsConfigs = @{
    'Microsoft.VisualStudio.2022.BuildTools' = 'visual-studio-build-tools-2022.vsconfig'
    'Microsoft.VisualStudio.Community'       = 'visual-studio-community-2026.vsconfig'
}

# Installer arguments added by winget --custom, if any
function Get-CustomArgument([string]$PackageId) {
    if (-not $vsConfigs.ContainsKey($PackageId)) { return $null }
    $config = Join-Path $dataDir $vsConfigs[$PackageId]
    if (-not (Test-Path -LiteralPath $config)) { throw "Visual Studio configuration not found: $config" }
    # Quoted only when needed: Windows PowerShell 5.1 does not escape inner quotes
    # when it passes an argument to a native program
    if ($config -match '\s') { return "--config `"$config`"" }
    return "--config $config"
}

# Version comparison that ignores trailing ".0" segments (8.1 = 8.1.0.0)
function Get-NormalizedVersion([string]$Version) {
    $v = $Version.Trim()
    while ($v -match '\.0$') { $v = $v -replace '\.0$', '' }
    return $v
}

if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
    throw 'winget not found. Install "App Installer" from the Microsoft Store.'
}

# --- Packages already installed -----------------------------------------------------
Write-Host 'Looking for installed packages...'
$exportFile = Join-Path ([IO.Path]::GetTempPath()) "winget-installed-$PID.json"
try {
    # Continue: in Windows PowerShell 5.1, Stop would turn any redirected stderr
    # output of winget into a terminating error
    $ErrorActionPreference = 'Continue'
    winget export --output $exportFile --include-versions --source winget `
        --accept-source-agreements --disable-interactivity *> $null
    $ErrorActionPreference = 'Stop'
    $installed = @{}
    if (Test-Path -LiteralPath $exportFile) {
        $export = Get-Content -LiteralPath $exportFile -Raw | ConvertFrom-Json
        foreach ($source in $export.Sources) {
            foreach ($p in $source.Packages) { $installed[$p.PackageIdentifier] = $p.Version }
        }
    }
}
finally {
    Remove-Item -LiteralPath $exportFile -ErrorAction SilentlyContinue -WhatIf:$false
}

# --- Installation -------------------------------------------------------------------
$failed = New-Object System.Collections.Generic.List[string]
$done = 0
$skip = 0

foreach ($packageId in $packages.Keys) {
    if (-not ($Id | Where-Object { $packageId -like $_ })) { continue }

    $version = $packages[$packageId]

    if ($installed.ContainsKey($packageId)) {
        $current = $installed[$packageId]
        if ((Get-NormalizedVersion $current) -ne (Get-NormalizedVersion $version)) {
            Write-Warning "$packageId is already installed at $current (pinned version: $version). Skipped."
        }
        else {
            Write-Host "[=] $packageId $version already installed."
        }
        $skip++
        continue
    }

    $arguments = @('install', '--id', $packageId, '--version', $version, '--exact', '--source', 'winget',
        '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    $custom = Get-CustomArgument $packageId
    $action = 'winget install'
    if ($custom) {
        $arguments += @('--custom', $custom)
        $action += " --custom '$custom'"
    }

    if (-not $PSCmdlet.ShouldProcess("$packageId $version", $action)) { continue }

    Write-Host "[+] Installing $packageId $version..."
    winget @arguments
    $code = $LASTEXITCODE

    if ($code -eq 0) {
        $done++
    }
    elseif ($code -eq -1978335135) {
        # 0x8A150061: package already installed
        Write-Host "[=] $packageId already installed."
        $skip++
    }
    else {
        $hex = '0x{0:X8}' -f $code
        Write-Warning "Failed to install $packageId $version (code $hex)."
        $failed.Add("$packageId $version ($hex)")
    }
}

# --- Summary ------------------------------------------------------------------------
Write-Host ''
Write-Host "Installed: $done   Already present: $skip   Failed: $($failed.Count)"
if ($failed.Count -gt 0) {
    $failed | ForEach-Object { Write-Host "  - $_" }
    exit 1
}
