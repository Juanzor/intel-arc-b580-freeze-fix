@echo off
title Intel Arc B580 Freeze Fix — Clean Uninstaller (v3.0)
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell.exe -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File \"%~dp0scripts\Uninstall-IntelArcFix.ps1\"' -Verb RunAs"
