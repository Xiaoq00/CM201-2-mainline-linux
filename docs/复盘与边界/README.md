# CM201-2 Hi3798MV300H 刷机与救砖记录

本项目记录 CM201-2 机顶盒（Hi3798MV300H，Reg Name 为 `hi3798m3hdms1_hi3798mv300h_DDR3-1866_1GB_16bitx2_2layers`）从启动异常、反复刷写失败，到使用 H 版 fastboot、32 位系统成功启动的完整过程。

## 当前已验证结果

- HiTool 网口烧录可以成功完成。
- H 版 fastboot 能被本机的 Hi3798MV300H BootROM 接受。
- H 版 fastboot 配套的 32 位 kernel 和 32 位 rootfs 可以正常启动海纳思 HiNAS。
- 已验证网络、Web 初始化页面和 ttyd 服务正常。
- 当前成功启动的组合：
  - H 版 fastboot：716800 字节，头部 `fe 3f 00 ea`
  - `hi_kernel-32p.bin`
  - `rootfs-32.img`

## 重要结论

1. 芯片型号必须区分 Hi3798MV300H、Hi3798MV300E 和 Hi3798MV300，不能只看 MV300。
2. 本机 Reg Name 带 `h`，普通不带 H 的 fastboot 会导致 BootROM 头部错误或 HiTool 握手失败。
3. H 版 fastboot 与 64 位 kernel 组合会在启动阶段出现 `data abort` 重启循环；当前已验证可行的是 32 位 kernel + 32 位 rootfs。
4. HiTool 路径不要包含空格或中文，使用 `C:\HiTool\` 这类路径。
5. 串口只适合握手和控制，1GB 级镜像必须使用网口传输。
6. 任何再次刷写前，必须先确认本地原厂分区备份、H 版启动文件和串口通道仍可用。

## 文档入口

- [成功刷机步骤](docs/02-成功刷机步骤.md)
- [失败现象与根因](docs/03-失败复盘.md)
- [救砖与恢复方案](docs/04-救砖方案.md)
- [文件分层与备份清单](docs/06-文件清单与公开边界.md)
- [后续通用 Linux 计划](docs/05-通用Linux计划.md)

## 公共仓库与本地救援资料的边界

本仓库只放经过整理、脱敏、可公开分享的文档、配置模板、校验值和下载来源。原厂 eMMC 备份、个人网络信息、登录密码、串口原始日志和大体积固件应保存在本地救援目录，不应未经授权直接公开。

如果发布者确认拥有相关文件的再分发权，可以在 Release 或 Git LFS 中单独发布大文件；否则只发布下载地址、文件名、大小和哈希值。

## 设备安全提醒

刷写会修改 eMMC，错误的 fastboot、分区表或偏移可能造成无法启动。任何操作前先断电，TTL 只接 GND、RX、TX，严禁接 VCC。刷写期间不要断电。
