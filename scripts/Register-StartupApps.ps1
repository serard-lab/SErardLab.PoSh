<#
.SYNOPSIS
    Fait démarrer GestureSign et AltSnap en administrateur à l'ouverture de session Windows.

.DESCRIPTION
    Crée (ou retire avec -Remove) une tâche planifiée par application, déclenchée à
    l'ouverture de session de l'utilisateur courant, avec les privilèges les plus élevés.
    C'est le seul moyen de lancer un programme élevé au login sans invite UAC : les
    entrées de la clé Run ne peuvent pas démarrer en administrateur.

    Créer ces tâches nécessite les droits administrateur : le script se relance
    lui-même en administrateur si besoin (une invite UAC, une seule fois).

    GestureSign : on lance directement le démon GestureSign.exe, et non
    GestureSign.ControlPanel.exe (cible du raccourci du menu Démarrer), qui est
    celui qui affiche la fenêtre. Le démon tourne en arrière-plan, sans fenêtre.

    Les éventuelles entrées de même nom dans la clé Run (HKCU) sont supprimées pour
    éviter un double lancement.

.PARAMETER Remove
    Supprime les tâches de démarrage au lieu de les créer.

.EXAMPLE
    .\Register-StartupApps.ps1
    .\Register-StartupApps.ps1 -WhatIf
    .\Register-StartupApps.ps1 -Remove
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Remove
)

$ErrorActionPreference = 'Stop'

# --- Auto-élévation (sauf en -WhatIf, qui ne modifie rien) --------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
    IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin -and -not $WhatIfPreference) {
    Write-Host 'Droits administrateur requis : relance du script en administrateur...'
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-File', "`"$PSCommandPath`"")
    if ($Remove) { $argList += '-Remove' }
    Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs -ArgumentList $argList
    return
}

# --- Configuration ------------------------------------------------------------------
$taskPath = '\StartupApps\'
$runKey   = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$userId   = [Security.Principal.WindowsIdentity]::GetCurrent().Name

$apps = [ordered]@{
    # Démon seul : pas de fenêtre du panneau de configuration
    'GestureSign' = @(
        "$env:ProgramFiles\GestureSign\GestureSign.exe"
    )
    'AltSnap'     = @(
        "$env:APPDATA\AltSnap\AltSnap.exe"
        "$env:ProgramFiles\AltSnap\AltSnap.exe"
        "${env:ProgramFiles(x86)}\AltSnap\AltSnap.exe"
    )
}

# Applications lancées via pwsh : pwsh -Command "& '<chemin de l'exe>'"
$launchViaPwsh = @('GestureSign')

# --- Traitement ---------------------------------------------------------------------
foreach ($name in $apps.Keys) {

    # Nettoyage d'une éventuelle entrée Run (ancienne méthode, non élevée)
    if (Get-ItemProperty -Path $runKey -Name $name -ErrorAction SilentlyContinue) {
        if ($PSCmdlet.ShouldProcess("$runKey\$name", 'Supprimer l''entrée Run')) {
            Remove-ItemProperty -Path $runKey -Name $name
            Write-Host "[-] Entrée Run '$name' supprimée."
        }
    }

    $existing = Get-ScheduledTask -TaskPath $taskPath -TaskName $name -ErrorAction SilentlyContinue

    if ($Remove) {
        if ($existing) {
            if ($PSCmdlet.ShouldProcess("$taskPath$name", 'Supprimer la tâche planifiée')) {
                Unregister-ScheduledTask -TaskPath $taskPath -TaskName $name -Confirm:$false
                Write-Host "[-] $name retiré du démarrage."
            }
        }
        else {
            Write-Host "[ ] $name n'était pas au démarrage."
        }
        continue
    }

    $exe = $apps[$name] | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
    if (-not $exe) {
        Write-Warning "$name introuvable (cherché dans : $($apps[$name] -join ', ')). Ignoré."
        continue
    }

    $workDir = Split-Path -Parent $exe
    if ($name -in $launchViaPwsh) {
        $pwsh = (Get-Command pwsh.exe -ErrorAction SilentlyContinue).Source
        if (-not $pwsh) {
            Write-Warning "pwsh.exe introuvable : $name ne peut pas être lancé via pwsh. Ignoré."
            continue
        }
        $pwshArgs = "-Command `"& '$($exe -replace "'", "''")'`""
        $action   = New-ScheduledTaskAction -Execute $pwsh -Argument $pwshArgs -WorkingDirectory $workDir
        $launch   = "$pwsh $pwshArgs"
    }
    else {
        $action = New-ScheduledTaskAction -Execute $exe -WorkingDirectory $workDir
        $launch = $exe
    }

    $trigger   = New-ScheduledTaskTrigger -AtLogOn -User $userId
    $principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) `
        -MultipleInstances IgnoreNew `
        -Priority 4   # priorité normale (par défaut, les tâches planifiées sont en basse priorité)

    if ($PSCmdlet.ShouldProcess("$taskPath$name", "Démarrer en administrateur au login : $launch")) {
        Register-ScheduledTask -TaskPath $taskPath -TaskName $name `
            -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
            -Description "Lance $name en administrateur à l'ouverture de session de $userId." `
            -Force | Out-Null
        Write-Host "[+] $name démarrera en administrateur au login : $launch"
    }
}
