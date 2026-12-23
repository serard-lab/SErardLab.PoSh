<#
.SYNOPSIS
    Prepares the Windows install USB drive: copies install.cmd and PowerShell 7, and makes
    setup run install.cmd at first sign-in (autounattend.xml).

.DESCRIPTION
    1. Finds the Windows install USB drive (or uses -Drive).
    2. Copies install.cmd to its root, when it differs from the one already there.
    3. Copies the official zip of the latest PowerShell 7 release to PowerShell\ on the
       drive, with a .sha256 file holding its checksum. install.cmd extracts it into
       %ProgramFiles%\PowerShell\7, so the setup runs under pwsh from the start, without
       downloading it. The zip is checked against the release's hashes.sha256 after the
       download; it is replaced only when a newer release is out, and older zips are
       removed. Refresh the drive from time to time to keep this copy recent.
    4. Adds a first sign-in command (FirstLogonCommands) to autounattend.xml, at the
       root of the drive. At the first sign-in on the new Windows, this command:
         - looks for install.cmd on every drive (the USB drive letter may differ on
           the new Windows) and runs it;
         - if the drive has been removed, runs the bootstrap straight from GitHub
           (irm | iex) in an administrator console.
       The command is recognized by its description: it is updated, never duplicated.
       If autounattend.xml does not exist, a minimal one is created, holding only
       this command. Before the first change, the original file is saved as
       autounattend.xml.bak (an existing backup is never overwritten).

    Drive detection: a removable drive holding setup.exe and sources\boot.wim. Drive
    letters change from one plug-in to the next, and a drive made with Rufus has a
    second, tiny partition (UEFI_NTFS) that must not be used: detection avoids both.
    A -Drive that does not look like Windows install media is refused, unless -Force.

    -Path targets a folder instead of a drive: the content of a Windows ISO copied to
    disk, which New-InstallerIso.ps1 then turns back into an ISO.

    Works with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER Drive
    Target drive, for example D: (detected automatically by default).

.PARAMETER Path
    Target folder, instead of a drive: the files of Windows install media, for example
    an ISO copied to disk. Not detected: it must be given.

.PARAMETER Force
    Uses the drive or folder even if it does not look like Windows install media.

.PARAMETER SkipAutounattend
    Leaves autounattend.xml alone.

.PARAMETER SkipPowerShell
    Does not copy PowerShell 7 (install.cmd then lets the bootstrap download it).

.PARAMETER Architecture
    PowerShell 7 builds to copy: x64 (default), arm64, or both. install.cmd picks the
    one matching the machine.

.EXAMPLE
    .\Copy-InstallerToUsb.ps1
    .\Copy-InstallerToUsb.ps1 -Drive D:
    .\Copy-InstallerToUsb.ps1 -Path C:\iso\tiny11
    .\Copy-InstallerToUsb.ps1 -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Drive')]
param(
    [Parameter(ParameterSetName = 'Drive')]
    [string]$Drive,
    [Parameter(ParameterSetName = 'Path', Mandatory)]
    [string]$Path,
    [switch]$Force,
    [switch]$SkipAutounattend,
    [switch]$SkipPowerShell,
    [ValidateSet('x64', 'arm64')]
    [string[]]$Architecture = 'x64'
)

$ErrorActionPreference = 'Stop'

$bootstrapUrl = 'https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/main/bootstrap.ps1'
$marker       = 'SErardLab.PoSh setup'
$unattendNs   = 'urn:schemas-microsoft-com:unattend'
$wcmNs        = 'http://schemas.microsoft.com/WMIConfig/2002/State'

# First sign-in command: install.cmd from any drive, or else the bootstrap from GitHub.
# Start-Process returns at once, so that the sign-in is not blocked during the setup.
$firstLogonCommand = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "' +
    '$f = Get-PSDrive -PSProvider FileSystem | ForEach-Object { Join-Path $_.Root ''install.cmd'' } | ' +
    'Where-Object { Test-Path $_ } | Select-Object -First 1; ' +
    'if ($f) { Start-Process -FilePath $f } ' +
    "else { Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoExit -ExecutionPolicy Bypass -Command irm $bootstrapUrl | iex' }" +
    '"'

function Test-WindowsMedia([string]$Root) {
    return (Test-Path -LiteralPath (Join-Path $Root 'setup.exe')) -and
           (Test-Path -LiteralPath (Join-Path $Root 'sources\boot.wim'))
}

# Byte comparison (small files). Get-FileHash would print a line per file under
# -WhatIf in Windows PowerShell 5.1.
function Test-SameFile([string]$Path, [string]$Reference) {
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $a = [IO.File]::ReadAllBytes($Path)
    $b = [IO.File]::ReadAllBytes($Reference)
    return [Convert]::ToBase64String($a) -eq [Convert]::ToBase64String($b)
}

# SHA-256 of a file, in upper case. Get-FileHash would print a line under -WhatIf in 5.1.
function Get-Sha256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return (($sha.ComputeHash($stream) | ForEach-Object { $_.ToString('X2') }) -join '') }
    finally { $sha.Dispose(); $stream.Dispose() }
}

function Get-ChildElement($Parent, [string]$Name) {
    return @($Parent.ChildNodes | Where-Object { $_.NodeType -eq 'Element' -and $_.LocalName -eq $Name })
}

function Add-Element($Parent, [string]$Name, [switch]$First) {
    $element = $script:doc.CreateElement($Name, $unattendNs)
    if ($First -and $Parent.FirstChild) { [void]$Parent.InsertBefore($element, $Parent.FirstChild) }
    else { [void]$Parent.AppendChild($element) }
    return $element
}

$source = Join-Path (Split-Path -Parent $PSScriptRoot) 'install.cmd'
if (-not (Test-Path -LiteralPath $source)) { throw "install.cmd not found: $source" }

# --- Target drive or folder ---------------------------------------------------------
if ($PSCmdlet.ParameterSetName -eq 'Path') {
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { throw "Folder not found: $Path" }
    $root = (Resolve-Path -LiteralPath $Path).ProviderPath.TrimEnd('\') + '\'
    $targetName = $root
}
elseif (-not $Drive) {
    # Explicit import: autoloading Storage under -WhatIf prints one line per alias in 5.1
    $savedWhatIf = $WhatIfPreference
    $WhatIfPreference = $false
    Import-Module Storage
    $WhatIfPreference = $savedWhatIf

    $candidates = @(Get-Volume |
        Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Removable' } |
        ForEach-Object { "$($_.DriveLetter):" } |
        Where-Object { Test-WindowsMedia "$_\" })

    if ($candidates.Count -eq 0) {
        throw 'No Windows install USB drive found. Plug it in, or give the drive with -Drive.'
    }
    if ($candidates.Count -gt 1) {
        throw "Several Windows install drives found ($($candidates -join ', ')). Choose one with -Drive."
    }
    $Drive = $candidates[0]
    Write-Host "Windows install drive found: $Drive"
}

if ($PSCmdlet.ParameterSetName -eq 'Drive') {
    $Drive = $Drive.TrimEnd('\')
    if ($Drive -notmatch '^[A-Za-z]:$') { throw "Invalid drive: '$Drive'. Expected a letter followed by a colon, for example D:." }
    $root = "$Drive\"
    if (-not (Test-Path -LiteralPath $root)) { throw "Drive $Drive not found." }
    $targetName = $Drive
}

if (-not (Test-WindowsMedia $root)) {
    if (-not $Force) {
        throw "$targetName does not look like Windows install media (no setup.exe or sources\boot.wim). Use -Force to use it anyway."
    }
    Write-Warning "$targetName does not look like Windows install media: using it anyway (-Force)."
}

# --- 1. install.cmd -----------------------------------------------------------------
$target = Join-Path $root 'install.cmd'
if (Test-SameFile $target $source) {
    Write-Host "[=] $target is already up to date."
}
elseif ($PSCmdlet.ShouldProcess($target, "Copy $source")) {
    Copy-Item -LiteralPath $source -Destination $target -Force
    Write-Host "[+] Copied to $target"
}

# --- 2. PowerShell 7 ----------------------------------------------------------------
if (-not $SkipPowerShell) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $web = New-Object Net.WebClient
    $web.Headers['User-Agent'] = 'Copy-InstallerToUsb.ps1'
    $release = $web.DownloadString('https://api.github.com/repos/PowerShell/PowerShell/releases/latest') | ConvertFrom-Json
    $tag = $release.tag_name.TrimStart('v')

    # hashes.sha256: "<sha256> *<file name>" lines, in UTF-16
    $sums = $release.assets | Where-Object { $_.name -eq 'hashes.sha256' } | Select-Object -First 1
    if (-not $sums) { throw "hashes.sha256 not found in PowerShell release v$tag." }
    $reader = New-Object IO.StreamReader((New-Object IO.MemoryStream(, $web.DownloadData($sums.browser_download_url))), $true)
    $sumLines = $reader.ReadToEnd() -split "`r?`n"
    $reader.Dispose()

    $folder = Join-Path $root 'PowerShell'
    foreach ($arch in $Architecture) {
        $name  = "PowerShell-$tag-win-$arch.zip"
        $asset = $release.assets | Where-Object { $_.name -eq $name } | Select-Object -First 1
        $line  = $sumLines | Where-Object { $_ -match "^\s*([0-9a-fA-F]{64})\s+\*?$([regex]::Escape($name))\s*$" } | Select-Object -First 1
        if (-not $asset -or -not $line) { throw "$name or its checksum not found in PowerShell release v$tag." }
        $expected = ($line.Trim() -split '\s+')[0].ToUpperInvariant()

        $zip     = Join-Path $folder $name
        $sumFile = "$zip.sha256"
        $current = (Test-Path -LiteralPath $zip) -and (Test-Path -LiteralPath $sumFile) -and
                   ([IO.File]::ReadAllText($sumFile).Trim() -eq $expected) -and ((Get-Sha256 $zip) -eq $expected)
        if ($current) {
            Write-Host "[=] $zip is already up to date (PowerShell $tag)."
        }
        elseif ($PSCmdlet.ShouldProcess($zip, "Download PowerShell $tag ($arch) and copy it")) {
            $temp = Join-Path ([IO.Path]::GetTempPath()) ("$name." + [Guid]::NewGuid().ToString('N'))
            try {
                Write-Host "Downloading $name ($([math]::Round($asset.size / 1MB)) MB)..."
                $web.DownloadFile($asset.browser_download_url, $temp)
                if ((Get-Sha256 $temp) -ne $expected) { throw "Checksum mismatch for the downloaded $name." }

                if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder | Out-Null }
                # Copied under a temporary name first: an interrupted copy never looks complete
                Copy-Item -LiteralPath $temp -Destination "$zip.partial" -Force
                if ((Get-Sha256 "$zip.partial") -ne $expected) { throw "Checksum mismatch after copying $name to $targetName." }
                Move-Item -LiteralPath "$zip.partial" -Destination $zip -Force
                [IO.File]::WriteAllText($sumFile, $expected, (New-Object Text.ASCIIEncoding))
                Write-Host "[+] Copied PowerShell $tag to $zip"
            }
            finally {
                Remove-Item -LiteralPath $temp, "$zip.partial" -Force -ErrorAction SilentlyContinue
            }
        }

        # Older releases of this architecture
        Get-ChildItem -LiteralPath $folder -Filter "PowerShell-*-win-$arch.zip*" -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne $name -and $_.Name -ne "$name.sha256" } |
            ForEach-Object {
                if ($PSCmdlet.ShouldProcess($_.FullName, 'Remove an older PowerShell zip')) {
                    Remove-Item -LiteralPath $_.FullName -Force
                    Write-Host "[-] Removed $($_.FullName)"
                }
            }
    }
    $web.Dispose()
}

if ($SkipAutounattend) { return }

# --- 3. autounattend.xml ------------------------------------------------------------
$unattendPath = Join-Path $root 'autounattend.xml'
$script:doc = New-Object Xml.XmlDocument
$original = $null
if (Test-Path -LiteralPath $unattendPath) {
    $doc.Load($unattendPath)
    $original = [IO.File]::ReadAllText($unattendPath)
}
else {
    $doc.LoadXml("<?xml version=`"1.0`" encoding=`"utf-8`"?><unattend xmlns=`"$unattendNs`" />")
}

# tiny11maker's answer file has a <component> right under <unattend>, outside any
# <settings pass>, which the answer file schema does not allow. Its setting
# (ConfigureChatAutoInstall of Microsoft-Windows-Shell-Setup) belongs to the specialize
# pass: the component goes there, merged with one of the same name.
$stray = @(Get-ChildElement $doc.DocumentElement 'component')
if ($stray.Count -gt 0) {
    $specialize = Get-ChildElement $doc.DocumentElement 'settings' |
        Where-Object { $_.GetAttribute('pass') -eq 'specialize' } | Select-Object -First 1
    if (-not $specialize) {
        $specialize = Add-Element $doc.DocumentElement 'settings'
        $specialize.SetAttribute('pass', 'specialize')
    }
    foreach ($component in $stray) {
        [void]$doc.DocumentElement.RemoveChild($component)
        $name = $component.GetAttribute('name')
        $same = Get-ChildElement $specialize 'component' |
            Where-Object { $_.GetAttribute('name') -eq $name } | Select-Object -First 1
        if (-not $same) {
            [void]$specialize.AppendChild($component)
        }
        else {
            # Its settings, unless the specialize component already has them
            foreach ($child in @($component.ChildNodes | Where-Object { $_.NodeType -eq 'Element' })) {
                if (-not (Get-ChildElement $same $child.LocalName)) { [void]$same.AppendChild($child) }
            }
        }
        Write-Host "[+] <component name=`"$name`"> was outside any <settings pass>: moved into the specialize pass."
    }
}

# <settings pass="oobeSystem">
$settings = Get-ChildElement $doc.DocumentElement 'settings' |
    Where-Object { $_.GetAttribute('pass') -eq 'oobeSystem' } | Select-Object -First 1
if (-not $settings) {
    $settings = Add-Element $doc.DocumentElement 'settings'
    $settings.SetAttribute('pass', 'oobeSystem')
}

# <component name="Microsoft-Windows-Shell-Setup">
$shell = Get-ChildElement $settings 'component' |
    Where-Object { $_.GetAttribute('name') -eq 'Microsoft-Windows-Shell-Setup' } | Select-Object -First 1
if (-not $shell) {
    $shell = Add-Element $settings 'component'
    $shell.SetAttribute('name', 'Microsoft-Windows-Shell-Setup')
    $shell.SetAttribute('processorArchitecture', 'amd64')
    $shell.SetAttribute('publicKeyToken', '31bf3856ad364e35')
    $shell.SetAttribute('language', 'neutral')
    $shell.SetAttribute('versionScope', 'nonSxS')
}

# <FirstLogonCommands>
$commands = Get-ChildElement $shell 'FirstLogonCommands' | Select-Object -First 1
if (-not $commands) { $commands = Add-Element $shell 'FirstLogonCommands' -First }

# Our <SynchronousCommand>, recognized by its description
$existing = Get-ChildElement $commands 'SynchronousCommand'
$ours = $existing | Where-Object {
    $description = Get-ChildElement $_ 'Description' | Select-Object -First 1
    $description -and $description.InnerText -like "$marker*"
} | Select-Object -First 1

if (-not $ours) {
    $orders = @($existing | ForEach-Object { Get-ChildElement $_ 'Order' } | ForEach-Object { [int]$_.InnerText })
    $nextOrder = 1
    if ($orders.Count -gt 0) { $nextOrder = ($orders | Measure-Object -Maximum).Maximum + 1 }

    $ours = Add-Element $commands 'SynchronousCommand'
    $action = $doc.CreateAttribute('wcm', 'action', $wcmNs)
    $action.Value = 'add'
    [void]$ours.Attributes.Append($action)
    (Add-Element $ours 'Order').InnerText = [string]$nextOrder
    (Add-Element $ours 'Description').InnerText = "${marker}: run install.cmd from the USB drive, or download the bootstrap"
    [void](Add-Element $ours 'CommandLine')
}
(Get-ChildElement $ours 'CommandLine' | Select-Object -First 1).InnerText = $firstLogonCommand

# Serialization: UTF-8 without BOM, 4-space indentation, CRLF line endings
$writerSettings = New-Object Xml.XmlWriterSettings
$writerSettings.Indent = $true
$writerSettings.IndentChars = '    '
$writerSettings.NewLineChars = "`r`n"
$writerSettings.Encoding = New-Object Text.UTF8Encoding $false
$stream = New-Object IO.MemoryStream
$writer = [Xml.XmlWriter]::Create($stream, $writerSettings)
$doc.Save($writer)
$writer.Close()
$text = (New-Object Text.UTF8Encoding $false).GetString($stream.ToArray()) + "`r`n"

if ($text -eq $original) {
    Write-Host "[=] $unattendPath is already up to date."
}
elseif ($PSCmdlet.ShouldProcess($unattendPath, 'Add the first sign-in command (FirstLogonCommands)')) {
    $backup = "$unattendPath.bak"
    if ($null -ne $original -and -not (Test-Path -LiteralPath $backup)) {
        Copy-Item -LiteralPath $unattendPath -Destination $backup
        Write-Host "[+] Original saved as $backup"
    }
    [IO.File]::WriteAllText($unattendPath, $text, (New-Object Text.UTF8Encoding $false))
    if ($null -eq $original) { Write-Host "[+] Created $unattendPath (first sign-in command only)" }
    else { Write-Host "[+] Updated $unattendPath" }
}
