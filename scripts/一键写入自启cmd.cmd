@echo off
chcp 65001 >nul
title 永久写入自启 bootcmd（ping替代tftp）
echo ============================================================
echo  警告：这一步会把新的启动命令写入盒子 eMMC 并自动重启。
echo  前提：已经跑过"一键测试ping自启"且确认网卡/SSH正常。
echo.
echo  操作：
echo  1. 盒子断电
echo  2. 双击本文件
echo  3. 看到提示后给盒子上电
echo  4. 自动抢中断、备份、写入、重启，约3分钟
echo  5. 跑完截图发我
echo ============================================================
echo.
set /p ok=确认已完成 ping 测试并成功？输入 Y 回车继续，其它键退出:
if /i not "%ok%"=="Y" exit /b
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0一键写入自启cmd.ps1"
echo.
pause
