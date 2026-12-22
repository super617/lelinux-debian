// SPDX-License-Identifier: GPL-2.0-only
/*
 * HDMI audio endpoint PoC for Quectel Pi H1; remove driver/DT node to roll back.
 */
#include <linux/err.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <sound/hdmi-codec.h>

#define HDMI_AUDIO_PROXY_DRV_NAME "quectel-hdmi-audio-proxy"

struct hdmi_audio_proxy {
	struct platform_device *codec;
};

static int hdmi_audio_proxy_audio_startup(struct device *dev, void *data)
{
	return -ENODEV;
}

static void hdmi_audio_proxy_audio_shutdown(struct device *dev, void *data)
{
}

static int hdmi_audio_proxy_prepare(struct device *dev, void *data,
				    struct hdmi_codec_daifmt *fmt,
				    struct hdmi_codec_params *params)
{
	return -ENODEV;
}

static int hdmi_audio_proxy_get_eld(struct device *dev, void *data,
				    uint8_t *buf, size_t len)
{
	return -ENODEV;
}

static int hdmi_audio_proxy_hook_plugged_cb(struct device *dev, void *data,
					    hdmi_codec_plugged_cb fn,
					    struct device *codec_dev)
{
	if (fn && codec_dev)
		fn(codec_dev, false);
	return 0;
}

static const struct hdmi_codec_ops hdmi_audio_proxy_codec_ops = {
	.audio_startup = hdmi_audio_proxy_audio_startup,
	.audio_shutdown = hdmi_audio_proxy_audio_shutdown,
	.prepare = hdmi_audio_proxy_prepare,
	.get_eld = hdmi_audio_proxy_get_eld,
	.hook_plugged_cb = hdmi_audio_proxy_hook_plugged_cb,
};

static int hdmi_audio_proxy_probe(struct platform_device *pdev)
{
	struct hdmi_codec_pdata pdata = {
		.ops = &hdmi_audio_proxy_codec_ops,
		.i2s = 1,
		.no_i2s_capture = true,
		.max_i2s_channels = 2,
	};
	struct hdmi_audio_proxy *proxy;

	proxy = devm_kzalloc(&pdev->dev, sizeof(*proxy), GFP_KERNEL);
	if (!proxy)
		return -ENOMEM;

	pdata.data = proxy;

	proxy->codec = platform_device_register_data(&pdev->dev,
						     HDMI_CODEC_DRV_NAME,
						     PLATFORM_DEVID_AUTO,
						     &pdata, sizeof(pdata));
	if (IS_ERR(proxy->codec))
		return PTR_ERR(proxy->codec);

	platform_set_drvdata(pdev, proxy);
	return 0;
}

static void hdmi_audio_proxy_remove(struct platform_device *pdev)
{
	struct hdmi_audio_proxy *proxy = platform_get_drvdata(pdev);

	if (!proxy || IS_ERR_OR_NULL(proxy->codec))
		return;

	platform_device_unregister(proxy->codec);
	proxy->codec = NULL;
}

static const struct of_device_id hdmi_audio_proxy_of_match[] = {
	{ .compatible = "quectel,pi-h1-hdmi-audio-proxy" },
	{ }
};
MODULE_DEVICE_TABLE(of, hdmi_audio_proxy_of_match);

static struct platform_driver hdmi_audio_proxy_driver = {
	.probe = hdmi_audio_proxy_probe,
	.remove = hdmi_audio_proxy_remove,
	.driver = {
		.name = HDMI_AUDIO_PROXY_DRV_NAME,
		.of_match_table = hdmi_audio_proxy_of_match,
	},
};
module_platform_driver(hdmi_audio_proxy_driver);

MODULE_DESCRIPTION("Stable no-provider HDMI audio endpoint PoC");
MODULE_LICENSE("GPL");
