<#
.SYNOPSIS
    Pins web links to the taskbar, each opening in a new Firefox window.

.DESCRIPTION
    The links are listed in data\taskbar-links.json ({ "links": [ { "name", "url" } ] }).

    1. For each link, creates a shortcut in the Start menu (Programs\Web links) that
       runs firefox.exe -new-window <url>, with the site's icon (its favicon.ico, or
       Firefox's icon when the site has none) and an AppUserModelID of its own:
       without it, Windows would treat every shortcut to firefox.exe as Firefox itself
       and pin a single one.
    2. Pins the shortcuts through the Windows 11 taskbar layout file
       (LayoutModification.xml, %LOCALAPPDATA%\SErardLab.PoSh\TaskbarLayout.xml), set
       by the "Start Layout" policy of the current user (what Group Policy writes:
       HKCU\Software\Policies\Microsoft\Windows\Explorer, StartLayoutFile and
       LockedStartLayout). The links are added after the current pins.
    3. Restarts the taskbar (explorer.exe) so that it applies the layout.

    Firefox's own "Taskbar Tabs" cannot be created from a script: these shortcuts open
    an ordinary Firefox window, shown with the other Firefox windows.

    Requires administrator rights (the policy key). -Remove deletes the shortcuts, the
    layout file and the policy values; the pins themselves stay until unpinned by hand.

    Run by the bootstrap under PowerShell 7; also works with Windows PowerShell 5.1.

.PARAMETER Remove
    Deletes the shortcuts, the layout file and the policy values.

.PARAMETER NoPin
    Creates the shortcuts only: no layout file, no policy, no taskbar restart.

.PARAMETER BrowserPath
    firefox.exe to use (found in Program Files, or the Microsoft Store alias, by default).

.PARAMETER DataPath
    Folder holding taskbar-links.json (the repository's data folder by default).

.EXAMPLE
    .\Set-TaskbarLinks.ps1
    .\Set-TaskbarLinks.ps1 -WhatIf
    .\Set-TaskbarLinks.ps1 -Remove
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Remove,
    [switch]$NoPin,
    [string]$BrowserPath,
    [string]$DataPath
)

$ErrorActionPreference = 'Stop'

# In Windows PowerShell 5.1, $PSScriptRoot is empty in param() default values
if (-not $DataPath) { $DataPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'data' }

$shortcutDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Web links'
$workDir     = Join-Path $env:LOCALAPPDATA 'SErardLab.PoSh'
$iconDir     = Join-Path $workDir 'icons'
$layoutFile  = Join-Path $workDir 'TaskbarLayout.xml'
$policyKey   = 'HKCU:\Software\Policies\Microsoft\Windows\Explorer'
$aumidPrefix = 'SErardLab.PoSh.WebLink.'

# Sets the AppUserModelID of a shortcut (System.AppUserModel.ID), which WScript.Shell
# cannot do
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

namespace SErardLabPoSh {
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    public struct PropertyKey {
        public Guid FormatId;
        public int PropertyId;
    }

    [StructLayout(LayoutKind.Explicit, Size = 24)]
    public struct PropVariant {
        [FieldOffset(0)] public ushort ValueType;
        [FieldOffset(8)] public IntPtr Pointer;
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore {
        void GetCount(out uint count);
        void GetAt(uint index, out PropertyKey key);
        void GetValue(ref PropertyKey key, out PropVariant value);
        void SetValue(ref PropertyKey key, ref PropVariant value);
        void Commit();
    }

    [ComImport, Guid("00021401-0000-0000-C000-000000000046")]
    class ShellLink { }

    public static class ShortcutAppId {
        const ushort VT_LPWSTR = 31;
        static PropertyKey AppUserModelId() {
            PropertyKey key = new PropertyKey();
            key.FormatId = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
            key.PropertyId = 5;
            return key;
        }

        [DllImport("ole32.dll")]
        static extern int PropVariantClear(ref PropVariant value);

        public static void Set(string path, string id) {
            object link = new ShellLink();
            try {
                ((IPersistFile)link).Load(path, 2);   // STGM_READWRITE
                PropertyKey key = AppUserModelId();
                PropVariant value = new PropVariant();
                value.ValueType = VT_LPWSTR;
                value.Pointer = Marshal.StringToCoTaskMemUni(id);
                try {
                    ((IPropertyStore)link).SetValue(ref key, ref value);
                    ((IPropertyStore)link).Commit();
                }
                finally { Marshal.FreeCoTaskMem(value.Pointer); }
                ((IPersistFile)link).Save(path, true);
            }
            finally { Marshal.ReleaseComObject(link); }
        }

        public static string Get(string path) {
            object link = new ShellLink();
            try {
                ((IPersistFile)link).Load(path, 0);   // STGM_READ
                PropertyKey key = AppUserModelId();
                PropVariant value;
                ((IPropertyStore)link).GetValue(ref key, out value);
                try { return value.ValueType == VT_LPWSTR ? Marshal.PtrToStringUni(value.Pointer) : null; }
                finally { PropVariantClear(ref value); }
            }
            finally { Marshal.ReleaseComObject(link); }
        }
    }
}
'@

function Get-SafeName([string]$Name) {
    return ($Name -replace '[^\w.-]', '-')
}

# Downloads the site's favicon.ico; nothing when it has none (or not in ICO format)
function Get-SiteIcon([string]$Url, [string]$Name) {
    $icon = Join-Path $iconDir "$(Get-SafeName $Name).ico"
    if (Test-Path -LiteralPath $icon) { return $icon }
    try {
        $origin = ([Uri]$Url).GetLeftPart([UriPartial]::Authority)
        $bytes = (New-Object Net.WebClient).DownloadData("$origin/favicon.ico")
        # ICO header: 00 00 01 00
        if ($bytes.Length -lt 4 -or $bytes[0] -ne 0 -or $bytes[1] -ne 0 -or $bytes[2] -ne 1 -or $bytes[3] -ne 0) { return $null }
        if (-not (Test-Path -LiteralPath $iconDir)) { New-Item -ItemType Directory -Path $iconDir | Out-Null }
        [IO.File]::WriteAllBytes($icon, $bytes)
        return $icon
    }
    catch {
        Write-Verbose "No icon for $Url ($($_.Exception.Message))."
        return $null
    }
}

# --- Remove -------------------------------------------------------------------------
if ($Remove) {
    if ((Test-Path -LiteralPath $shortcutDir) -and $PSCmdlet.ShouldProcess($shortcutDir, 'Delete the web link shortcuts')) {
        Remove-Item -LiteralPath $shortcutDir -Recurse -Force
        Write-Host "[-] Deleted $shortcutDir"
    }
    foreach ($path in $layoutFile, $iconDir) {
        if ((Test-Path -LiteralPath $path) -and $PSCmdlet.ShouldProcess($path, 'Delete')) {
            Remove-Item -LiteralPath $path -Recurse -Force
        }
    }
    $policy = Get-ItemProperty -LiteralPath $policyKey -ErrorAction SilentlyContinue
    if ($policy -and $policy.PSObject.Properties['StartLayoutFile'] -and $policy.StartLayoutFile -eq $layoutFile -and
        $PSCmdlet.ShouldProcess($policyKey, 'Remove the Start Layout policy values')) {
        Remove-ItemProperty -LiteralPath $policyKey -Name 'StartLayoutFile', 'LockedStartLayout' -ErrorAction SilentlyContinue
        Write-Host "[-] Removed the taskbar layout policy."
    }
    Write-Host 'The pinned links stay on the taskbar until unpinned by hand.'
    return
}

# --- Browser and links --------------------------------------------------------------
if (-not $BrowserPath) {
    $BrowserPath = @(
        (Join-Path $env:ProgramFiles 'Mozilla Firefox\firefox.exe')
        (Join-Path ${env:ProgramFiles(x86)} 'Mozilla Firefox\firefox.exe')
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\firefox.exe')   # Microsoft Store version
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if (-not $BrowserPath -or -not (Test-Path -LiteralPath $BrowserPath)) {
    Write-Warning 'Firefox not found: no web link pinned.'
    return
}

$listPath = Join-Path $DataPath 'taskbar-links.json'
if (-not (Test-Path -LiteralPath $listPath)) { throw "Link list not found: $listPath" }
$links = @((Get-Content -LiteralPath $listPath -Raw | ConvertFrom-Json).links)
foreach ($link in $links) {
    if (-not $link.name -or -not $link.url) { throw "Each link needs a name and a url: $listPath" }
}

# --- 1. Shortcuts -------------------------------------------------------------------
$shell = New-Object -ComObject WScript.Shell
$shortcuts = foreach ($link in $links) {
    $path = Join-Path $shortcutDir "$(Get-SafeName $link.name).lnk"
    $appId = $aumidPrefix + (Get-SafeName $link.name)
    if ($PSCmdlet.ShouldProcess($path, "Create a shortcut to $($link.url)")) {
        if (-not (Test-Path -LiteralPath $shortcutDir)) { New-Item -ItemType Directory -Path $shortcutDir | Out-Null }
        $icon = Get-SiteIcon $link.url $link.name
        $shortcut = $shell.CreateShortcut($path)
        $shortcut.TargetPath = $BrowserPath
        $shortcut.Arguments = "-new-window `"$($link.url)`""
        $shortcut.Description = "$($link.name) ($($link.url))"
        $shortcut.WorkingDirectory = Split-Path -Parent $BrowserPath
        if ($icon) { $shortcut.IconLocation = "$icon,0" } else { $shortcut.IconLocation = "$BrowserPath,0" }
        $shortcut.Save()
        [SErardLabPoSh.ShortcutAppId]::Set($path, $appId)
        Write-Host "[+] $($link.name): $path"
    }
    $path
}

if ($NoPin) { return }

# --- 2. Taskbar layout --------------------------------------------------------------
# The links are added after the current pins (no PinListPlacement="Replace")
$pins = ($shortcuts | ForEach-Object {
        "        <taskbar:DesktopApp DesktopApplicationLinkPath=`"$([Security.SecurityElement]::Escape($_))`" />"
    }) -join "`r`n"
$layout = @"
<?xml version="1.0" encoding="utf-8"?>
<LayoutModificationTemplate
    xmlns="http://schemas.microsoft.com/Start/2014/LayoutModification"
    xmlns:defaultlayout="http://schemas.microsoft.com/Start/2014/FullDefaultLayout"
    xmlns:start="http://schemas.microsoft.com/Start/2014/StartLayout"
    xmlns:taskbar="http://schemas.microsoft.com/Start/2014/TaskbarLayout"
    Version="1">
  <CustomTaskbarLayoutCollection>
    <defaultlayout:TaskbarLayout>
      <taskbar:TaskbarPinList>
$pins
      </taskbar:TaskbarPinList>
    </defaultlayout:TaskbarLayout>
  </CustomTaskbarLayoutCollection>
</LayoutModificationTemplate>
"@

if ($PSCmdlet.ShouldProcess($layoutFile, 'Write the taskbar layout and set it as the Start Layout policy')) {
    if (-not (Test-Path -LiteralPath $workDir)) { New-Item -ItemType Directory -Path $workDir | Out-Null }
    [IO.File]::WriteAllText($layoutFile, $layout + "`r`n", (New-Object Text.UTF8Encoding $false))
    if (-not (Test-Path -LiteralPath $policyKey)) { New-Item -Path $policyKey -Force | Out-Null }
    New-ItemProperty -LiteralPath $policyKey -Name 'StartLayoutFile' -Value $layoutFile -PropertyType ExpandString -Force | Out-Null
    New-ItemProperty -LiteralPath $policyKey -Name 'LockedStartLayout' -Value 1 -PropertyType DWord -Force | Out-Null
    Write-Host "[+] Taskbar layout: $layoutFile"
}

# --- 3. Taskbar restart -------------------------------------------------------------
if ($PSCmdlet.ShouldProcess('explorer.exe', 'Restart the taskbar')) {
    # Windows starts it again on its own, as the signed-in user
    Get-Process -Name explorer -ErrorAction SilentlyContinue | Stop-Process -Force
    Write-Host '[+] Taskbar restarted: the links are pinned once it is back.'
}
