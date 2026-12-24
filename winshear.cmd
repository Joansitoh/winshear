@echo off
rem Double-click this file. It asks for administrator and opens the window. With WINSHEAR_NO_APPLY set it never elevates
rem (an elevated process would lose the variable) and the window is read-only.
setlocal DisableDelayedExpansion
rem Its old name: sessions opened before the rename still carry it.
if defined WINSHEAR_NO_APPLY set "WINSHEAR_NO_APPLY=1"
set "WINSHEAR_ROOT=%~dp0"
if not exist "%~dp0engine\winshear.psm1" (
  echo Extrae primero la carpeta entera y vuelve a abrir este archivo.
  echo Extract the whole folder first, then open this file again.
  pause
  exit /b 1
)
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
rem With arguments it is the command line, in this same console.
if "%~1"=="" goto window
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0winshear.ps1" %*
exit /b %errorlevel%
:window
start "" /min "%PS%" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$q = [string][char]34; $p = @{ FilePath = (Get-Process -Id $PID).Path; WindowStyle = 'Hidden'; ArgumentList = '-NoProfile -ExecutionPolicy Bypass -File ' + $q + $env:WINSHEAR_ROOT + 'winshear.ps1' + $q }; if ($env:WINSHEAR_NO_APPLY) { Start-Process @p } else { try { Start-Process @p -Verb RunAs } catch { Start-Process @p } }"
