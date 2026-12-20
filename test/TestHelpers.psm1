# Helpers shared by the test files. Import with:
#   Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

Set-StrictMode -Version Latest

# Root of the repository
function Get-RepositoryRoot {
    return (Split-Path -Parent $PSScriptRoot)
}

function Get-WindowsPowerShellPath {
    return (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
}

function Get-PwshPath {
    return (Join-Path $PSHOME 'pwsh.exe')
}

# The two PowerShells the scripts must work with, as Pester -ForEach test cases
function Get-TestHostCase {
    return @(
        @{ HostName = 'Windows PowerShell 5.1'; Exe = (Get-WindowsPowerShellPath) }
        @{ HostName = 'PowerShell 7'; Exe = (Get-PwshPath) }
    )
}

# Quotes a value as a PowerShell single-quoted string
function ConvertTo-PSLiteral([string]$Value) {
    return "'" + $Value.Replace("'", "''") + "'"
}

# Runs a command in a new PowerShell process, with extra environment variables, and
# returns its output (stdout and stderr, as text) and exit code. The command runs in
# a try block: an uncaught error gives exit code 1, as with -File.
function Invoke-TestProcess {
    param(
        [Parameter(Mandatory)][string]$Command,
        [string]$Exe = (Get-PwshPath),
        [hashtable]$Environment = @{}
    )
    $script = "`$global:LASTEXITCODE = 0`n" +
        "try {`n$Command`nexit `$LASTEXITCODE`n}`n" +
        "catch { Write-Output ('ERROR: ' + `$_.Exception.Message); exit 1 }"
    # A file, not -EncodedCommand: with -EncodedCommand, the child writes its error and
    # warning streams as CLIXML
    $file = Join-Path ([IO.Path]::GetTempPath()) "SErardLab.PoSh-test-$([guid]::NewGuid().ToString('N')).ps1"
    [IO.File]::WriteAllText($file, $script, (New-Object Text.UTF8Encoding $true))

    $saved = @{}
    foreach ($name in $Environment.Keys) {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $Environment[$name])
    }
    try {
        # Without terminal colour codes: the XML test report cannot hold them
        $output = @(& $Exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $file 2>&1 |
            ForEach-Object { "$_" -replace '\x1b\[[0-9;?]*[A-Za-z]', '' })
        $code = $LASTEXITCODE
    }
    finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
        Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue
    }
    return [pscustomobject]@{
        Output   = $output
        Text     = ($output -join "`n")
        ExitCode = $code
    }
}

# Runs a script of the repository in a new process. Arguments is PowerShell source
# text, for example: "-Root 'C:\x' -Repositories 'a', 'b'".
function Invoke-RepositoryScript {
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$Arguments = '',
        [string]$Exe = (Get-PwshPath),
        [hashtable]$Environment = @{}
    )
    $full = Join-Path (Get-RepositoryRoot) $Path
    return Invoke-TestProcess -Exe $Exe -Environment $Environment -Command "& $(ConvertTo-PSLiteral $full) $Arguments"
}

# Source text of the functions defined at the top level of a script, to dot-source in a
# test without running the script itself:
#   . ([scriptblock]::Create((Get-ScriptFunctionText bootstrap.ps1)))
function Get-ScriptFunctionText {
    param([Parameter(Mandatory)][string]$Path, [string[]]$Name)
    $full = Join-Path (Get-RepositoryRoot) $Path
    $ast = [Management.Automation.Language.Parser]::ParseFile($full, [ref]$null, [ref]$null)
    $functions = $ast.FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, $false) |
        Where-Object { -not $Name -or $Name -contains $_.Name }
    return (($functions | ForEach-Object { $_.Extent.Text }) -join "`n`n")
}

# Default value of a script parameter, evaluated from the source
function Get-ScriptParameterDefault {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Name)
    $full = Join-Path (Get-RepositoryRoot) $Path
    $ast = [Management.Automation.Language.Parser]::ParseFile($full, [ref]$null, [ref]$null)
    $parameter = $ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq $Name }
    if (-not $parameter) { throw "Parameter $Name not found in $Path." }
    return (& ([scriptblock]::Create($parameter.DefaultValue.Extent.Text)))
}

# SHA-256 of a file, in upper case
function Get-TestFileHash([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToUpperInvariant()
}

# A free drive letter, from Z: down, for subst
function Get-FreeDriveLetter {
    $used = [IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() }
    $free = [char[]](90..68) | Where-Object { $used -notcontains [string]$_ } | Select-Object -First 1
    if (-not $free) { throw 'No free drive letter for subst.' }
    return "$($free):"
}

# Git makes its object files read-only, which stops Pester from deleting TestDrive
function Clear-ReadOnly([string]$Path) {
    Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
}

# Tests that change the machine (registry, power plan, Defender, GitHub account) only
# run on a GitHub Actions runner, which is thrown away after the job
function Test-DisposableMachine {
    return ($env:GITHUB_ACTIONS -eq 'true')
}

Export-ModuleMember -Function *
