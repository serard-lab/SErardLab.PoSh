#requires -RunAsAdministrator
#requires -Version 7.7

[cmdletbinding()]
param([string]$OutputFile = "./defender.etl")
Set-StrictMode -Version Latest

Write-Host "[+] Recording Defender performance to $OutputFile"
Write-Host "[+] Press [ENTER] to stop recording and generate the report"
New-MpPerformanceRecording -RecordTo $OutputFile
Get-MpPerformanceReport -Path $OutputFile -TopProcesses 10 -TopFiles 20 -TopExtensions 10
