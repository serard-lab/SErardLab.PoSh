<#
.SYNOPSIS
    Makes the ISO the Packer build installs: iso\tiny11-install.iso, the ISO written to
    the USB drive, plus what Windows Setup would otherwise ask a person.

.DESCRIPTION
    The VM tests the very ISO that scripts\ make for a real machine:
      scripts\New-Tiny11Iso.ps1     Microsoft ISO -> iso\tiny11.iso
      scripts\New-InstallerIso.ps1  -> iso\tiny11-install.iso: install.cmd, PowerShell 7
                                    and the first sign-in command of Copy-InstallerToUsb.ps1
    This script only adds what the test VM needs:

    1. Copies the content of iso\tiny11-install.iso into -WorkPath, and checks that it
       holds install.cmd and the first sign-in command. The folder is kept between runs:
       only what changed is copied again.
    2. Completes autounattend.xml, keeping every setting of tiny11, with what a person
       does by hand during Windows Setup, so that the installation runs unattended in
       the VM:
         - Setup language, keyboard and locale (the image's language by default);
         - partitioning of the whole first disk (UEFI: EFI, MSR, Windows);
         - the image to install, with the generic installation key of its edition
           (it installs, it does not activate) and the license accepted;
         - a local administrator account, created in the specialize pass (by SID, so
           whatever the Windows language), with automatic sign-in: Windows updates
           reboot the VM several times and the bootstrap resumes at sign-in;
         - the OOBE screens hidden;
         - UAC elevation without prompt for administrators, since install.cmd asks for
           administrator rights (-KeepUacPrompt to keep the prompt and answer it in the
           VM console);
         - a first sign-in command, before the one of Copy-InstallerToUsb.ps1, that
           enables WinRM over HTTP with basic authentication, for Packer.
       These additions are for a throwaway test VM only: the password is in clear text
       in the answer file, and WinRM accepts unencrypted connections.
    3. Builds the ISO with oscdimg, bootable in BIOS and UEFI like the original: the
       "Press any key to boot from CD or DVD" prompt is kept, so that the VM boots from
       its disk after Setup's reboot; Packer presses the key at the first boot.

    Needs administrator rights (mounting the ISO, reading the image) and oscdimg.exe
    (scripts\Initialize-HyperVHost.ps1 installs it, scripts\Get-Tiny11Tools.ps1 downloads it). Works with Windows PowerShell 5.1 and
    PowerShell 7.

.PARAMETER SourceIso
    The ISO made by scripts\New-InstallerIso.ps1. Default: iso\tiny11-install.iso at the
    root of the repository.

.PARAMETER OutputIso
    The ISO to create, the one windows11.pkr.hcl installs. Default: iso\tiny11-test.iso.

.PARAMETER WorkPath
    Working copy of the ISO content. Default: work\media.

.PARAMETER UserName
    Local administrator account created in the VM, used by Packer over WinRM.

.PARAMETER Password
    Its password. Must match the winrm_password variable of the template.

.PARAMETER ImageIndex
    Image of install.wim/install.esd to install. Default: the only one (tiny11 keeps one).

.PARAMETER ProductKey
    Installation key. Default: the generic key of the image's edition.

.PARAMETER Language
    Setup, system and user language, for example fr-FR. Default: the image's language.

.PARAMETER InputLocale
    Keyboard, for example fr-FR or 040c:0000040c. Default: -Language.

.PARAMETER TimeZone
    Windows time zone id. Default: Romance Standard Time (Paris).

.PARAMETER ComputerName
    Name of the VM in Windows. Default: TINY11-TEST.

.PARAMETER KeepUacPrompt
    Keeps the UAC prompt: install.cmd then waits for an answer in the VM console.

.PARAMETER Oscdimg
    Path to oscdimg.exe. Default: PATH, Windows ADK, then iso\oscdimg.exe.

.EXAMPLE
    .\test\packer\windows11\New-Tiny11TestIso.ps1
    .\test\packer\windows11\New-Tiny11TestIso.ps1 -SourceIso D:\iso\tiny11-install.iso -Language en-US -InputLocale fr-FR
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$SourceIso = (Join-Path $PSScriptRoot '..\..\..\iso\tiny11-install.iso'),
    [string]$OutputIso = (Join-Path $PSScriptRoot 'iso\tiny11-test.iso'),
    [string]$WorkPath = (Join-Path $PSScriptRoot 'work\media'),
    [string]$UserName = 'packer',
    [string]$Password = 'packer',
    [int]$ImageIndex = 0,
    [string]$ProductKey,
    [string]$Language,
    [string]$InputLocale,
    [string]$TimeZone = 'Romance Standard Time',
    [string]$ComputerName = 'TINY11-TEST',
    [switch]$KeepUacPrompt,
    [string]$Oscdimg
)

$ErrorActionPreference = 'Stop'
$unattendNs = 'urn:schemas-microsoft-com:unattend'
$wcmNs      = 'http://schemas.microsoft.com/WMIConfig/2002/State'
$repoRoot   = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
$marker     = 'SErardLab.PoSh setup'

# Generic installation keys published by Microsoft: they select the edition, they do
# not activate Windows
$genericKeys = @{
    'Core'                    = 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7'
    'CoreN'                   = '4CPRK-NM3K3-X6XXQ-RXX86-WXCHW'
    'CoreSingleLanguage'      = 'BT79Q-G7N6G-PGBYW-4YWX6-6F4BT'
    'Professional'            = 'VK7JG-NPHTM-C97JM-9MPGT-3V66T'
    'ProfessionalN'           = '2B87N-8KFHP-DKV6R-Y2C8J-PKCKT'
    'ProfessionalWorkstation' = 'DXG7C-N36C4-C4HTG-X4T3X-2YV77'
    'Education'               = 'YNMGQ-8RYV3-4PGQ3-C8XTP-BFFTV'
    'Enterprise'              = 'XGVPP-NMH47-7TTHJ-W3FW7-8HV2C'
}

if ($UserName -notmatch '^[A-Za-z0-9._-]{1,20}$') { throw "Invalid -UserName '$UserName': letters, digits, '.', '_' and '-' only, 20 at most." }
if ($Password -match '["''<>&%]') { throw 'The password cannot hold quotes, <, >, & or %: it goes into command lines of the answer file.' }

function Find-Oscdimg {
    $command = Get-Command oscdimg.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $arch = 'amd64'
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { $arch = 'arm64' }
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} "Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\$arch\Oscdimg\oscdimg.exe"),
        (Join-Path $repoRoot 'iso\oscdimg.exe')
    )
    return $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}

# Images of install.wim/install.esd (Index, Name), or the details of one (EditionId,
# Version, Languages). dism.exe rather than Get-WindowsImage, whose DISM API fails with
# "Class not registered" under some PowerShell 7 installations.
function Get-ImageInfo([string]$Path, [int]$Index = 0) {
    $arguments = @('/English', '/Get-WimInfo', "/WimFile:$Path")
    if ($Index -gt 0) { $arguments += "/Index:$Index" }
    $output = & dism.exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "dism /Get-WimInfo failed (code $LASTEXITCODE): $(($output | Where-Object { $_ }) -join ' ')" }

    $images = @()
    $current = $null
    $inLanguages = $false
    foreach ($line in $output) {
        if ($line -match '^Index\s*:\s*(\d+)') {
            $current = [pscustomobject]@{ Index = [int]$Matches[1]; Name = ''; EditionId = ''; Version = ''; Languages = @() }
            $images += $current
            $inLanguages = $false
        }
        elseif (-not $current) { continue }
        elseif ($line -match '^Name\s*:\s*(.*)$') { $current.Name = $Matches[1].Trim() }
        elseif ($line -match '^Edition\s*:\s*(.*)$') { $current.EditionId = $Matches[1].Trim() }
        elseif ($line -match '^Version\s*:\s*(.*)$') { $current.Version = $Matches[1].Trim() }
        elseif ($line -match '^Languages\s*:') { $inLanguages = $true }
        elseif ($inLanguages -and $line -match '^\s+([A-Za-z]{2,3}-[A-Za-z0-9-]+)') { $current.Languages += $Matches[1] }
        elseif ($line -match '^\S') { $inLanguages = $false }
    }
    if ($Index -gt 0) {
        $image = $images | Where-Object { $_.Index -eq $Index } | Select-Object -First 1
        if (-not $image) { throw "No image $Index in $Path." }
        return $image
    }
    return $images
}

# --- Answer file helpers ------------------------------------------------------------
function Get-ChildElement($Parent, [string]$Name) {
    return @($Parent.ChildNodes | Where-Object { $_.NodeType -eq 'Element' -and $_.LocalName -eq $Name })
}

# Returns the element at Path ('A/B/C') under Parent, creating what is missing
function Get-OrAddElement($Parent, [string]$Path) {
    $node = $Parent
    foreach ($name in $Path -split '/') {
        $child = Get-ChildElement $node $name | Select-Object -First 1
        if (-not $child) {
            $child = $script:doc.CreateElement($name, $unattendNs)
            [void]$node.AppendChild($child)
        }
        $node = $child
    }
    return $node
}

function Set-Value($Parent, [string]$Path, [string]$Value) {
    (Get-OrAddElement $Parent $Path).InnerText = $Value
}

# <settings pass="..."><component name="..."> of the answer file, created if missing
function Get-Component([string]$Pass, [string]$Name) {
    $settings = Get-ChildElement $script:doc.DocumentElement 'settings' |
        Where-Object { $_.GetAttribute('pass') -eq $Pass } | Select-Object -First 1
    if (-not $settings) {
        $settings = $script:doc.CreateElement('settings', $unattendNs)
        $settings.SetAttribute('pass', $Pass)
        [void]$script:doc.DocumentElement.AppendChild($settings)
    }
    # Answer files may hold a component per architecture: the VM is amd64
    $component = Get-ChildElement $settings 'component' |
        Where-Object { $_.GetAttribute('name') -eq $Name -and @('amd64', '') -contains $_.GetAttribute('processorArchitecture') } |
        Select-Object -First 1
    if (-not $component) {
        $component = $script:doc.CreateElement('component', $unattendNs)
        $component.SetAttribute('name', $Name)
        $component.SetAttribute('processorArchitecture', 'amd64')
        $component.SetAttribute('publicKeyToken', '31bf3856ad364e35')
        $component.SetAttribute('language', 'neutral')
        $component.SetAttribute('versionScope', 'nonSxS')
        [void]$settings.AppendChild($component)
    }
    return $component
}

# Replaces the Name child of Parent with the given XML (the content of Name)
function Set-Fragment($Parent, [string]$Name, [string]$InnerXml) {
    Get-ChildElement $Parent $Name | ForEach-Object { [void]$Parent.RemoveChild($_) }
    $fragment = New-Object Xml.XmlDocument
    $fragment.LoadXml("<$Name xmlns=`"$unattendNs`" xmlns:wcm=`"$wcmNs`">$InnerXml</$Name>")
    $element = $script:doc.CreateElement($Name, $unattendNs)
    foreach ($child in $fragment.DocumentElement.ChildNodes) {
        if ($child.NodeType -eq 'Element') { [void]$element.AppendChild($script:doc.ImportNode($child, $true)) }
    }
    [void]$Parent.AppendChild($element)
}

# Adds a command to a list of ordered commands (RunSynchronous, FirstLogonCommands),
# first or last, replacing ours if it is already there, then numbers them 1, 2, 3...
function Add-Command($List, [string]$ItemName, [string]$TextName, [string]$Description, [string]$Text, [switch]$First) {
    # The longest values Windows Setup accepts: a longer one makes the whole answer file
    # invalid ("The provided unattend file is not valid", 0x80220005), found only during
    # the installation
    $maximum = @{ Path = 259; CommandLine = 1024 }[$TextName]
    if ($maximum -and $Text.Length -gt $maximum) {
        throw "The $TextName of '$Description' is $($Text.Length) characters long: Windows Setup accepts $maximum at most."
    }
    Get-ChildElement $List $ItemName | Where-Object {
        (Get-ChildElement $_ 'Description' | Select-Object -First 1).InnerText -eq $Description
    } | ForEach-Object { [void]$List.RemoveChild($_) }

    $item = $script:doc.CreateElement($ItemName, $unattendNs)
    $action = $script:doc.CreateAttribute('wcm', 'action', $wcmNs)
    $action.Value = 'add'
    [void]$item.Attributes.Append($action)
    Set-Value $item 'Order' '0'
    Set-Value $item 'Description' $Description
    Set-Value $item $TextName $Text
    if ($First -and $List.FirstChild) { [void]$List.InsertBefore($item, $List.FirstChild) }
    else { [void]$List.AppendChild($item) }

    $order = 1
    foreach ($command in Get-ChildElement $List $ItemName) {
        (Get-ChildElement $command 'Order' | Select-Object -First 1).InnerText = [string]$order
        $order++
    }
}

# --- 0. Inputs ----------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $SourceIso)) {
    throw "ISO not found: $SourceIso. Make it with scripts\New-Tiny11Iso.ps1, then scripts\New-InstallerIso.ps1, or give it with -SourceIso."
}
$SourceIso = (Resolve-Path -LiteralPath $SourceIso).Path
if (-not $Oscdimg) { $Oscdimg = Find-Oscdimg }
if (-not $Oscdimg -or -not (Test-Path -LiteralPath $Oscdimg)) {
    throw 'oscdimg.exe not found: run scripts\Initialize-HyperVHost.ps1, or give it with -Oscdimg.'
}
$WorkPath  = [IO.Path]::GetFullPath($WorkPath)
$OutputIso = [IO.Path]::GetFullPath($OutputIso)

# --- 1. Copy of the ISO -------------------------------------------------------------
Write-Host "Copying $SourceIso into $WorkPath..."
$image = Mount-DiskImage -ImagePath $SourceIso -PassThru
try {
    $letter = ($image | Get-Volume).DriveLetter
    if (-not $letter) { throw "$SourceIso is mounted without a drive letter." }
    # /MIR: what this script changed last time goes away; /A-:R: files from an ISO are
    # read-only
    robocopy "${letter}:\" $WorkPath /MIR /A-:R /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Host
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed (code $LASTEXITCODE)." }
}
finally {
    Dismount-DiskImage -ImagePath $SourceIso | Out-Null
}

# What New-InstallerIso.ps1 added: the VM tests it, it does not add it
$unattendPath = Join-Path $WorkPath 'autounattend.xml'
if (-not (Test-Path -LiteralPath (Join-Path $WorkPath 'install.cmd')) -or -not (Test-Path -LiteralPath $unattendPath) -or
    [IO.File]::ReadAllText($unattendPath) -notmatch [regex]::Escape($marker)) {
    throw "$SourceIso does not hold install.cmd and the first sign-in command: make it with scripts\New-InstallerIso.ps1."
}
Write-Host '[=] install.cmd and the first sign-in command found: autounattend.xml completed below.'

# Image to install
$installImage = @('install.wim', 'install.esd') | ForEach-Object { Join-Path $WorkPath "sources\$_" } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $installImage) { throw "No sources\install.wim or install.esd in $SourceIso." }
$images = @(Get-ImageInfo $installImage)
if ($ImageIndex -eq 0) {
    if ($images.Count -ne 1) {
        $list = ($images | ForEach-Object { "$($_.Index): $($_.Name)" }) -join '; '
        throw "$installImage holds $($images.Count) images ($list): choose one with -ImageIndex."
    }
    $ImageIndex = $images[0].Index
}
$imageInfo = Get-ImageInfo $installImage $ImageIndex
Write-Host "Image $ImageIndex : $($imageInfo.Name) ($($imageInfo.EditionId), $($imageInfo.Languages -join ', '), build $($imageInfo.Version))"

if (-not $ProductKey) {
    $ProductKey = $genericKeys[[string]$imageInfo.EditionId]
    if (-not $ProductKey) { throw "No generic key known for the edition $($imageInfo.EditionId): give one with -ProductKey." }
}
if (-not $Language) { $Language = @($imageInfo.Languages)[0] }
if (-not $InputLocale) { $InputLocale = $Language }

# --- 2. What Windows Setup would ask ------------------------------------------------
$script:doc = New-Object Xml.XmlDocument
$doc.Load($unattendPath)

# windowsPE: language, disk, image, key and license
$intlPE = Get-Component 'windowsPE' 'Microsoft-Windows-International-Core-WinPE'
Set-Value $intlPE 'SetupUILanguage/UILanguage' $Language
Set-Value $intlPE 'InputLocale' $InputLocale
Set-Value $intlPE 'SystemLocale' $Language
Set-Value $intlPE 'UILanguage' $Language
Set-Value $intlPE 'UserLocale' $Language

$setup = Get-Component 'windowsPE' 'Microsoft-Windows-Setup'
Set-Fragment $setup 'DiskConfiguration' @'
<WillShowUI>OnError</WillShowUI>
<Disk wcm:action="add">
  <DiskID>0</DiskID>
  <WillWipeDisk>true</WillWipeDisk>
  <CreatePartitions>
    <CreatePartition wcm:action="add"><Order>1</Order><Type>EFI</Type><Size>100</Size></CreatePartition>
    <CreatePartition wcm:action="add"><Order>2</Order><Type>MSR</Type><Size>16</Size></CreatePartition>
    <CreatePartition wcm:action="add"><Order>3</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
  </CreatePartitions>
  <ModifyPartitions>
    <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>FAT32</Format><Label>System</Label></ModifyPartition>
    <ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>2</PartitionID></ModifyPartition>
    <ModifyPartition wcm:action="add"><Order>3</Order><PartitionID>3</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition>
  </ModifyPartitions>
</Disk>
'@
# OSImage keeps tiny11's settings (Compact...): only the source and target are set
$osImage = Get-OrAddElement $setup 'ImageInstall/OSImage'
Set-Fragment $osImage 'InstallFrom' "<MetaData wcm:action=`"add`"><Key>/IMAGE/INDEX</Key><Value>$ImageIndex</Value></MetaData>"
Set-Fragment $osImage 'InstallTo' '<DiskID>0</DiskID><PartitionID>3</PartitionID>'
Set-Value $osImage 'WillShowUI' 'OnError'
Set-Value $setup 'UserData/AcceptEula' 'true'
Set-Value $setup 'UserData/ProductKey/Key' $ProductKey
Set-Value $setup 'UserData/ProductKey/WillShowUI' 'OnError'

# specialize: computer name, administrator account (by SID: "Administrators" is
# translated in localized Windows), UAC
Set-Value (Get-Component 'specialize' 'Microsoft-Windows-Shell-Setup') 'ComputerName' $ComputerName
$runList = Get-OrAddElement (Get-Component 'specialize' 'Microsoft-Windows-Deployment') 'RunSynchronous'
# Kept short: Windows Setup refuses a RunSynchronousCommand Path over 259 characters
Add-Command $runList 'RunSynchronousCommand' 'Path' 'Packer test VM: local administrator account' (
    'powershell.exe -NoProfile -Command "' +
    "New-LocalUser '$UserName' -Password (ConvertTo-SecureString '$Password' -AsPlainText -Force) -PasswordNeverExpires; " +
    "Add-LocalGroupMember -SID S-1-5-32-544 -Member '$UserName'" + '"')
$uacDescription = 'Packer test VM: UAC elevation without prompt for administrators'
if ($KeepUacPrompt) {
    Get-ChildElement $runList 'RunSynchronousCommand' | Where-Object {
        (Get-ChildElement $_ 'Description' | Select-Object -First 1).InnerText -eq $uacDescription
    } | ForEach-Object { [void]$runList.RemoveChild($_) }
}
else {
    Add-Command $runList 'RunSynchronousCommand' 'Path' $uacDescription `
        'reg.exe add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System /v ConsentPromptBehaviorAdmin /t REG_DWORD /d 0 /f'
}

# oobeSystem: locale, OOBE screens, automatic sign-in, WinRM
$intl = Get-Component 'oobeSystem' 'Microsoft-Windows-International-Core'
Set-Value $intl 'InputLocale' $InputLocale
Set-Value $intl 'SystemLocale' $Language
Set-Value $intl 'UILanguage' $Language
Set-Value $intl 'UserLocale' $Language

$shell = Get-Component 'oobeSystem' 'Microsoft-Windows-Shell-Setup'
Set-Value $shell 'TimeZone' $TimeZone
foreach ($screen in 'HideEULAPage', 'HideOEMRegistrationScreen', 'HideOnlineAccountScreens', 'HideWirelessSetupInOOBE', 'HideLocalAccountScreen') {
    Set-Value $shell "OOBE/$screen" 'true'
}
Set-Value $shell 'OOBE/ProtectYourPC' '3'
Set-Value $shell 'AutoLogon/Enabled' 'true'
Set-Value $shell 'AutoLogon/LogonCount' '999'
Set-Value $shell 'AutoLogon/Username' $UserName
Set-Value $shell 'AutoLogon/Password/Value' $Password
Set-Value $shell 'AutoLogon/Password/PlainText' 'true'

$firstLogon = Get-OrAddElement $shell 'FirstLogonCommands'
Add-Command $firstLogon 'SynchronousCommand' 'CommandLine' 'Packer test VM: enable WinRM' (
    'powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "' +
    'Get-NetConnectionProfile | Set-NetConnectionProfile -NetworkCategory Private -ErrorAction SilentlyContinue; ' +
    'Enable-PSRemoting -Force -SkipNetworkProfileCheck; ' +
    'Set-Item -Path WSMan:\localhost\Service\AllowUnencrypted -Value $true; ' +
    'Set-Item -Path WSMan:\localhost\Service\Auth\Basic -Value $true; ' +
    'Get-NetFirewallRule -Name WINRM-HTTP-In-TCP* | Set-NetFirewallRule -RemoteAddress Any; ' +
    'Set-Service -Name WinRM -StartupType Automatic"') -First

# Same serialization as Copy-InstallerToUsb.ps1: UTF-8 without BOM, CRLF
$writerSettings = New-Object Xml.XmlWriterSettings
$writerSettings.Indent = $true
$writerSettings.IndentChars = '    '
$writerSettings.NewLineChars = "`r`n"
$writerSettings.Encoding = New-Object Text.UTF8Encoding $false
$writer = [Xml.XmlWriter]::Create($unattendPath, $writerSettings)
try { $doc.Save($writer) } finally { $writer.Close() }
Write-Host "[+] Completed $unattendPath"

# --- 3. ISO -------------------------------------------------------------------------
$etfs = Join-Path $WorkPath 'boot\etfsboot.com'
$efi  = Join-Path $WorkPath 'efi\microsoft\boot\efisys.bin'
if (-not (Test-Path -LiteralPath $efi)) { throw "UEFI boot file not found: $efi" }
if (Test-Path -LiteralPath $etfs) { $bootData = "-bootdata:2#p0,e,b$etfs#pEF,e,b$efi" }
else { $bootData = "-bootdata:1#pEF,e,b$efi" }

$outputFolder = Split-Path -Parent $OutputIso
if (-not (Test-Path -LiteralPath $outputFolder)) { New-Item -ItemType Directory -Path $outputFolder | Out-Null }
Remove-Item -LiteralPath $OutputIso -ErrorAction SilentlyContinue
Write-Host "Building $OutputIso with $Oscdimg..."
& $Oscdimg -m -o -u2 -udfver102 -lTINY11_TEST $bootData $WorkPath $OutputIso
if ($LASTEXITCODE -ne 0) { throw "oscdimg failed (code $LASTEXITCODE)." }

Write-Host ''
Write-Host "[+] $OutputIso is ready. Build the VM:" -ForegroundColor Green
Write-Host "    cd $PSScriptRoot"
Write-Host '    packer build .'
