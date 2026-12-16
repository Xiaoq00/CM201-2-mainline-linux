# 后续通用 Linux 计划

## 目标

当前 HiNAS/NS 只是已经验证可启动的基线。后续目标是通用 Linux 用户空间，用于 Docker、轻量桌面、直播相关程序和盒子用途。

## 现实约束

- SoC：Hi3798MV300H。
- RAM：1GB。
- 当前可靠启动链路：32 位 ARMv7。
- Docker 镜像需要优先选择 `arm/v7`，很多新镜像只有 arm64/amd64。
- GNOME/KDE 和完整 OBS 可能过重；优先考虑 LXDE/XFCE、Xorg、SDL/Qt、ffmpeg 等。
- 视频硬件编解码、GPU 驱动、HDMI 输出和音频链路必须实机验证，不能只凭 CPU 型号承诺。

## 建议实施顺序

1. 保留当前可启动系统与原厂备份。
2. 先确认当前 HiNAS 是否能提供 SSH 或 ttyd 终端，用于读取硬件和内核信息。
3. 在电脑上制作 Debian/Ubuntu ARMhf 最小 rootfs，不直接覆盖 eMMC。
4. 把当前成功的 32 位 kernel modules 与 rootfs 配套关系核对清楚。
5. 通过外置存储或可回滚分区先测试通用 rootfs。
6. 只验证网络、SSH、USB、存储和 HDMI，再安装 Docker。
7. 加入 swap，并将 Docker 数据放到外接存储，避免占满 eMMC。
8. 安装轻量桌面与窗口管理器。
9. 先用 ffmpeg/SDL/Qt 验证直播采集、编码和推流，再考虑完整桌面直播软件。
10. 每完成一个阶段都保留可恢复镜像和串口日志。

## 64 位路线

如果用户必须运行现代 arm64 Docker 镜像，需要另行找到或编译与 MV300H Reg Name 匹配的 64 位 fastboot 与 kernel。当前已经验证的 H 版 fastboot 是 32 位，不应直接配 64 位 kernel。

## 不建议

- 不在没有备份的情况下重写 fastboot。
- 不直接把 MV100 的完整分区表覆盖到 MV300H。
- 不假设“能启动网页”就等于 Docker、GPU、直播和桌面全部可用。
- 不用 amd64/arm64 镜像强行绕过架构限制。
