@echo off
chcp 65001 >nul
title 老协议-拿VIN
cd /d "%~dp0"
set "PY=C:\Users\PC\.workbuddy\binaries\python\versions\3.14.3\python.exe"
if not exist "%PY%" set "PY=python"
echo ============================================
echo  老协议登录：输手机号+密码，拿VIN和车况（只读）
echo  密码不回显、不保存，只发送MD5
echo ============================================
"%PY%" lynkco_verify.py legacy
echo.
pause
