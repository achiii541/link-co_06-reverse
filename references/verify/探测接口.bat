@echo off
chcp 65001 >nul
title 领克接口探测
cd /d "%~dp0"
set "PY=C:\Users\PC\.workbuddy\binaries\python\versions\3.14.3\python.exe"
if not exist "%PY%" set "PY=python"
echo ============================================
echo  用已保存的登录态探测车辆相关接口（只读）
echo ============================================
"%PY%" lynkco_verify.py probe
echo.
echo 结束了。把上面的全部输出复制给 AI 分析。
pause
