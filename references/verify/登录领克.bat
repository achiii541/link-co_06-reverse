@echo off
chcp 65001 >nul
title 领克登录
cd /d "%~dp0"
set "PY=C:\Users\PC\.workbuddy\binaries\python\versions\3.14.3\python.exe"
if not exist "%PY%" set "PY=python"
echo ============================================
echo  领克登录：浏览器会弹出滑块页，人工滑动即可
echo ============================================
"%PY%" lynkco_verify.py login
echo.
echo 结束了。如果上面显示"会话已保存"就是成功。
pause
