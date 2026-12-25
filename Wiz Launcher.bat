@echo off
setlocal
rem Starts Wiz Launcher with 64-bit Windows PowerShell in a hidden classic console window.
if not exist "%~dp0WizLauncher.ps1" (
  echo Could not find WizLauncher.ps1 next to this file.
  echo Extract the whole zip first, then run Wiz Launcher.bat from the extracted folder.
  pause
  exit /b 1
)
set "SYS=%SystemRoot%\System32"
if exist "%SystemRoot%\Sysnative\conhost.exe" set "SYS=%SystemRoot%\Sysnative"
set "PS=%SYS%\WindowsPowerShell\v1.0\powershell.exe"
rem conhost is always 64-bit and sees the real System32, so it gets the System32 path
set "PS64=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
rem Stop with a message (instead of silently) if a company or school policy blocks PowerShell scripts.
"%PS%" -NoProfile -ExecutionPolicy Bypass -Command "if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage' -or (Get-ExecutionPolicy) -in 'AllSigned','Restricted') { exit 1 }"
if errorlevel 1 (
  echo PowerShell scripts are blocked on this PC by a policy, so Wiz Launcher cannot run.
  pause
  exit /b 1
)
set "WT_SESSION="
start "" /min "%SYS%\conhost.exe" "%PS64%" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0WizLauncher.ps1" %*
