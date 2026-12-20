@echo off
rem Launcher for the SErardLab.PoSh bootstrap, to copy to the Windows install USB drive.
rem
rem Double-click it once Windows is installed: it asks for administrator rights,
rem then downloads and runs the latest bootstrap.ps1 from GitHub. The drive
rem therefore never needs updating.
rem
rem Arguments are passed on to the bootstrap, for example:
rem   install.cmd -SkipWindowsUpdate

rem Restart as administrator if needed
net session >nul 2>&1 || (
    powershell.exe -NoProfile -Command "$a = '%*'; if ($a) { Start-Process -FilePath '%~f0' -ArgumentList $a -Verb RunAs } else { Start-Process -FilePath '%~f0' -Verb RunAs }"
    exit /b
)

echo Downloading and running bootstrap.ps1...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; & ([scriptblock]::Create((Invoke-RestMethod 'https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/develop/bootstrap.ps1'))) %*"

echo.
pause
