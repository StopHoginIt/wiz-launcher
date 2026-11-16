@echo off
if not exist "%~dp0WizLauncher.ps1" (
  echo Could not find WizLauncher.ps1 next to this file. Extract the whole zip first.
  pause
  exit /b 1
)
start "" /min conhost.exe powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0WizLauncher.ps1"
