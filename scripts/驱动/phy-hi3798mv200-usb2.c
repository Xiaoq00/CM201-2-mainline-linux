// SPDX-License-Identifier: GPL-2.0
/*
 * HiSilicon Hi3798MV200 USB2 PHY driver
 *
 * Unlike the older INNO USB2 PHY on Hi3798CV200/MV100, the Hi3798MV200
 * USB2 PHY has its registers directly mapped in a 4 KiB window at
 * 0xf9865000 (one 32-bit word per 8-bit register, port 1 a further 0x400
 * along).  The initialisation values below are the ones the stock
 * bootloader writes during USB initialisation.
 */

#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/phy/phy.h>
#include <linux/platform_device.h>
#include <linux/reset.h>

#define HI3798_USB2_PHY_MAX_PORTS	2

/* Register offsets (already multiplied by 4: one word per byte register) */
#define HI3798_USB2_PHY_REG_CTRL0	0x00
#define HI3798_USB2_PHY_REG_CTRL1	0x04
#define HI3798_USB2_PHY_REG_CTRL2	0x74
#define HI3798_USB2_PHY_REG_CTRL3	0x7c

#define HI3798_USB2_PHY_VAL_CTRL0	0x18
#define HI3798_USB2_PHY_VAL_CTRL1	0xd7
#define HI3798_USB2_PHY_VAL_CTRL2	0x1e
#define HI3798_USB2_PHY_VAL_CTRL3	0x6e

struct hi3798_usb2_phy;

struct hi3798_usb2_phy_port {
	struct hi3798_usb2_phy *priv;
	struct reset_control *utmi_rst;
	void __iomem *base;
};

struct hi3798_usb2_phy {
	struct device *dev;
	struct clk *ref_clk;
	struct reset_control *por_rst;
	int num_ports;
	struct hi3798_usb2_phy_port ports[HI3798_USB2_PHY_MAX_PORTS];
};

static int hi3798_usb2_phy_init(struct phy *phy)
{
	struct hi3798_usb2_phy_port *port = phy_get_drvdata(phy);
	struct hi3798_usb2_phy *priv = port->priv;
	int ret;

	ret = clk_prepare_enable(priv->ref_clk);
	if (ret)
		return ret;

	reset_control_deassert(priv->por_rst);
	udelay(10);

	writel(HI3798_USB2_PHY_VAL_CTRL0, port->base + HI3798_USB2_PHY_REG_CTRL0);
	writel(HI3798_USB2_PHY_VAL_CTRL1, port->base + HI3798_USB2_PHY_REG_CTRL1);
	writel(HI3798_USB2_PHY_VAL_CTRL2, port->base + HI3798_USB2_PHY_REG_CTRL2);
	writel(HI3798_USB2_PHY_VAL_CTRL3, port->base + HI3798_USB2_PHY_REG_CTRL3);

	reset_control_deassert(port->utmi_rst);
	udelay(100);

	return 0;
}

static int hi3798_usb2_phy_exit(struct phy *phy)
{
	struct hi3798_usb2_phy_port *port = phy_get_drvdata(phy);
	struct hi3798_usb2_phy *priv = port->priv;

	reset_control_assert(port->utmi_rst);
	reset_control_assert(priv->por_rst);
	clk_disable_unprepare(priv->ref_clk);

	return 0;
}

static const struct phy_ops hi3798_usb2_phy_ops = {
	.init = hi3798_usb2_phy_init,
	.exit = hi3798_usb2_phy_exit,
	.owner = THIS_MODULE,
};

static int hi3798_usb2_phy_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *np = dev->of_node;
	struct hi3798_usb2_phy *priv;
	void __iomem *mmio;
	struct phy_provider *provider;
	struct device_node *child;
	int i = 0;

	priv = devm_kzalloc(dev, sizeof(*priv), GFP_KERNEL);
	if (!priv)
		return -ENOMEM;

	priv->dev = dev;

	mmio = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(mmio))
		return PTR_ERR(mmio);

	priv->ref_clk = devm_clk_get(dev, NULL);
	if (IS_ERR(priv->ref_clk))
		return dev_err_probe(dev, PTR_ERR(priv->ref_clk),
				     "failed to get ref clock\n");

	priv->por_rst = devm_reset_control_array_get(dev, RESET_CONTROL_EXCLUSIVE);
	if (IS_ERR(priv->por_rst))
		return dev_err_probe(dev, PTR_ERR(priv->por_rst),
				     "failed to get POR resets\n");

	for_each_available_child_of_node(np, child) {
		struct hi3798_usb2_phy_port *port;
		struct reset_control *rst;
		struct phy *phy;
		u32 offset;

		if (i >= HI3798_USB2_PHY_MAX_PORTS) {
			dev_warn(dev, "too many ports, ignoring %pOF\n", child);
			break;
		}

		if (of_property_read_u32(child, "reg", &offset))
			return dev_err_probe(dev, -EINVAL,
					     "missing reg in %pOF\n", child);

		port = &priv->ports[i];
		port->priv = priv;
		port->base = mmio + offset;

		rst = of_reset_control_get_exclusive(child, NULL);
		if (IS_ERR(rst))
			return dev_err_probe(dev, PTR_ERR(rst),
					     "failed to get port reset %pOF\n", child);
		port->utmi_rst = rst;

		phy = devm_phy_create(dev, child, &hi3798_usb2_phy_ops);
		if (IS_ERR(phy))
			return PTR_ERR(phy);

		phy_set_bus_width(phy, 8);
		phy_set_drvdata(phy, port);
		i++;
	}

	if (!i)
		return dev_err_probe(dev, -ENODEV, "no USB2 PHY ports found\n");

	priv->num_ports = i;

	provider = devm_of_phy_provider_register(dev, of_phy_simple_xlate);
	return PTR_ERR_OR_ZERO(provider);
}

static const struct of_device_id hi3798_usb2_phy_of_match[] = {
	{ .compatible = "hisilicon,hi3798mv200-usb2-phy" },
	{ }
};
MODULE_DEVICE_TABLE(of, hi3798_usb2_phy_of_match);

static struct platform_driver hi3798_usb2_phy_driver = {
	.probe = hi3798_usb2_phy_probe,
	.driver = {
		.name = "hi3798mv200-usb2-phy",
		.of_match_table = hi3798_usb2_phy_of_match,
	},
};
module_platform_driver(hi3798_usb2_phy_driver);

MODULE_DESCRIPTION("HiSilicon Hi3798MV200 USB2 PHY Driver");
MODULE_LICENSE("GPL");
