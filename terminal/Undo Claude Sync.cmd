@echo off
title Undo Claude Sync
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Sync-ClaudeCodeSessions.ps1" -Undo
echo.
pause
