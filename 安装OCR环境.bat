@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"
title OCR environment installer for ShuaHuan v2
echo.
echo ============================================================
echo  OCR environment installer (No-Python edition of ShuaHuan v2)
echo ============================================================
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-ocr.ps1" %*
set "RC=%ERRORLEVEL%"
echo.
if "%RC%"=="0" (
  echo [OK] Finished. You can now start the app with the .bat in this folder.
) else (
  echo [FAILED] Exit code %RC%. Please read the messages above.
)
echo.
if not defined OCR_INSTALL_NO_PAUSE pause
exit /b %RC%
