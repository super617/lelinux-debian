// SPDX-License-Identifier: GPL-2.0-only
/* Alias the active LT9611UXC/UXD HDMI codec to the board DAI-link DT node. */
#include <linux/device.h>
#include <linux/device/bus.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/string.h>
#include <sound/hdmi-codec.h>

static int hdmi_codec_alias_notify(struct notifier_block *nb,
				   unsigned long action, void *data)
{
	struct device *dev = data;
	struct device_node *np;

	if (action != BUS_NOTIFY_BIND_DRIVER || dev->bus != &platform_bus_type)
		return NOTIFY_DONE;
	if (!dev->driver || strcmp(dev->driver->name, HDMI_CODEC_DRV_NAME))
		return NOTIFY_DONE;
	if (!dev->parent || !dev->parent->of_node || dev->of_node)
		return NOTIFY_DONE;

	np = of_parse_phandle(dev->parent->of_node,
			      "quectel,hdmi-audio-codec-node", 0);
	if (!np)
		return NOTIFY_DONE;

	/* Platform device release drops this reference with of_node_put(). */
	dev->of_node = np;
	return NOTIFY_OK;
}

static struct notifier_block hdmi_codec_alias_nb = {
	.notifier_call = hdmi_codec_alias_notify,
};

static int __init hdmi_codec_alias_init(void)
{
	return bus_register_notifier(&platform_bus_type, &hdmi_codec_alias_nb);
}

static void __exit hdmi_codec_alias_exit(void)
{
	bus_unregister_notifier(&platform_bus_type, &hdmi_codec_alias_nb);
}

module_init(hdmi_codec_alias_init);
module_exit(hdmi_codec_alias_exit);

MODULE_DESCRIPTION("Board-local HDMI codec OF identity alias");
MODULE_LICENSE("GPL");
