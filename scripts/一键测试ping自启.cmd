@echo off
chcp 65001 >nul
title 一键测试 ping 替代 tftp（不写eMMC）
echo ============================================================
echo  操作步骤：
echo  1. 先把盒子断电（拔掉电源）
echo  2. 双击本文件
echo  3. 看到"请现在给盒子上电"后，给盒子通电
echo  4. 不要关窗口，等它自动跑完（约2-3分钟）
echo  5. 跑完把窗口截图或告诉我，我来看日志
echo ============================================================
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0一键测试ping自启.ps1"
echo.
pause
