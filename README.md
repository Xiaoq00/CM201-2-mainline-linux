# CM201-2（Hi3798MV300H）主线 Linux 移植实录

把运营商送的**创维 CM201-2 机顶盒**（海思 Hi3798MV300H）从原厂 Android 固件，改成一台能长期跑服务的 **Debian 13 arm64 小主机**——全程不拆 BGA、不烧熔丝、保留随时救回原厂的能力。

本仓库是这次折腾的完整过程归档：怎么摸硬件、怎么让主线内核在这块板子上活过来、踩了哪些坑、怎么救砖，以及所有能公开的脚本和配置。

> 时间跨度：2026-12-12 → 2026-12-17（六天，含多次成砖与恢复）

---

## 一、硬件

| 项目 | 参数 |
|---|---|
| 型号 | 创维 CM201-2（中国移动/联通定制机顶盒） |
| SoC | 海思 Hi3798MV300H，4×Cortex-A53 @1.5GHz（64 位，ARMv8-A） |
| 内存 | 1GB DDR3（可用 932~963MB） |
| 存储 | eMMC 约 8GB（整盘 7,650,410,496 B） |
| 网络 | 板载百兆以太网（`end0`）+ WiFi（`wlan0`） |
| 其它 | 红外接收（`/dev/lirc0`）、HDMI、USB2.0 Host×2、3.5mm AV |
| 调试 | 板载 TTL 串口排针（3.3V，115200 8N1） |
| 安全启动 | **OTP 熔丝未烧**，BootROM 允许任意引导链 |

## 二、最终成果

| 子系统 | 状态 | 说明 |
|---|---|---|
| 引导链 | ✅ | BootROM → 原厂 fastboot（H 版）→ l-loader → TF-A 2.8 → 主线 U-Boot 2025.07 → 主线 Linux |
| 内核 | ✅ | `7.2.0-rc5` 主线，4 核启动、eMMC 自启 |
| 系统 | ✅ | Debian 13 (trixie) arm64 最小 rootfs，330MB |
| 串口控制台 | ✅ | 需自修 CRG 时钟 + GIC Group1（见下文坑） |
| 以太网 | ✅ | 可用，DHCP 与静态 IP 均验证过 |
| WiFi | ✅ | 原厂固件提取的驱动 + 固件，systemd-networkd + wpa_supplicant |
| eMMC | ✅ | 全盘可读写，分区表自定义 |
| 红外 | ✅ | `/dev/lirc0` 可用（无遥控器，未做键位映射） |
| 温度 | ✅ | 板载温度传感器可读，满载 41~45℃ |
| 内存扩展 | ✅ | zram 1GB + swapfile 2GB，合计 3GB 可用交换 |
| 远程穿透 | ✅ | Tailscale userspace 模式（内核无 netfilter，见坑） |
| USB Host | ❌ | PHY 驱动未通，主线 `inno-phy` 待移植 |
| 蓝牙 | ❌ | 板载无独立蓝牙芯片，走 WiFi 模组复用，未打通 |
| HDMI 输出 | ❌ | 显示控制器未适配，目前纯无头运行 |
| 音频 | ❌ | 同上，未适配 |
| 视频硬解 | ❌ | 无 VPU 驱动 |

**一句话结论**：作为无头 Linux 小主机（SSH + 网络 + 存储 + 定时任务）已经完全可用，实测连续运行 12 小时、温度 41~45℃、内存占用 200MB 左右、零重启；但 USB 和音视频输出仍是空白。

## 三、四个必须知道的坑

1. **串口不出字 = CRG 时钟控制器没配对**。主线 DT 里 Hi3798 的时钟树和原厂不一致，UART 引脚时钟没打开，表现为「内核启动了但串口一片死寂」。修法是补 CRG 节点的 `assigned-clocks`/`assigned-clock-rates`。
2. **串口能输出但无法输入 = GIC 只开了 Group0**。ARM64 主线要求中断走 Group1，海思原厂 DTB 用的是 Group0 语义，改 GIC 节点 `interrupts` + `#interrupt-cells` 后输入才恢复。
3. **只能起 2 核？** 4 核启动需要确认 PSCI 的 CPU_ON 与 TF-A 版本匹配；早期用 `maxcpus=2` 规避，后续换 TF-A 2.8 + 正确 DT 后 4 核全开。
4. **Tailscale 装不上 tun**：自编内核未开 `CONFIG_NETFILTER`/`nf_tables`，用 `--tun=userspace-networking --socks5-server=localhost:1055` + `--netfilter-mode=off` 绕过，功能可用但只能当出口代理，不能当子网路由器。

## 四、仓库结构

```
docs/                       全部过程文档（建议从「完整时间线」读起）
  ├─ 刷机日志.md            主日志，按阶段编号，约 14 万字，含每次失败的原始报错
  ├─ 刷机总纲.md            一页纸总览：目标、路线、验收标准
  ├─ 救砖手册.md            ★ 变砖后的完整恢复流程（含命令）
  ├─ 内存优化说明.md        zram + swapfile 方案与参数
  ├─ 现场勘察记录.md        拆机、测点、串口接线
  ├─ 成功验收_最终状态.md   各子系统验收清单
  ├─ 4核方案.md / 预案_三种组合.md
  ├─ 复盘与边界/            踩坑复盘、公开边界说明
  └─ 操作清单/              每次上电前照着做的 checklist
scripts/
  ├─ 救砖/                  fb_rescue.py（BootROM USB 抓取）、tftpd.py、一键恢复.ps1
  ├─ 串口/                  uart_bridge.ps1（串口转发）、uart_spam.ps1
  ├─ 分区/                  dump_partitions.ps1（原厂分区备份）
  ├─ 优化/                  zram-swap-setup/teardown + systemd 单元
  └─ 驱动/                  phy-hi3798mv200-usb2.c（USB PHY 试行驱动）
firmware/
  ├─ dtb/                   可用 DTB（主线 + 原厂 vendor）
  ├─ config/                内核 .config（含 zram/zsmalloc）
  ├─ bootloader/            原厂 fastboot、fastboot 刷写 XML、bootargs
  └─ legacy32/              32 位内核（另一条已验证路线）
web/                        板载状态看板（python 起一个静态服务即可）
assets/                     拆机与接线照片
logs/                       一次成功救砖的完整串口日志（125KB）
```

## 五、救砖（最重要的一节）

这块板子**不会真砖**，因为 OTP 未烧，BootROM 永远在。三种恢复路径，按可用性排序：

1. **TFTP + 串口**：U-Boot 里 `tftp` 拉 kernel/dtb 到内存直接 `booti`，不写 flash，最安全；
2. **BootROM USB 下载**（`fb_rescue.py`）：短接/上电瞬间抓 BootROM，直接把原厂 fastboot 灌进内存；
3. **整盘镜像回写**：`E:\机顶盒救砖包_20261216\emmc_full_raw_精确_20261216.img`（7.65GB，md5 `329FE30B...`），用 dd 从串口或 U 盘启动回写。

详细命令见 [`docs/救砖手册.md`](docs/救砖手册.md)。

## 六、未公开的内容

以下内容**不在本仓库**（体积过大或涉及个人隐私/第三方权益），只在本机与移动硬盘留档：

- 整盘 eMMC 原始镜像（7.65GB）与分块备份（7.3GB）
- 原厂分区逐个备份（1.6GB）、固件包提取的 boot/recovery（22MB+）
- 大体积内核镜像（`kernel_snapshot.bin` 55MB、`Image_驱动版` 55MB）
- 串口抓取的 239 份原始日志、平台工具集（adb/fastboot 等二进制）
- WiFi 密码、root 密码、SSH 私钥、Tailscale 密钥、局域网网段与 MAC —— 全部已脱敏为 `<WIFI_PASSWORD>`、`<ROOT_PASSWORD>`、`<TAILSCALE_IP>` 等占位符

> 说明：这台盒子刷完之后被当作跑自动化脚本的算力节点使用，那部分业务脚本涉及第三方游戏服务，与本移植工作无关，不在此仓库。

## 七、复现要点

1. 拆机，焊/插 TTL 排针（TX/RX/GND，3.3V，**不要接 VCC**），115200 8N1 抓 BootROM 输出；
2. 备份原厂全盘（`dump_partitions.ps1` 或 `dd`），**这一步不做完不要往下走**；
3. 用原厂 fastboot（H 版）做中介，`fastboot` 拉 l-loader → TF-A → 主线 U-Boot 到内存验证，`booti` 起内核；
4. 确认串口、网口、eMMC 都能用之后，再写 `bootcmd` 做自启；
5. 最后才动 eMMC 分区表，且保留原厂 fastboot 分区不动，这是最后的保险。

## 八、免责声明

刷机有风险，本仓库内容仅用于个人设备的技术研究与学习。照着做导致设备损坏、数据丢失、保修失效，作者不承担责任。请勿用于破解他人设备或绕过运营商/内容方的授权限制。

## 九、参考

- 海思 Hi3798MV300 系列原厂 SDK 泄漏出的 fastboot/l-loader 结构
- 社区项目 `cm201-2-hisilicon-modding`（已整理进 `docs/复盘与边界`）
- 主线 U-Boot / TF-A / Linux 对应 SoC 的支持状态

---

## 许可证

代码部分 MIT，文档部分 CC BY-NC-SA 4.0。详见 [LICENSE](LICENSE)。