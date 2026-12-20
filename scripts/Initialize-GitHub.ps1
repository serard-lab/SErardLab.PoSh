<#
.SYNOPSIS
    Installs and configures GitHub CLI (gh) and SSH access to GitHub.

.DESCRIPTION
    1. Installs gh with winget if it is missing.
    2. Creates an ed25519 SSH key if there is none, with the ssh-keygen bundled with
       Git (the Windows OpenSSH client may be missing, on tiny11 for instance).
    3. Adds GitHub's SSH host keys to known_hosts, taken from https://api.github.com/meta
       (checked over HTTPS, instead of trusting the first connection).
    4. Signs in to GitHub with gh, using SSH as the Git protocol. This is the only
       interactive step: gh shows a one-time code to enter at
       https://github.com/login/device, from this machine or from a phone.
    5. Adds the SSH public key to the GitHub account, then checks SSH access.

    Every step is skipped when already done: running the script again is safe.

    The key is created WITHOUT a passphrase, so that the setup can run unattended.
    Add one later if needed: ssh-keygen -p -f <key>

    Works with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER KeyPath
    Private SSH key to use or create.

.PARAMETER KeyTitle
    Name of the key on GitHub (the computer name by default).

.EXAMPLE
    .\Initialize-GitHub.ps1
#>
[CmdletBinding()]
param(
    [string]$KeyPath = (Join-Path $HOME '.ssh\id_ed25519'),
    [string]$KeyTitle = $env:COMPUTERNAME
)

$ErrorActionPreference = 'Stop'

# Windows PowerShell 5.1 turns a native program's redirected stderr into a terminating
# error when $ErrorActionPreference is Stop: run such commands with Continue
function Invoke-Native([scriptblock]$Command) {
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $Command } finally { $ErrorActionPreference = $saved }
}

# Reloads the machine + user PATH, to find programs that were just installed
function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user    = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = (@($machine, $user) | Where-Object { $_ }) -join ';'
}

# --- 1. GitHub CLI ------------------------------------------------------------------
if (-not (Get-Command gh.exe -ErrorAction SilentlyContinue)) {
    Write-Host '[+] Installing GitHub CLI...'
    winget install --id GitHub.cli --exact --source winget --silent `
        --accept-package-agreements --accept-source-agreements --disable-interactivity
    Update-SessionPath
    if (-not (Get-Command gh.exe -ErrorAction SilentlyContinue)) {
        throw 'gh still not found after installation.'
    }
}
Write-Host "[=] $((gh --version | Select-Object -First 1))"

# Git's bundled OpenSSH: that is the one Git uses by default
$git = Get-Command git.exe -ErrorAction SilentlyContinue
if (-not $git) { throw 'git not found. Install Git first (Git.Git with winget).' }
$gitRoot = Split-Path -Parent (Split-Path -Parent $git.Source)   # ...\Git\cmd\git.exe -> ...\Git
$sshBin  = Join-Path $gitRoot 'usr\bin'
$keygen  = Join-Path $sshBin 'ssh-keygen.exe'
$ssh     = Join-Path $sshBin 'ssh.exe'
if (-not (Test-Path -LiteralPath $keygen)) { throw "ssh-keygen not found in $sshBin." }

# --- 2. SSH key ---------------------------------------------------------------------
$sshDir = Split-Path -Parent $KeyPath
if (-not (Test-Path -LiteralPath $sshDir)) { New-Item -ItemType Directory -Path $sshDir | Out-Null }

if (Test-Path -LiteralPath $KeyPath) {
    Write-Host "[=] SSH key already present: $KeyPath"
}
else {
    Write-Host "[+] Creating SSH key $KeyPath..."
    # Start-Process passes -N "" (empty passphrase) the same way in PowerShell 5.1 and 7
    $keyArg = $KeyPath -replace '\\', '/'
    $p = Start-Process -FilePath $keygen -NoNewWindow -Wait -PassThru `
        -ArgumentList "-q -t ed25519 -N `"`" -C `"$KeyTitle`" -f `"$keyArg`""
    if ($p.ExitCode -ne 0 -or -not (Test-Path -LiteralPath "$KeyPath.pub")) {
        throw "ssh-keygen failed (code $($p.ExitCode))."
    }
}

# --- 3. GitHub host keys ------------------------------------------------------------
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$knownHosts = Join-Path $sshDir 'known_hosts'
$meta  = Invoke-RestMethod -Uri 'https://api.github.com/meta' -Headers @{ 'User-Agent' = 'Initialize-GitHub.ps1' } -UseBasicParsing
$known = @()
if (Test-Path -LiteralPath $knownHosts) { $known = @(Get-Content -LiteralPath $knownHosts) }
$added = 0
foreach ($hostKey in $meta.ssh_keys) {
    $line = "github.com $hostKey"
    if ($known -notcontains $line) {
        Add-Content -LiteralPath $knownHosts -Value $line -Encoding Ascii
        $added++
    }
}
Write-Host "[=] known_hosts: $added GitHub host key(s) added."

# --- 4. Sign in to GitHub -----------------------------------------------------------
Invoke-Native { gh auth status --hostname github.com *> $null }
if ($LASTEXITCODE -eq 0) {
    Write-Host '[=] Already signed in to GitHub.'
}
else {
    Write-Host ''
    Write-Host 'Sign in to GitHub: copy the one-time code shown below, then enter it at' -ForegroundColor Yellow
    Write-Host 'https://github.com/login/device (on this machine or on your phone).' -ForegroundColor Yellow
    gh auth login --hostname github.com --git-protocol ssh --web --skip-ssh-key --scopes admin:public_key
    if ($LASTEXITCODE -ne 0) { throw 'GitHub sign-in failed.' }
}
gh config set git_protocol ssh --host github.com

# --- 5. SSH key on the GitHub account -----------------------------------------------
$publicKey = (Get-Content -LiteralPath "$KeyPath.pub" -Raw).Trim()
$keyBody   = ($publicKey -split ' ')[0..1] -join ' '   # type + key, without the comment

$accountKeys = Invoke-Native { gh api user/keys --jq '.[].key' 2>$null }
if ($LASTEXITCODE -ne 0) {
    # gh cannot refresh a token given through the environment
    if ($env:GH_TOKEN -or $env:GITHUB_TOKEN) {
        throw ('The token in GH_TOKEN (or GITHUB_TOKEN) cannot read the account''s SSH keys: it needs ' +
            'the admin:public_key scope (classic token), or the "Git SSH keys" account permission, ' +
            'read and write (fine-grained token).')
    }
    # Signed in earlier without the scope needed to manage SSH keys
    Write-Host 'Additional GitHub permission needed to manage SSH keys (admin:public_key).' -ForegroundColor Yellow
    gh auth refresh --hostname github.com --scopes admin:public_key
    if ($LASTEXITCODE -ne 0) { throw 'gh auth refresh failed.' }
    $accountKeys = gh api user/keys --jq '.[].key'
}

if (@($accountKeys) -contains $keyBody) {
    Write-Host '[=] SSH key already on the GitHub account.'
}
else {
    gh ssh-key add "$KeyPath.pub" --title $KeyTitle --type authentication
    if ($LASTEXITCODE -ne 0) { throw 'Failed to add the SSH key to the GitHub account.' }
}

# --- Check --------------------------------------------------------------------------
# ssh -T always exits with 1 on GitHub (no shell access): check the message instead
$reply = Invoke-Native { & $ssh -T -o BatchMode=yes -i ($KeyPath -replace '\\', '/') git@github.com 2>&1 }
$reply = (@($reply) | ForEach-Object { "$_" }) -join ' '
if ($reply -match 'successfully authenticated') {
    Write-Host "[=] SSH access to GitHub OK: $($reply.Trim())" -ForegroundColor Green
    # Otherwise the script would exit with ssh's code (1)
    exit 0
}
else {
    throw "SSH access to GitHub failed: $($reply.Trim())"
}
