# 09 救砖复盘：串口接线与 U-Boot 抢救

> 事故日期：2026-12-17
> 设备：创维/魔百盒 CM201-2（海思 Hi3798MV300H，4×A53，1GB DDR3，7.1GB eMMC）
> 系统：Debian 13 (trixie) + 主线内核 `7.2.0-rc5-gebc287c356ec-dirty`
> 结果：**软砖已完全救回**，eMMC 上的 DTB 恢复为出厂可用版本，SSH、定时任务、内存全部正常

## 一句话结论

刷了一个"改了 USB 节点状态"的 DTB 后盒子起不来，最后靠 **改对一根串口线 + 先敲空格后上电** 抢进 U-Boot，用 `initcall_blacklist` 跳过两个会崩的内核驱动，再用 `dd` 把出厂 DTB 写回去救活的。

---

## 一、事故经过

| 时间 | 动作 | 结果 |
|---|---|---|
| 上午 | 源码 DTS 里把 `usb2-phy@9865000` 从 disabled 改 okay，编译新 DTB | DTB 15,726 字节，md5 `795FA0AD…` |
| 上午 | `dd` 写入 eMMC 扇区 `0xC2000`（794624），读回比对一致 | 写入成功 |
| 上午 | 断电上电 | 盒子 6 分钟不上线，全段扫描无 22 端口 |
| 上午 | 串口抓包 | 内核在 `[1.371836]` 处打印到 `ehc` 就断，随后看门狗复位循环 |
| 全天 | 反复尝试抢 U-Boot | **全部失败**，长命令必被吞 |
| 傍晚 | 定位串口接线错误 | 串口双向通，出现 `HC2910#` |
| 傍晚 | `initcall_blacklist` 两个驱动 | 成功启动到 `getty` |
| 傍晚 | `dd` 写回出厂 DTB | md5 `85a48b7b…` 校验一致，彻底恢复 |

---

## 二、三个真问题（都值得记住）

### 问题 1：串口"能回显但不执行" = TX 和盒子的 TX 并到了同一根针

**现象组合**（三条同时出现基本可以定案）：

1. 发 `abc` + 回车，**回显 `abc` 一模一样**，但没有任何执行结果（没有提示符、没有 `Unknown command`）；
2. 持续发 30 秒空格，收回 723 字节——**全是自己发的空格**加零星乱码；
3. **不发送时启动日志干净，一开始发送日志就糊成乱码**。

第 3 条是决定性证据：只有当「我们的 TX」和「盒子的 TX」同时驱动同一根线时，才会出现"我不说话时日志正常、我一说话日志就烂"的现象。

**正确接线**（盒子丝印标的 TX 是"盒子往外发"）：

| USB-TTL 模块 | 盒子调试口 | 说明 |
|---|---|---|
| GND | GND | 必接 |
| RXD | TX | 收盒子发出来的（交叉） |
| TXD | RX | 发给盒子收（交叉） |

**一个 10 秒判定法**：只接 GND + RXD，上电。能看到启动日志 → RXD 那根对了。再把 TXD 挪到"能出日志那根针的相邻针"，敲 `?` 或回车，出现提示符 → 全通。

### 问题 2：抢 U-Boot 必须"先敲键盘、后上电"

这颗芯片从 `Bootrom start` 到 U-Boot 跑掉只要约 **0.5 秒**，`CONFIG_BOOTDELAY` 几乎为 0。

- ❌ 错误顺序：先上电 → 再开始敲 → 永远晚半秒
- ✅ 正确顺序：**先让脚本开始狂敲空格（25ms 一个），持续 40 秒** → 在这段时间内上电

```powershell
# 核心循环：先跑起来，再让用户上电
$sw = [Diagnostics.Stopwatch]::StartNew()
while ($sw.Elapsed.TotalSeconds -lt 45) {
    $p.Write(" ")                       # 空格不产生命令，只打断 autoboot
    Start-Sleep -Milliseconds 25
    if ($p.BytesToRead -gt 0) { $log += $p.ReadExisting() }
}
Start-Sleep -Milliseconds 1200
$p.Write([string][char]3)                # Ctrl+C 清行
$p.Write("`r")                           # 回车，等提示符 HC2910#
```

### 问题 3：长命令被吞 —— 用"逐字符校验"输入

链路通了但仍有丢字节时，整条 80 字符的命令成功率极低。改成**发一个字符、读一个回显、错了退格重打**：

```powershell
function TypeVerified($text) {
    foreach ($ch in $text.ToCharArray()) {
        $ok = $false
        for ($t = 0; $t -lt 12 -and -not $ok; $t++) {
            $p.Write([string]$ch)
            Start-Sleep -Milliseconds 70
            $r = if ($p.BytesToRead -gt 0) { $p.ReadExisting() } else { "" }
            if ($r -and $r.Contains([string]$ch)) { $ok = $true }
            else {
                $p.Write([string][char]8)     # 退格 0x08（U-Boot 认这个，不认 0x7F）
                Start-Sleep -Milliseconds 90
                $null = $p.ReadExisting()
            }
        }
    }
}
```

配套的"写完必须校验"原则：**改启动参数后先 `printenv bootargs` 核对，核对通过才 `boot`**。这样即使输入被吞，也不会把盒子带进错误的启动。

---

## 三、两个内核驱动 bug（黑名单只是绕过，不是修复）

### 3.1 `hi3798_usb2_phy_driver_init` —— USB2 PHY 驱动一初始化就挂死

```
[    1.371836] ehc...        ← 走到这里就没了，随后看门狗复位
```

- 驱动源码：`drivers/phy/hisilicon/phy-hi3798mv200-usb2.c`
- 现象：只要 PHY 驱动注册（即 DTB 里 PHY 节点 `status=okay`），内核在 PHY probe 访问寄存器时总线 stall，不是 oops 而是直接卡死，连 panic 都打不出来
- 临时绕过：`initcall_blacklist=hi3798_usb2_phy_driver_init`
- 待办：对照 datasheet 检查 probe 里第一次寄存器访问前是否缺 **时钟使能 / 复位释放**，这两个没做就去摸 PHY 寄存器，基本必然 stall

### 3.2 `hix5hd2_ir_probe` —— 红外驱动 probe 直接 panic

绕过 USB 后撞上第二个：

```
[    1.71] hix5hd2_ir_probe+0x1bc/0x2b4
...
Kernel panic - not syncing: Oops: Fatal exception in interrupt
```

- 加入 `initcall_blacklist=hix5hd2_ir_driver_init` 后正常启动
- **重要线索**：这个 panic 只在"用源码重新编译的 DTB"下出现，出厂 DTB 下不崩 → 说明源码里的 DTS 红外节点（地址/中断/时钟）和出厂 DTB 不一致。修 DTB 时顺手核这一点，能反推出源码 DTS 还有哪些节点跟出厂不同。

最终可用的启动参数（一次性、易失）：

```
setenv bootargs ${bootargs} initcall_blacklist=hi3798_usb2_phy_driver_init,hix5hd2_ir_driver_init
```

> 注意：本机 U-Boot 是 `CONFIG_ENV_IS_NOWHERE=y`，**环境变量不落盘**，`setenv` 只影响当前这一次启动，断电即恢复内置参数。这既是缺点（不能持久化），也是优点（改坏了也不会把盒子永久带坏）。

---

## 四、救砖具体步骤（可照抄）

### 4.1 拿到 U-Boot 提示符

1. 串口接线确认（见问题 1）
2. 启动刷键脚本（45 秒窗口）
3. 上电 → 等脚本报 `AT_PROMPT=True`，提示符 `HC2910#`

### 4.2 用黑名单启动进系统

```
setenv bootargs ${bootargs} initcall_blacklist=hi3798_usb2_phy_driver_init,hix5hd2_ir_driver_init
printenv bootargs
boot
```

### 4.3 进系统后恢复 eMMC 出厂 DTB

```bash
# 备份当前（坏的）DTB，别丢
dd if=/dev/mmcblk0 of=/root/dtb_broken_usb_20261217.dtb bs=512 skip=794624 count=32
md5sum /root/dtb_broken_usb_20261217.dtb        # e625e5a9df7fd254cd4a1964779e8d9e

# 写回出厂 DTB
dd if=/root/dtb_old_20261217.bin of=/dev/mmcblk0 bs=512 seek=794624 count=32 conv=fsync
sync

# 读回校验（必须与备份的出厂 md5 一致）
dd if=/dev/mmcblk0 bs=512 skip=794624 count=32 | md5sum
# 85a48b7bd22e00278df41ced5f104d47
```

### 4.4 断电重启验证

这次**不需要抢窗口**（出厂 DTB 已就位），盒子应自己正常启动。判定：串口出现 `Reached target getty.target - Login Prompts`，SSH 可连，`systemctl is-system-running` 返回 `running`，`list-units --state=failed` 为空。

---

## 五、下次怎么避免再砖

1. **永不再往 eMMC 写未验证的 DTB**。U-Boot 有 `fdt` 命令，可以在 **RAM 里**改 DTB 再 `booti`：

   ```
   mmc read 0x0f000000 0xC2000 0x20      # 把出厂 DTB 读进内存
   fdt addr 0x0f000000
   fdt set /usb-phy@9865000 status okay  # 只改这一处
   booti 0x10000000 - 0x0f000000
   ```

   炸了断电就自动恢复，**eMMC 一个字节都不动**。这才是调驱动的正确姿势。

2. **改 DTB 前先 diff 出厂 DTB 和源码编译的 DTB**。`dtc -I dtb -O dts` 反编译只用来"看"，**绝不能反编译后改再编回去**——会把 `clocks`/`resets`/`phys` 的 phandle 引用全部变成裸数字，彻底毁掉 DTB（本次已踩过）。

3. **备份要放在两台设备上**。本次能救回来纯属运气：出厂 DTB 恰好被 `dd` 到了盒子自己的 `/root/` 下（`dtb_old_20261217.bin`），如果这一步也没做，就只能靠源码重建，而源码重建的 DTB 会引入红外 panic。

4. **任何 eMMC 写入，写前存、写后读回比 md5**，三步缺一不可。

---

## 六、现象 → 原因 速查表

| 现象 | 最可能原因 |
|---|---|
| 串口完全无输出 | 没共地 / RXD 没接在盒子 TX / 盒子没上电 |
| 回显一字不差但命令不执行 | **自己的 TXD 与盒子 TX 并线**（本案例） |
| 我不发数据时日志干净，一发就乱码 | 同上，两个输出端抢同一条线 |
| 能看到日志但抢不到 U-Boot | 先上电后敲键盘，晚于 0.5 秒窗口 |
| 长命令总被吞、短命令正常 | 链路误码；用逐字符校验输入 + `printenv` 复核 |
| 内核打印到驱动名一半就停 | 驱动 probe 里死锁/stall（本案例 USB PHY） |
| `Fatal exception in interrupt` + 具体 probe 函数名 | 驱动 probe 解引用了空指针（本案例 IR） |

---

## 七、版本澄清（避免以后再混）

- 内核一直是 **`7.2.0-rc5`**，源码树目录名 `linux-72`（`Makefile`: `VERSION=7 PATCHLEVEL=2 SUBLEVEL=0` + `-rc5`），**从未编译或刷入过 7.4**
- 容易混淆的三个数字：`4.4` 是原厂**安卓**内核版本；`13.8` 是 **Debian** 发行版版本；`7.2` 才是我们在跑的**主线 Linux 内核**
- 上游主线没有"7.4"这个可用版本，想要更高版本只能跟主线 RC，风险和收益都不划算——当前 7.2-rc5 已经把 SMEP、DDR、eMMC、网络全打通，先稳住