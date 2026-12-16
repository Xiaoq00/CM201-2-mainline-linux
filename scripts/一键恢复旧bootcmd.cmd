@echo off
chcp 65001 >nul
title 恢复旧 bootcmd（tftp版，需电脑开TFTP）
echo ============================================================
echo  仅在新 bootcmd 导致无法启动时使用。
echo  前提：电脑 TFTP 已开、tftp 目录里有 nofile.bin。
echo  操作：盒子断电 -> 双击本文件 -> 上电
echo ============================================================
echo.
pause
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0一键恢复旧bootcmd.ps1"
echo.
pause
