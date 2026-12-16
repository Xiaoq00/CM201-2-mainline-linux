# USB 预案B：主线 inno-phy 补丁移植（备用路线，预案A失败才用）

整理时间：2026-12-16 10:55（阶段七十）

## 搜证来源（真实可查）

- 补丁作者：Yang Xiwen（hi3798 主线化作者本人），2024-02，RFC v3（未合并进主线，但作者自测过 mv200）
- 封面：https://lists.infradead.org/pipermail/linux-phy/2024-February/015162.html
- 核心补丁 3/5（每端口都开时钟）：https://lists.infradead.org/pipermail/linux-phy/2024-February/015163.html
- 核心补丁 4/5（mv200 直接 MMIO + reset 数组）：https://lists.infradead.org/pipermail/linux-phy/2024-February/015164.html
- lore 原始线程（有反爬，浏览器可开）：https://lore.kernel.org/r/20240216-inno-phy-v1-0-1ab912f0533f@outlook.com

## 主线方案与预案A（自写驱动）的本质区别

| | 预案A（已刷入，待重启验证） | 预案B（主线补丁思路） |
|---|---|---|
| 驱动文件 | 新写 phy-hi3798mv200-usb2.c | 改树内现成 phy-hisi-inno-usb2.c |
| 初始化依据 | 原厂 fastboot 反汇编出的 4 寄存器序列（+0x00=0x18、+0x04=0xd7、+0x74=0x1e、+0x7c=0x6e） | 每端口寄存器 6 写 BIT(2)（=PHY 时钟使能），stride=4，即 writel(0x4, base+0x18) |
| 可信度 | 原厂安卓 USB 实测能用，序列经验证 | 作者自测 mv200，RFC 未合并 |

## 预案B 移植步骤（届时执行）

1. `.config`：关 `CONFIG_PHY_HI3798MV200_USB2=n`（避免两个驱动抢同一个 compatible），保持 `CONFIG_PHY_HISI_INNO_USB2=y`。
2. 给 `drivers/phy/hisilicon/phy-hisi-inno-usb2.c` 打下面两个补丁的等效改动：
   - of_match 表加 `{ .compatible = "hisilicon,hi3798mv200-usb2-phy", .data = (void *)PHY_TYPE_0 }`
   - `hisi_inno_phy_port` 加 `void __iomem *base;`，probe 里 `base = of_iomap(child, 0);`
   - `hisi_inno_phy_write_reg`：若 `ports[port].base` 非空 → `writel(data, (u32 *)base + addr)`（stride 4 直接 MMIO），否则走原 test-bus 三段写
   - `hisi_inno_phy_setup`：for 循环对每个端口写 reg 0x06 = PHY_CLK_ENABLE（原来只写 port0，port1 不工作的根源）
   - por_rst 单个 reset 改 reset 数组：**注意本内核 7.2 签名是 `devm_reset_control_array_get(dev, RESET_CONTROL_EXCLUSIVE)`，不是补丁里的 `(dev, false, false)`**（预案A已踩过这个坑）
3. 板级 dts 的 tvbox_usb2_phy 节点结构（父 reg + 子 phy@0/phy@400 带 reg）与补丁的 of_iomap(child,0) 兼容，不用改 dts。
4. 重编 Image（注意体积上限 56,623,104 字节）→ 刷写脚本走老流程 → 用户断电重启。

## 补丁原文（4/5 核心 diff，供比对）

```diff
--- a/drivers/phy/hisilicon/phy-hisi-inno-usb2.c
+++ b/drivers/phy/hisilicon/phy-hisi-inno-usb2.c
@@ struct hisi_inno_phy_port {
+	void __iomem *base;
 	struct reset_control *utmi_rst;
 	struct hisi_inno_phy_priv *priv;
 };
@@ hisi_inno_phy_write_reg(...)
-	（原三段式 test-bus 写）
+	if (priv->ports[port].base)
+		// stride is 4
+		writel(data, (u32 *)priv->ports[port].base + addr);
+	else { 原三段式写 }
@@ hisi_inno_phy_init / exit
-	reset_control_deassert(priv->por_rst);
+	reset_control_deassert(priv->rsts);
@@ probe
-	priv->por_rst = devm_reset_control_get_exclusive(dev, NULL);
+	priv->rsts = devm_reset_control_array_get(dev, false, false);  // 7.2内核改 RESET_CONTROL_EXCLUSIVE
+	base = of_iomap(child, 0);
+	priv->ports[i].base = base;
@@ of_match
+	{ .compatible = "hisilicon,hi3798mv200-usb2-phy",
+	 .data = (void *) PHY_TYPE_0 },
```

```diff
3/5：hisi_inno_phy_setup
-	hisi_inno_phy_write_reg(priv, 0, 0x06, PHY_CLK_ENABLE);
+	for (i = 0; i < INNO_PHY_PORT_NUM; i++)
+		hisi_inno_phy_write_reg(priv, i, 0x06, PHY_CLK_ENABLE);
```

## 预案C（A、B 都不行时的排查方向）

- dtsi 残留 `usb-phy-bus@9865000/@9960000` 已确认子节点 status="disabled"，**无抢 bind 干扰**（2026-12-16 实查）。
- 查 CRG：0xbc 复位位 4/8/9/15 是否真被 deassert（devmem 读回）；ref_clk（USB2_PHY2_REF_CLK=61）是否使能。
- 查 ehci/ohci 的 clocks/resets（dtsi 里 0xb8 的 12/13/14/16 位）是否被正确释放。
- 用 devmem 直接按原厂序列写寄存器做"裸写实验"，绕过驱动框架定位是 PHY 没起来还是控制器没起来。
- 海思机顶盒NAS社区（bbs.histb.com）有 mv300 USB error -62 案例可对照。