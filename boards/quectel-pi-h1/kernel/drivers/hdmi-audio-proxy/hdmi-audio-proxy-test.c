// SPDX-License-Identifier: GPL-2.0-only
/*
 * KUnit tests for the no-provider HDMI audio proxy; run only in an isolated tree.
 */
#include <kunit/test.h>
#include <linux/device.h>
#include <linux/err.h>
#include <linux/fs.h>
#include <linux/of.h>
#include <linux/of_device.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <sound/hdmi-codec.h>
#include <sound/pcm.h>
#include <sound/soc.h>

static bool inject_child_registration_failure;

static struct platform_device *
test_platform_device_register_data(struct device *parent, const char *name,
				   int id, const void *data, size_t size)
{
	if (inject_child_registration_failure)
		return ERR_PTR(-ENOMEM);

	return platform_device_register_resndata(parent, name, id, NULL, 0,
						 data, size);
}

#define platform_device_register_data test_platform_device_register_data
#include "hdmi-audio-proxy.c"
#undef platform_device_register_data

struct plugged_recorder {
	struct device dev;
	int calls;
	bool last_plugged;
};

static void record_plugged_cb(struct device *dev, bool plugged)
{
	struct plugged_recorder *rec =
		container_of(dev, struct plugged_recorder, dev);

	rec->calls++;
	rec->last_plugged = plugged;
}

static int count_child_cb(struct device *dev, void *data)
{
	int *count = data;

	(*count)++;
	return 0;
}

static int count_children(struct device *parent)
{
	int count = 0;

	device_for_each_child(parent, &count, count_child_cb);
	return count;
}

static int add_proxy_device(struct platform_device **out)
{
	struct platform_device *pdev;
	int ret;

	pdev = platform_device_alloc(HDMI_AUDIO_PROXY_DRV_NAME,
				     PLATFORM_DEVID_AUTO);
	if (!pdev)
		return -ENOMEM;

	ret = platform_device_add(pdev);
	if (ret) {
		platform_device_put(pdev);
		return ret;
	}

	*out = pdev;
	return 0;
}

static void hdmi_audio_proxy_no_provider_ops_test(struct kunit *test)
{
	uint8_t eld[32];
	size_t i;

	memset(eld, 0xa5, sizeof(eld));

	KUNIT_ASSERT_NOT_NULL(test, hdmi_audio_proxy_codec_ops.audio_startup);
	KUNIT_ASSERT_NOT_NULL(test, hdmi_audio_proxy_codec_ops.audio_shutdown);
	KUNIT_ASSERT_NOT_NULL(test, hdmi_audio_proxy_codec_ops.prepare);
	KUNIT_ASSERT_NOT_NULL(test, hdmi_audio_proxy_codec_ops.get_eld);
	KUNIT_ASSERT_NOT_NULL(test, hdmi_audio_proxy_codec_ops.hook_plugged_cb);

	KUNIT_EXPECT_EQ(test,
			hdmi_audio_proxy_codec_ops.audio_startup(NULL, NULL),
			-ENODEV);
	KUNIT_EXPECT_EQ(test,
			hdmi_audio_proxy_codec_ops.prepare(NULL, NULL, NULL, NULL),
			-ENODEV);
	KUNIT_EXPECT_EQ(test,
			hdmi_audio_proxy_codec_ops.get_eld(NULL, NULL, eld,
							  sizeof(eld)), -ENODEV);
	for (i = 0; i < sizeof(eld); i++)
		KUNIT_EXPECT_EQ(test, eld[i], 0xa5);

	hdmi_audio_proxy_codec_ops.audio_shutdown(NULL, NULL);
}

static void hdmi_audio_proxy_hook_plugged_cb_test(struct kunit *test)
{
	struct plugged_recorder rec = { };

	KUNIT_ASSERT_NOT_NULL(test, hdmi_audio_proxy_codec_ops.hook_plugged_cb);

	KUNIT_EXPECT_EQ(test,
			hdmi_audio_proxy_codec_ops.hook_plugged_cb(NULL, NULL,
								   record_plugged_cb,
								   &rec.dev), 0);
	KUNIT_EXPECT_EQ(test, rec.calls, 1);
	KUNIT_EXPECT_FALSE(test, rec.last_plugged);

	KUNIT_EXPECT_EQ(test,
			hdmi_audio_proxy_codec_ops.hook_plugged_cb(NULL, NULL,
								   NULL, NULL), 0);
	KUNIT_EXPECT_EQ(test,
			hdmi_audio_proxy_codec_ops.hook_plugged_cb(NULL, NULL,
								   record_plugged_cb,
								   NULL), 0);
	KUNIT_EXPECT_EQ(test,
			hdmi_audio_proxy_codec_ops.hook_plugged_cb(NULL, NULL,
								   NULL,
								   &rec.dev), 0);
	KUNIT_EXPECT_EQ(test, rec.calls, 1);
}

static void hdmi_audio_proxy_remove_null_state_test(struct kunit *test)
{
	struct platform_device pdev = { };
	struct hdmi_audio_proxy proxy = { };

	hdmi_audio_proxy_remove(&pdev);
	platform_set_drvdata(&pdev, &proxy);
	hdmi_audio_proxy_remove(&pdev);
}

static void hdmi_audio_proxy_platform_lifecycle_test(struct kunit *test)
{
	struct snd_soc_component *component;
	struct platform_device *pdev;
	struct hdmi_audio_proxy *proxy;
	int ret;

	inject_child_registration_failure = false;
	ret = add_proxy_device(&pdev);
	KUNIT_ASSERT_EQ(test, ret, 0);

	KUNIT_ASSERT_NOT_NULL(test, pdev->dev.driver);
	proxy = platform_get_drvdata(pdev);
	KUNIT_ASSERT_NOT_NULL(test, proxy);
	KUNIT_ASSERT_NOT_ERR_OR_NULL(test, proxy->codec);
	KUNIT_EXPECT_PTR_EQ(test, proxy->codec->dev.parent, &pdev->dev);
	KUNIT_EXPECT_EQ(test, count_children(&pdev->dev), 1);
	KUNIT_EXPECT_STREQ(test, proxy->codec->name, HDMI_CODEC_DRV_NAME);
	KUNIT_ASSERT_NOT_NULL(test, proxy->codec->dev.driver);
	KUNIT_EXPECT_STREQ(test, proxy->codec->dev.driver->name,
			   HDMI_CODEC_DRV_NAME);

	component = snd_soc_lookup_component(&proxy->codec->dev, NULL);
	KUNIT_ASSERT_NOT_NULL(test, component);
	KUNIT_EXPECT_EQ(test, snd_soc_component_probe(component), 0);
	snd_soc_component_remove(component);

	device_release_driver(&pdev->dev);
	KUNIT_EXPECT_NULL(test, pdev->dev.driver);
	KUNIT_EXPECT_EQ(test, count_children(&pdev->dev), 0);

	ret = device_attach(&pdev->dev);
	KUNIT_EXPECT_EQ(test, ret, 1);
	KUNIT_ASSERT_NOT_NULL(test, pdev->dev.driver);
	KUNIT_EXPECT_EQ(test, count_children(&pdev->dev), 1);

	device_release_driver(&pdev->dev);
	KUNIT_EXPECT_EQ(test, count_children(&pdev->dev), 0);
	platform_device_unregister(pdev);
}

static void hdmi_audio_proxy_probe_child_failure_test(struct kunit *test)
{
	struct platform_device *pdev;
	int ret;

	inject_child_registration_failure = true;
	ret = add_proxy_device(&pdev);
	inject_child_registration_failure = false;
	KUNIT_ASSERT_EQ(test, ret, 0);

	KUNIT_EXPECT_NULL(test, pdev->dev.driver);
	KUNIT_EXPECT_NULL(test, platform_get_drvdata(pdev));
	KUNIT_EXPECT_EQ(test, count_children(&pdev->dev), 0);

	ret = device_attach(&pdev->dev);
	KUNIT_EXPECT_EQ(test, ret, 1);
	KUNIT_ASSERT_NOT_NULL(test, pdev->dev.driver);
	KUNIT_EXPECT_EQ(test, count_children(&pdev->dev), 1);

	device_release_driver(&pdev->dev);
	KUNIT_EXPECT_EQ(test, count_children(&pdev->dev), 0);
	platform_device_unregister(pdev);
}

#if IS_ENABLED(CONFIG_OF)
#define OF_TEST_CONTAINER_PATH "/hdmi-audio-proxy-of-test"
#define OF_TEST_GOOD_PATH OF_TEST_CONTAINER_PATH "/proxy-good"
#define OF_TEST_WRONG_PATH OF_TEST_CONTAINER_PATH "/proxy-wrong"

KUNIT_DEFINE_ACTION_WRAPPER(of_node_put_action, of_node_put,
			    struct device_node *);
KUNIT_DEFINE_ACTION_WRAPPER(platform_device_put_action,
			    platform_device_put, struct platform_device *);

static void of_test_bus_release(void *ctx)
{
	struct platform_device *bus = ctx;

	of_platform_depopulate(&bus->dev);
	platform_device_unregister(bus);
}

static int of_test_setup(struct kunit *test, struct platform_device **busp)
{
	struct device_node *container;
	struct platform_device *bus;
	int ret;

	container = of_find_node_by_path(OF_TEST_CONTAINER_PATH);
	if (!container) {
		KUNIT_FAIL(test, "missing DT node %s (dtb= not passed?)",
			   OF_TEST_CONTAINER_PATH);
		return -ENOENT;
	}

	bus = platform_device_alloc("hdmi-audio-proxy-of-test-bus",
				    PLATFORM_DEVID_NONE);
	if (!bus) {
		of_node_put(container);
		KUNIT_FAIL(test, "failed to allocate test bus");
		return -ENOMEM;
	}

	/* Transfer container ref to the bus device; release drops it. */
	device_set_node(&bus->dev, of_fwnode_handle(container));
	ret = platform_device_add(bus);
	if (ret) {
		platform_device_put(bus);
		KUNIT_FAIL(test, "failed to add test bus: %d", ret);
		return ret;
	}

	ret = kunit_add_action_or_reset(test, of_test_bus_release, bus);
	if (ret) {
		KUNIT_FAIL(test, "failed to track test bus cleanup: %d", ret);
		return ret;
	}

	ret = of_platform_populate(bus->dev.of_node, NULL, NULL, &bus->dev);
	if (ret) {
		KUNIT_FAIL(test, "of_platform_populate failed: %d", ret);
		return ret;
	}

	*busp = bus;
	return 0;
}

static int of_test_track_node(struct kunit *test, struct device_node *np)
{
	return kunit_add_action_or_reset(test, of_node_put_action, np);
}

static int of_test_track_pdev(struct kunit *test, struct platform_device *pdev)
{
	return kunit_add_action_or_reset(test, platform_device_put_action, pdev);
}

static void hdmi_audio_proxy_of_compatible_match_test(struct kunit *test)
{
	struct platform_device *bus;
	struct device_node *np;
	struct platform_device *pdev;
	const struct of_device_id *match;
	struct hdmi_audio_proxy *proxy;

	KUNIT_ASSERT_EQ(test, of_test_setup(test, &bus), 0);

	np = of_find_node_by_path(OF_TEST_GOOD_PATH);
	KUNIT_ASSERT_NOT_NULL(test, np);
	KUNIT_ASSERT_EQ(test, of_test_track_node(test, np), 0);
	pdev = of_find_device_by_node(np);
	KUNIT_ASSERT_NOT_NULL(test, pdev);
	KUNIT_ASSERT_EQ(test, of_test_track_pdev(test, pdev), 0);

	KUNIT_EXPECT_PTR_EQ(test, pdev->dev.of_node, np);
	KUNIT_EXPECT_NE(test, strcmp(dev_name(&pdev->dev),
				     hdmi_audio_proxy_driver.driver.name), 0);
	KUNIT_ASSERT_NOT_NULL(test, pdev->dev.driver);
	KUNIT_EXPECT_PTR_EQ(test, pdev->dev.driver,
			    &hdmi_audio_proxy_driver.driver);
	match = of_match_device(hdmi_audio_proxy_of_match, &pdev->dev);
	KUNIT_ASSERT_NOT_NULL(test, match);
	KUNIT_EXPECT_STREQ(test, match->compatible,
			   "quectel,pi-h1-hdmi-audio-proxy");
	proxy = platform_get_drvdata(pdev);
	KUNIT_ASSERT_NOT_NULL(test, proxy);
	KUNIT_ASSERT_NOT_ERR_OR_NULL(test, proxy->codec);
	KUNIT_EXPECT_PTR_EQ(test, proxy->codec->dev.parent, &pdev->dev);
}

static void hdmi_audio_proxy_of_wrong_compatible_test(struct kunit *test)
{
	struct platform_device *bus;
	struct device_node *np;
	struct platform_device *pdev;

	KUNIT_ASSERT_EQ(test, of_test_setup(test, &bus), 0);

	np = of_find_node_by_path(OF_TEST_WRONG_PATH);
	KUNIT_ASSERT_NOT_NULL(test, np);
	KUNIT_ASSERT_EQ(test, of_test_track_node(test, np), 0);
	pdev = of_find_device_by_node(np);
	KUNIT_ASSERT_NOT_NULL(test, pdev);
	KUNIT_ASSERT_EQ(test, of_test_track_pdev(test, pdev), 0);

	KUNIT_EXPECT_PTR_EQ(test, pdev->dev.of_node, np);
	KUNIT_EXPECT_NE(test, strcmp(dev_name(&pdev->dev),
				     hdmi_audio_proxy_driver.driver.name), 0);
	KUNIT_EXPECT_NULL(test, pdev->dev.driver);
	KUNIT_EXPECT_NULL(test, platform_get_drvdata(pdev));
	KUNIT_EXPECT_EQ(test, count_children(&pdev->dev), 0);
	KUNIT_EXPECT_NULL(test, of_match_device(hdmi_audio_proxy_of_match,
						&pdev->dev));
}

static void hdmi_audio_proxy_of_find_dai_test(struct kunit *test)
{
	struct platform_device *bus;
	struct snd_soc_dai_link_component dlc = { };
	struct device_node *np_good, *np_wrong;
	struct platform_device *pdev;
	struct hdmi_audio_proxy *proxy;
	struct snd_soc_dai *dai;

	KUNIT_ASSERT_EQ(test, of_test_setup(test, &bus), 0);

	np_good = of_find_node_by_path(OF_TEST_GOOD_PATH);
	KUNIT_ASSERT_NOT_NULL(test, np_good);
	KUNIT_ASSERT_EQ(test, of_test_track_node(test, np_good), 0);
	pdev = of_find_device_by_node(np_good);
	KUNIT_ASSERT_NOT_NULL(test, pdev);
	KUNIT_ASSERT_EQ(test, of_test_track_pdev(test, pdev), 0);
	proxy = platform_get_drvdata(pdev);
	KUNIT_ASSERT_NOT_NULL(test, proxy);
	KUNIT_ASSERT_NOT_ERR_OR_NULL(test, proxy->codec);
	KUNIT_EXPECT_NULL(test, proxy->codec->dev.of_node);

	dlc.of_node = np_good;
	dlc.dai_name = "i2s-hifi";
	dai = snd_soc_find_dai_with_mutex(&dlc);
	KUNIT_ASSERT_NOT_NULL(test, dai);
	KUNIT_EXPECT_PTR_EQ(test, dai->dev, &proxy->codec->dev);
	KUNIT_EXPECT_PTR_EQ(test, dai->component->dev, &proxy->codec->dev);

	np_wrong = of_find_node_by_path(OF_TEST_WRONG_PATH);
	KUNIT_ASSERT_NOT_NULL(test, np_wrong);
	KUNIT_ASSERT_EQ(test, of_test_track_node(test, np_wrong), 0);
	dlc.of_node = np_wrong;
	dai = snd_soc_find_dai_with_mutex(&dlc);
	KUNIT_EXPECT_NULL(test, dai);

	dlc.of_node = bus->dev.of_node;
	dai = snd_soc_find_dai_with_mutex(&dlc);
	KUNIT_EXPECT_NULL(test, dai);
}

#define HDMI_AUDIO_PROXY_TEST_CPU_NAME "hdmi-audio-proxy-test-cpu"

static int card_cpu_component_probe_calls;
static int card_cpu_component_remove_calls;
static int card_cpu_startup_calls;
static int card_cpu_shutdown_calls;
static int card_cpu_pdev_remove_calls;

static int hdmi_audio_proxy_test_cpu_component_probe(
	struct snd_soc_component *component)
{
	card_cpu_component_probe_calls++;
	return 0;
}

static void hdmi_audio_proxy_test_cpu_component_remove(
	struct snd_soc_component *component)
{
	card_cpu_component_remove_calls++;
}

static int hdmi_audio_proxy_test_cpu_startup(
	struct snd_pcm_substream *substream, struct snd_soc_dai *dai)
{
	card_cpu_startup_calls++;
	return 0;
}

static void hdmi_audio_proxy_test_cpu_shutdown(
	struct snd_pcm_substream *substream, struct snd_soc_dai *dai)
{
	card_cpu_shutdown_calls++;
}

static const struct snd_soc_dai_ops hdmi_audio_proxy_test_cpu_ops = {
	.startup = hdmi_audio_proxy_test_cpu_startup,
	.shutdown = hdmi_audio_proxy_test_cpu_shutdown,
};

static struct snd_soc_dai_driver hdmi_audio_proxy_test_cpu_dai = {
	.name = "test-cpu-dai",
	.playback = {
		.stream_name = "Test CPU Playback",
		.channels_min = 2,
		.channels_max = 2,
		.rates = SNDRV_PCM_RATE_44100 | SNDRV_PCM_RATE_48000,
		.formats = SNDRV_PCM_FMTBIT_S16_LE | SNDRV_PCM_FMTBIT_S24_LE,
	},
	.capture = {
		.stream_name = "Test CPU Capture",
		.channels_min = 2,
		.channels_max = 2,
		.rates = SNDRV_PCM_RATE_44100 | SNDRV_PCM_RATE_48000,
		.formats = SNDRV_PCM_FMTBIT_S16_LE | SNDRV_PCM_FMTBIT_S24_LE,
	},
	.ops = &hdmi_audio_proxy_test_cpu_ops,
};

static const struct snd_soc_component_driver hdmi_audio_proxy_test_cpu_component = {
	.name = HDMI_AUDIO_PROXY_TEST_CPU_NAME,
	.probe = hdmi_audio_proxy_test_cpu_component_probe,
	.remove = hdmi_audio_proxy_test_cpu_component_remove,
};

static int hdmi_audio_proxy_test_cpu_pdev_probe(struct platform_device *pdev)
{
	return snd_soc_register_component(&pdev->dev,
					  &hdmi_audio_proxy_test_cpu_component,
					  &hdmi_audio_proxy_test_cpu_dai, 1);
}

static void hdmi_audio_proxy_test_cpu_pdev_remove(struct platform_device *pdev)
{
	snd_soc_unregister_component(&pdev->dev);
	card_cpu_pdev_remove_calls++;
}

static struct platform_driver hdmi_audio_proxy_test_cpu_driver = {
	.probe = hdmi_audio_proxy_test_cpu_pdev_probe,
	.remove = hdmi_audio_proxy_test_cpu_pdev_remove,
	.driver = {
		.name = HDMI_AUDIO_PROXY_TEST_CPU_NAME,
	},
};

struct hdmi_audio_proxy_card_ctx {
	struct snd_soc_card card;
	struct snd_soc_dai_link link;
	struct snd_soc_dai_link_component cpu_dlc;
	struct snd_soc_dai_link_component codec_dlc;
	struct snd_soc_dai_link_component platform_dlc;
	struct platform_device *card_pdev;
	struct platform_device *cpu_pdev;
	struct platform_device *proxy_pdev;
	struct device_node *np_good;
	struct platform_device *bus;
	struct snd_pcm_substream *substream;
	bool cpu_driver_registered;
	bool card_registered;
};

static void hdmi_audio_proxy_card_cleanup(void *data)
{
	struct hdmi_audio_proxy_card_ctx *ctx = data;

	if (ctx->substream) {
		snd_pcm_release_substream(ctx->substream);
		ctx->substream = NULL;
	}
	if (ctx->card_registered) {
		snd_soc_unregister_card(&ctx->card);
		ctx->card_registered = false;
	}
	if (!IS_ERR_OR_NULL(ctx->cpu_pdev)) {
		platform_device_unregister(ctx->cpu_pdev);
		ctx->cpu_pdev = NULL;
	}
	if (ctx->cpu_driver_registered) {
		platform_driver_unregister(&hdmi_audio_proxy_test_cpu_driver);
		ctx->cpu_driver_registered = false;
	}
	if (!IS_ERR_OR_NULL(ctx->card_pdev)) {
		platform_device_unregister(ctx->card_pdev);
		ctx->card_pdev = NULL;
	}
	if (ctx->proxy_pdev) {
		platform_device_put(ctx->proxy_pdev);
		ctx->proxy_pdev = NULL;
	}
	if (ctx->np_good) {
		of_node_put(ctx->np_good);
		ctx->np_good = NULL;
	}
	if (ctx->bus) {
		of_test_bus_release(ctx->bus);
		ctx->bus = NULL;
	}
}

static void hdmi_audio_proxy_asoc_card_pcm_test(struct kunit *test)
{
	struct snd_soc_component *codec_comp, *cpu_comp;
	struct hdmi_audio_proxy_card_ctx *ctx;
	struct snd_soc_pcm_runtime *rtd;
	struct hdmi_audio_proxy *proxy;
	struct device *codec_dev;
	struct snd_soc_dai *cpu_dai, *codec_dai;
	struct file file = { .f_flags = O_RDWR };
	struct platform_device *bus;
	int ret;

	card_cpu_component_probe_calls = 0;
	card_cpu_component_remove_calls = 0;
	card_cpu_startup_calls = 0;
	card_cpu_shutdown_calls = 0;
	card_cpu_pdev_remove_calls = 0;

	ctx = kunit_kzalloc(test, sizeof(*ctx), GFP_KERNEL);
	KUNIT_ASSERT_NOT_NULL(test, ctx);
	ret = kunit_add_action_or_reset(test, hdmi_audio_proxy_card_cleanup,
					ctx);
	KUNIT_ASSERT_EQ(test, ret, 0);

	ret = of_test_setup(test, &bus);
	KUNIT_ASSERT_EQ(test, ret, 0);
	ctx->bus = bus;
	kunit_remove_action(test, of_test_bus_release, bus);

	ctx->np_good = of_find_node_by_path(OF_TEST_GOOD_PATH);
	KUNIT_ASSERT_NOT_NULL(test, ctx->np_good);
	ctx->proxy_pdev = of_find_device_by_node(ctx->np_good);
	KUNIT_ASSERT_NOT_NULL(test, ctx->proxy_pdev);
	KUNIT_ASSERT_NOT_NULL(test, ctx->proxy_pdev->dev.driver);
	proxy = platform_get_drvdata(ctx->proxy_pdev);
	KUNIT_ASSERT_NOT_NULL(test, proxy);
	KUNIT_ASSERT_NOT_ERR_OR_NULL(test, proxy->codec);
	codec_dev = &proxy->codec->dev;

	ctx->card_pdev = platform_device_register_simple(
		"hdmi-audio-proxy-kunit-card", PLATFORM_DEVID_NONE, NULL, 0);
	KUNIT_ASSERT_NOT_ERR_OR_NULL(test, ctx->card_pdev);

	ret = platform_driver_register(&hdmi_audio_proxy_test_cpu_driver);
	KUNIT_ASSERT_EQ(test, ret, 0);
	ctx->cpu_driver_registered = true;
	ctx->cpu_pdev = platform_device_register_simple(
		HDMI_AUDIO_PROXY_TEST_CPU_NAME, PLATFORM_DEVID_NONE, NULL, 0);
	KUNIT_ASSERT_NOT_ERR_OR_NULL(test, ctx->cpu_pdev);
	KUNIT_ASSERT_NOT_NULL(test, ctx->cpu_pdev->dev.driver);
	cpu_comp = snd_soc_lookup_component(&ctx->cpu_pdev->dev, NULL);
	KUNIT_ASSERT_NOT_NULL(test, cpu_comp);

	ctx->cpu_dlc.name = HDMI_AUDIO_PROXY_TEST_CPU_NAME;
	ctx->cpu_dlc.dai_name = "test-cpu-dai";
	ctx->codec_dlc.of_node = ctx->np_good;
	ctx->codec_dlc.dai_name = "i2s-hifi";
	ctx->platform_dlc = snd_soc_dummy_dlc;

	ctx->link.name = "hdmi-audio-proxy-kunit-link";
	ctx->link.stream_name = "HDMI Proxy KUnit Playback";
	ctx->link.cpus = &ctx->cpu_dlc;
	ctx->link.num_cpus = 1;
	ctx->link.codecs = &ctx->codec_dlc;
	ctx->link.num_codecs = 1;
	ctx->link.platforms = &ctx->platform_dlc;
	ctx->link.num_platforms = 1;
	ctx->link.playback_only = 1;

	ctx->card.name = "hdmi-audio-proxy-kunit";
	ctx->card.driver_name = "hdmi-audio-proxy-kunit";
	ctx->card.dev = &ctx->card_pdev->dev;
	ctx->card.owner = THIS_MODULE;
	ctx->card.dai_link = &ctx->link;
	ctx->card.num_links = 1;

	ret = snd_soc_register_card(&ctx->card);
	if (!ret)
		ctx->card_registered = true;
	KUNIT_ASSERT_EQ(test, ret, 0);
	KUNIT_ASSERT_TRUE(test, snd_soc_card_is_instantiated(&ctx->card));
	KUNIT_ASSERT_NOT_NULL(test, ctx->card.snd_card);

	rtd = snd_soc_get_pcm_runtime(&ctx->card, &ctx->link);
	KUNIT_ASSERT_NOT_NULL(test, rtd);
	KUNIT_ASSERT_NOT_NULL(test, rtd->pcm);
	KUNIT_EXPECT_TRUE(test, ctx->link.playback_only);
	KUNIT_EXPECT_NOT_NULL(test,
		rtd->pcm->streams[SNDRV_PCM_STREAM_PLAYBACK].substream);
	KUNIT_EXPECT_NULL(test,
		rtd->pcm->streams[SNDRV_PCM_STREAM_CAPTURE].substream);

	cpu_dai = snd_soc_rtd_to_cpu(rtd, 0);
	codec_dai = snd_soc_rtd_to_codec(rtd, 0);
	KUNIT_ASSERT_NOT_NULL(test, cpu_dai);
	KUNIT_ASSERT_NOT_NULL(test, codec_dai);
	KUNIT_EXPECT_PTR_EQ(test, cpu_dai->dev, &ctx->cpu_pdev->dev);
	KUNIT_EXPECT_STREQ(test, cpu_dai->driver->name, "test-cpu-dai");
	KUNIT_EXPECT_PTR_EQ(test, codec_dai->dev, codec_dev);
	KUNIT_EXPECT_STREQ(test, codec_dai->driver->name, "i2s-hifi");
	KUNIT_EXPECT_PTR_EQ(test, codec_dai->component->dev, codec_dev);
	KUNIT_EXPECT_TRUE(test,
		snd_soc_dai_stream_valid(codec_dai, SNDRV_PCM_STREAM_PLAYBACK));
	KUNIT_EXPECT_FALSE(test,
		snd_soc_dai_stream_valid(codec_dai, SNDRV_PCM_STREAM_CAPTURE));
	KUNIT_EXPECT_EQ(test, codec_dai->driver->playback.channels_max, 2);
	KUNIT_EXPECT_EQ(test, codec_dai->driver->capture.channels_max, 0);

	KUNIT_EXPECT_EQ(test, card_cpu_component_probe_calls, 1);
	KUNIT_EXPECT_EQ(test, card_cpu_component_remove_calls, 0);
	codec_comp = snd_soc_lookup_component(codec_dev, NULL);
	KUNIT_ASSERT_NOT_NULL(test, codec_comp);
	KUNIT_EXPECT_PTR_EQ(test, codec_comp->card, &ctx->card);
	cpu_comp = snd_soc_lookup_component(&ctx->cpu_pdev->dev, NULL);
	KUNIT_ASSERT_NOT_NULL(test, cpu_comp);
	KUNIT_EXPECT_PTR_EQ(test, cpu_comp->card, &ctx->card);

	ctx->substream = NULL;
	ret = snd_pcm_open_substream(rtd->pcm, SNDRV_PCM_STREAM_PLAYBACK,
				     &file, &ctx->substream);
	KUNIT_EXPECT_EQ(test, ret, -ENODEV);
	KUNIT_EXPECT_NULL(test, ctx->substream);
	if (ctx->substream) {
		snd_pcm_release_substream(ctx->substream);
		ctx->substream = NULL;
	}
	KUNIT_EXPECT_EQ(test, card_cpu_startup_calls, 1);
	KUNIT_EXPECT_EQ(test, card_cpu_shutdown_calls, 1);

	ctx->substream = NULL;
	ret = snd_pcm_open_substream(rtd->pcm, SNDRV_PCM_STREAM_PLAYBACK,
				     &file, &ctx->substream);
	KUNIT_EXPECT_EQ(test, ret, -ENODEV);
	KUNIT_EXPECT_NULL(test, ctx->substream);
	if (ctx->substream) {
		snd_pcm_release_substream(ctx->substream);
		ctx->substream = NULL;
	}
	KUNIT_EXPECT_EQ(test, card_cpu_startup_calls, 2);
	KUNIT_EXPECT_EQ(test, card_cpu_shutdown_calls, 2);

	ctx->substream = NULL;
	ret = snd_pcm_open_substream(rtd->pcm, SNDRV_PCM_STREAM_CAPTURE,
				     &file, &ctx->substream);
	KUNIT_EXPECT_EQ(test, ret, -ENODEV);
	KUNIT_EXPECT_NULL(test, ctx->substream);
	if (ctx->substream) {
		snd_pcm_release_substream(ctx->substream);
		ctx->substream = NULL;
	}
	KUNIT_EXPECT_EQ(test, card_cpu_startup_calls, 2);
	KUNIT_EXPECT_EQ(test, card_cpu_shutdown_calls, 2);

	snd_soc_unregister_card(&ctx->card);
	ctx->card_registered = false;
	KUNIT_EXPECT_FALSE(test, snd_soc_card_is_instantiated(&ctx->card));
	KUNIT_EXPECT_NULL(test, ctx->card.snd_card);
	KUNIT_EXPECT_TRUE(test, list_empty(&ctx->card.rtd_list));
	KUNIT_EXPECT_EQ(test, card_cpu_component_remove_calls, 1);
	codec_comp = snd_soc_lookup_component(codec_dev, NULL);
	KUNIT_ASSERT_NOT_NULL(test, codec_comp);
	KUNIT_EXPECT_NULL(test, codec_comp->card);
	cpu_comp = snd_soc_lookup_component(&ctx->cpu_pdev->dev, NULL);
	KUNIT_ASSERT_NOT_NULL(test, cpu_comp);
	KUNIT_EXPECT_NULL(test, cpu_comp->card);
	KUNIT_ASSERT_NOT_NULL(test, ctx->proxy_pdev->dev.driver);
	KUNIT_EXPECT_EQ(test, count_children(&ctx->proxy_pdev->dev), 1);

	platform_device_unregister(ctx->cpu_pdev);
	ctx->cpu_pdev = NULL;
	KUNIT_EXPECT_EQ(test, card_cpu_pdev_remove_calls, 1);
	platform_driver_unregister(&hdmi_audio_proxy_test_cpu_driver);
	ctx->cpu_driver_registered = false;
	platform_device_unregister(ctx->card_pdev);
	ctx->card_pdev = NULL;

	of_test_bus_release(ctx->bus);
	ctx->bus = NULL;
	KUNIT_EXPECT_NULL(test, ctx->proxy_pdev->dev.driver);
	KUNIT_EXPECT_EQ(test, count_children(&ctx->proxy_pdev->dev), 0);
	platform_device_put(ctx->proxy_pdev);
	ctx->proxy_pdev = NULL;
	of_node_put(ctx->np_good);
	ctx->np_good = NULL;
}
#endif

static struct kunit_case hdmi_audio_proxy_test_cases[] = {
	KUNIT_CASE(hdmi_audio_proxy_no_provider_ops_test),
	KUNIT_CASE(hdmi_audio_proxy_hook_plugged_cb_test),
	KUNIT_CASE(hdmi_audio_proxy_remove_null_state_test),
	KUNIT_CASE(hdmi_audio_proxy_platform_lifecycle_test),
	KUNIT_CASE(hdmi_audio_proxy_probe_child_failure_test),
#if IS_ENABLED(CONFIG_OF)
	KUNIT_CASE(hdmi_audio_proxy_of_compatible_match_test),
	KUNIT_CASE(hdmi_audio_proxy_of_wrong_compatible_test),
	KUNIT_CASE(hdmi_audio_proxy_of_find_dai_test),
	KUNIT_CASE(hdmi_audio_proxy_asoc_card_pcm_test),
#endif
	{ }
};

static struct kunit_suite hdmi_audio_proxy_test_suite = {
	.name = "hdmi-audio-proxy",
	.test_cases = hdmi_audio_proxy_test_cases,
};

kunit_test_suite(hdmi_audio_proxy_test_suite);
