@echo off
rem Opens the Addon Updater window. Keep this file next to AddonUpdater.ps1.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0AddonUpdater.ps1"
