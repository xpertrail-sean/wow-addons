@echo off
rem Opens the Addon Updater window. Keep this file next to AddonUpdater.ps1.
start "" conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0AddonUpdater.ps1"
