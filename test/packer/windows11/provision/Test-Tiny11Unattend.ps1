# Run by Packer in the VM, over WinRM, under Windows PowerShell 5.1, as soon as the
# first sign-in has enabled WinRM. Checks that Windows was installed from the tiny11
# answer file prepared by Copy-InstallerToUsb.ps1, and shows what tiny11 removed.
# Exits with 1 when a check fails; the tiny11 removals are only reported, since they
# depend on the recipe.

$ErrorActionPreference = 'Stop'
$marker  = 'SErardLab.PoSh setup'   # description of Copy-InstallerToUsb.ps1's command
$failed  = 0

function Write-Check([string]$Name, [bool]$Ok, [string]$Detail) {
    if ($Ok) { Write-Host "[ok]   $Name $Detail" }
    else {
        Write-Host "[FAIL] $Name $Detail"
        $script:failed++
    }
}

function Write-Info([string]$Name, [string]$Detail) {
    Write-Host "[info] $Name $Detail"
}

$os = Get-CimInstance Win32_OperatingSystem
Write-Info 'Windows:' "$($os.Caption) $($os.Version), language $((Get-Culture).Name), UI $((Get-UICulture).Name)"

# Windows Setup keeps the answer file it used in Panther (passwords masked)
$used = Join-Path $env:SystemRoot 'Panther\unattend.xml'
$text = ''
if (Test-Path -LiteralPath $used) { $text = [IO.File]::ReadAllText($used) }
Write-Check 'Answer file used:' ($text -ne '') $used
Write-Check 'First sign-in command of Copy-InstallerToUsb.ps1:' ($text.Contains($marker)) "('$marker' in $used)"

# The install media: install.cmd and PowerShell 7, where the first sign-in command looks
$media = Get-PSDrive -PSProvider FileSystem |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.Root 'install.cmd') } | Select-Object -First 1
Write-Check 'install.cmd on the install media:' ([bool]$media) $(if ($media) { $media.Root } else { 'not found' })
if ($media) {
    $zip = Get-ChildItem -LiteralPath (Join-Path $media.Root 'PowerShell') -Filter 'PowerShell-*-win-x64.zip' -ErrorAction SilentlyContinue |
        Select-Object -First 1
    Write-Check 'PowerShell 7 zip on the install media:' ([bool]$zip) $(if ($zip) { $zip.Name } else { 'not found' })
}

# The account created by the answer file
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal $identity
Write-Check 'Administrator account:' ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) $identity.Name

$uac = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System').ConsentPromptBehaviorAdmin
Write-Info 'UAC ConsentPromptBehaviorAdmin:' "$uac (0: no prompt, install.cmd elevates by itself)"

# tiny11: what the recipe removed or set
Write-Info 'Compact OS:' ((& compact.exe /compactos:query | Where-Object { $_.Trim() }) -join ' ')
Write-Info 'Microsoft Edge:' $(if (Test-Path -LiteralPath "${env:ProgramFiles(x86)}\Microsoft\Edge\Application") { 'present' } else { 'removed' })
Write-Info 'OneDrive setup:' $(if (Test-Path -LiteralPath "$env:SystemRoot\System32\OneDriveSetup.exe") { 'present' } else { 'removed' })
Write-Info 'Windows Defender:' $(if (Get-Service -Name WinDefend -ErrorAction SilentlyContinue) { 'present' } else { 'removed' })
$packages = @(Get-AppxPackage -AllUsers | Select-Object -ExpandProperty Name -Unique)
Write-Info 'Store packages:' "$($packages.Count) ($(($packages | Where-Object { $_ -notlike 'Microsoft.*Framework*' -and $_ -notlike 'Microsoft.VCLibs*' -and $_ -notlike 'Microsoft.NET*' -and $_ -notlike 'Microsoft.UI.Xaml*' } | Sort-Object) -join ', '))"
Write-Info 'winget:' $(if (Get-Command winget.exe -ErrorAction SilentlyContinue) { 'present' } else { 'absent (the bootstrap installs it)' })

if ($failed -gt 0) {
    Write-Host "$failed check(s) failed."
    exit 1
}
