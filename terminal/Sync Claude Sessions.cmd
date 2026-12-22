@echo off
title Sync Claude Sessions
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Sync-ClaudeCodeSessions.ps1"
echo.
pause
