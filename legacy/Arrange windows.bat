@echo off
if not exist "%~dp0wiz-multi.ps1" (
  echo Could not find wiz-multi.ps1 next to this file.
  echo Extract the whole zip to a folder first ^(right-click the zip, Extract All^), then run this file from that folder.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0wiz-multi.ps1" -Arrange
if not "%errorlevel%"=="0" pause
