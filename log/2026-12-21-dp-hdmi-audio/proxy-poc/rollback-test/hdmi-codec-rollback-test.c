// SPDX-License-Identifier: GPL-2.0-only
/*
 * Isolated KUnit A/B test for hdmi-codec startup failure rollback.
 * Run only against a /tmp copy of the pinned kernel tree.
 */
#include <kunit/test.h>
#include <linux/device.h>
#include <linux/err.h>
#include <linux/init.h>
#include <linux/kstrtox.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <sound/hdmi-codec.h>
#include <sound/pcm.h>
#include <sound/soc.h>
#include <sound/soc-component.h>
#include <sound/soc-dai.h>

static int hdmi_rollback_expected_shutdown;

static int __init hdmi_rollback_cmdline_setup(char *str)
{
	int value;

	if (!kstrtoint(str, 0, &value))
		hdmi_rollback_expected_shutdown = value;
	return 1;
}
__setup("hdmi_rollback_expected_shutdown=", hdmi_rollback_cmdline_setup);

static int mock_data;
static int mock_audio_startup_ret;
static int mock_get_eld_ret;
static int mock_audio_startup_calls;
static int mock_audio_shutdown_calls;
static int mock_get_eld_calls;

static int mock_audio_startup(struct device *dev, void *data)
{
	(void)dev;
	(void)data;
	mock_audio_startup_calls++;
	return mock_audio_startup_ret;
}

static void mock_audio_shutdown(struct device *dev, void *data)
{
	(void)dev;
	(void)data;
	mock_audio_shutdown_calls++;
}

static int mock_prepare(struct device *dev, void *data,
			struct hdmi_codec_daifmt *fmt,
			struct hdmi_codec_params *hparms)
{
	(void)dev;
	(void)data;
	(void)fmt;
	(void)hparms;
	return 0;
}

static int mock_get_eld(struct device *dev, void *data, uint8_t *buf,
			size_t len)
{
	(void)dev;
	(void)data;
	(void)buf;
	(void)len;
	mock_get_eld_calls++;
	return mock_get_eld_ret;
}

static const struct hdmi_codec_ops hdmi_rollback_ops = {
	.audio_startup = mock_audio_startup,
	.prepare = mock_prepare,
	.audio_shutdown = mock_audio_shutdown,
	.get_eld = mock_get_eld,
};

static const struct hdmi_codec_ops hdmi_rollback_no_eld_ops = {
	.audio_startup = mock_audio_startup,
	.prepare = mock_prepare,
	.audio_shutdown = mock_audio_shutdown,
};

struct hdmi_rollback_ctx {
	struct platform_device *pdev;
	struct snd_soc_component *component;
	struct snd_soc_dai *dai;
	struct snd_pcm_substream substream;
	struct hdmi_codec_pdata pdata;
};

static void hdmi_rollback_cleanup(void *data)
{
	struct hdmi_rollback_ctx *ctx = data;

	if (!IS_ERR_OR_NULL(ctx->pdev)) {
		platform_device_unregister(ctx->pdev);
		ctx->pdev = NULL;
	}
}

static struct hdmi_rollback_ctx *hdmi_rollback_setup(struct kunit *test,
						     bool with_get_eld)
{
	struct hdmi_rollback_ctx *ctx;
	int ret;

	mock_audio_startup_ret = 0;
	mock_get_eld_ret = 0;
	mock_audio_startup_calls = 0;
	mock_audio_shutdown_calls = 0;
	mock_get_eld_calls = 0;

	ctx = kunit_kzalloc(test, sizeof(*ctx), GFP_KERNEL);
	if (!ctx)
		return NULL;

	ret = kunit_add_action_or_reset(test, hdmi_rollback_cleanup, ctx);
	if (ret)
		return NULL;

	ctx->pdata.ops = with_get_eld ? &hdmi_rollback_ops :
				      &hdmi_rollback_no_eld_ops;
	ctx->pdata.i2s = 1;
	ctx->pdata.max_i2s_channels = 2;
	ctx->pdata.data = &mock_data;

	ctx->pdev = platform_device_register_data(NULL, HDMI_CODEC_DRV_NAME,
						  PLATFORM_DEVID_AUTO,
						  &ctx->pdata,
						  sizeof(ctx->pdata));
	if (IS_ERR(ctx->pdev))
		return ctx;

	ctx->substream.stream = SNDRV_PCM_STREAM_PLAYBACK;

	if (!ctx->pdev->dev.driver)
		return ctx;

	ctx->component = snd_soc_lookup_component(&ctx->pdev->dev, NULL);
	if (!ctx->component)
		return ctx;

	if (!list_empty(&ctx->component->dai_list))
		ctx->dai = list_first_entry(&ctx->component->dai_list,
					    struct snd_soc_dai, list);

	return ctx;
}

static void hdmi_codec_rollback_get_eld_failure_test(struct kunit *test)
{
	struct hdmi_rollback_ctx *ctx;
	int ret;

	ctx = hdmi_rollback_setup(test, true);
	KUNIT_ASSERT_NOT_NULL(test, ctx);
	KUNIT_ASSERT_NOT_ERR_OR_NULL(test, ctx->pdev);
	KUNIT_ASSERT_NOT_NULL(test, ctx->pdev->dev.driver);
	KUNIT_ASSERT_NOT_NULL(test, ctx->component);
	KUNIT_ASSERT_EQ(test, ctx->component->num_dai, 1);
	KUNIT_ASSERT_NOT_NULL(test, ctx->dai);
	KUNIT_EXPECT_PTR_EQ(test, ctx->dai->dev, &ctx->pdev->dev);
	KUNIT_EXPECT_PTR_EQ(test, ctx->dai->component, ctx->component);
	KUNIT_EXPECT_STREQ(test, ctx->dai->driver->name, "i2s-hifi");

	mock_audio_startup_ret = 0;
	mock_get_eld_ret = -ENODATA;

	ret = snd_soc_dai_startup(ctx->dai, &ctx->substream);
	KUNIT_EXPECT_EQ(test, ret, -ENODATA);
	KUNIT_EXPECT_EQ(test, mock_audio_startup_calls, 1);
	KUNIT_EXPECT_EQ(test, mock_get_eld_calls, 1);
	kunit_info(test,
		   "get_eld_failure expected_shutdown=%d observed_shutdown_after_startup=%d\n",
		   hdmi_rollback_expected_shutdown, mock_audio_shutdown_calls);
	KUNIT_EXPECT_EQ(test, mock_audio_shutdown_calls,
			hdmi_rollback_expected_shutdown);
	KUNIT_EXPECT_NULL(test, ctx->dai->mark_startup);

	snd_soc_dai_shutdown(ctx->dai, &ctx->substream, 1);
	kunit_info(test,
		   "get_eld_failure after_asoc_rollback shutdown=%d\n",
		   mock_audio_shutdown_calls);
	KUNIT_EXPECT_EQ(test, mock_audio_shutdown_calls,
			hdmi_rollback_expected_shutdown);
	KUNIT_EXPECT_NULL(test, ctx->dai->mark_startup);
}

static void hdmi_codec_rollback_audio_startup_failure_test(struct kunit *test)
{
	struct hdmi_rollback_ctx *ctx;
	int ret;

	ctx = hdmi_rollback_setup(test, true);
	KUNIT_ASSERT_NOT_NULL(test, ctx);
	KUNIT_ASSERT_NOT_ERR_OR_NULL(test, ctx->pdev);
	KUNIT_ASSERT_NOT_NULL(test, ctx->pdev->dev.driver);
	KUNIT_ASSERT_NOT_NULL(test, ctx->component);
	KUNIT_ASSERT_NOT_NULL(test, ctx->dai);

	mock_audio_startup_ret = -EIO;
	mock_get_eld_ret = 0;

	ret = snd_soc_dai_startup(ctx->dai, &ctx->substream);
	KUNIT_EXPECT_EQ(test, ret, -EIO);
	KUNIT_EXPECT_EQ(test, mock_audio_startup_calls, 1);
	KUNIT_EXPECT_EQ(test, mock_get_eld_calls, 0);
	KUNIT_EXPECT_EQ(test, mock_audio_shutdown_calls, 0);
	KUNIT_EXPECT_NULL(test, ctx->dai->mark_startup);

	snd_soc_dai_shutdown(ctx->dai, &ctx->substream, 1);
	KUNIT_EXPECT_EQ(test, mock_audio_shutdown_calls, 0);
	KUNIT_EXPECT_NULL(test, ctx->dai->mark_startup);
}

static void hdmi_codec_rollback_success_no_eld_test(struct kunit *test)
{
	struct hdmi_rollback_ctx *ctx;
	int ret;

	ctx = hdmi_rollback_setup(test, false);
	KUNIT_ASSERT_NOT_NULL(test, ctx);
	KUNIT_ASSERT_NOT_ERR_OR_NULL(test, ctx->pdev);
	KUNIT_ASSERT_NOT_NULL(test, ctx->pdev->dev.driver);
	KUNIT_ASSERT_NOT_NULL(test, ctx->component);
	KUNIT_ASSERT_NOT_NULL(test, ctx->dai);

	ret = snd_soc_dai_startup(ctx->dai, &ctx->substream);
	KUNIT_EXPECT_EQ(test, ret, 0);
	KUNIT_EXPECT_EQ(test, mock_audio_startup_calls, 1);
	KUNIT_EXPECT_EQ(test, mock_get_eld_calls, 0);
	KUNIT_EXPECT_EQ(test, mock_audio_shutdown_calls, 0);
	KUNIT_EXPECT_PTR_EQ(test, ctx->dai->mark_startup, &ctx->substream);

	snd_soc_dai_shutdown(ctx->dai, &ctx->substream, 0);
	KUNIT_EXPECT_EQ(test, mock_audio_shutdown_calls, 1);
	KUNIT_EXPECT_NULL(test, ctx->dai->mark_startup);
}

static struct kunit_case hdmi_codec_rollback_test_cases[] = {
	KUNIT_CASE(hdmi_codec_rollback_get_eld_failure_test),
	KUNIT_CASE(hdmi_codec_rollback_audio_startup_failure_test),
	KUNIT_CASE(hdmi_codec_rollback_success_no_eld_test),
	{ }
};

static struct kunit_suite hdmi_codec_rollback_test_suite = {
	.name = "hdmi-codec-rollback",
	.test_cases = hdmi_codec_rollback_test_cases,
};

kunit_test_suite(hdmi_codec_rollback_test_suite);
