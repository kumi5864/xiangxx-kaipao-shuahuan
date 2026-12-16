@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"
title 刷环辅助 v2.2 beta - 锚点切换
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0switch-anchors.ps1" %*
set "RC=%ERRORLEVEL%"
echo.
if not defined V2_ANCHOR_NO_PAUSE pause
exit /b %RC%
