@echo off
rem Launcher for the SErardLab.PoSh bootstrap, to copy to the Windows install USB drive
rem with scripts\Copy-InstallerToUsb.ps1.
rem
rem Double-click it once Windows is installed: it asks for administrator rights,
rem then downloads and runs the latest bootstrap.ps1 from GitHub, under PowerShell 7.
rem
rem PowerShell 7 (pwsh), in order of preference:
rem   1. already installed in %ProgramFiles%\PowerShell\7;
rem   2. installed from the official zip copied to the drive (PowerShell\*.zip, checked
rem      against its .sha256 file), extracted with tar.exe: no download needed;
rem   3. otherwise Windows PowerShell starts the bootstrap, which downloads and installs
rem      pwsh first, then restarts itself under it.
rem
rem Arguments are passed on to the bootstrap, for example:
rem   install.cmd -SkipWindowsUpdate

set "HERE=%~dp0"
set "PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"
set "PS=powershell.exe"
if exist "%PWSH%" set "PS=%PWSH%"

rem Restart as administrator if needed
net session >nul 2>&1 || (
    "%PS%" -NoProfile -Command "$a = '%*'; if ($a) { Start-Process -FilePath '%~f0' -ArgumentList $a -Verb RunAs } else { Start-Process -FilePath '%~f0' -Verb RunAs }"
    exit /b
)

if not exist "%PWSH%" call :InstallPwshFromDrive
if exist "%PWSH%" set "PS=%PWSH%"

echo Downloading bootstrap.ps1 and running it with %PS%...
"%PS%" -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; & ([scriptblock]::Create((Invoke-RestMethod 'https://raw.githubusercontent.com/serard-lab/SErardLab.PoSh/main/bootstrap.ps1'))) %*"

echo.
pause
exit /b


rem Installs PowerShell 7 from the zip on the drive, if there is one for this machine.
rem Any problem leaves nothing behind: the bootstrap then installs pwsh itself.
:InstallPwshFromDrive
set "ARCH=x64"
if /i "%PROCESSOR_ARCHITECTURE%"=="ARM64" set "ARCH=arm64"
set "ZIP="
for %%z in ("%HERE%PowerShell\PowerShell-*-win-%ARCH%.zip") do set "ZIP=%%~fz"
if not defined ZIP exit /b
if not exist "%ZIP%.sha256" exit /b

echo Checking %ZIP%...
set "WANT="
set /p WANT=<"%ZIP%.sha256"
set "GOT="
for /f "skip=1 delims=" %%h in ('certutil -hashfile "%ZIP%" SHA256') do if not defined GOT set "GOT=%%h"
if not defined WANT goto :BadZip
if not defined GOT goto :BadZip
set "GOT=%GOT: =%"
if /i not "%GOT%"=="%WANT%" goto :BadZip

set "DEST=%ProgramFiles%\PowerShell\7"
echo Installing PowerShell 7 from the USB drive into %DEST%...
if not exist "%DEST%" mkdir "%DEST%"
"%SystemRoot%\System32\tar.exe" -xf "%ZIP%" -C "%DEST%"
if errorlevel 1 goto :BadExtract
if not exist "%PWSH%" goto :BadExtract
exit /b

:BadZip
echo Checksum mismatch for %ZIP%: ignored, the bootstrap will download PowerShell 7.
exit /b

:BadExtract
echo Extraction failed: the bootstrap will download PowerShell 7.
rmdir /s /q "%DEST%" 2>nul
exit /b
