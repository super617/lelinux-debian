// SPDX-License-Identifier: GPL-2.0-only
/*
 * Isolated UML KUnit stream detach/reconnect experiment; run only in /tmp tree.
 */
#include <kunit/test.h>
#include <linux/delay.h>
#include <linux/device.h>
#include <linux/err.h>
#include <linux/fs.h>
#include <linux/kthread.h>
#include <linux/platform_device.h>
#include <linux/sched.h>
#include <linux/sched/task.h>
#include <linux/slab.h>
#include <sound/hdmi-codec.h>
#include <sound/pcm.h>
#include <sound/soc.h>
#include <sound/soc-dai.h>

#include "stream-endpoint.h"

#define STREAM_TEST_WAIT_MS		2000
#define STREAM_TEST_NEG_MS		100
#define STREAM_TEST_CPU_NAME		"stream-exp-cpu"
#define STREAM_TEST_CARD_NAME		"stream-exp-card"
#define STREAM_TEST_MAGIC		0x5354524du
#define STREAM_TEST_POISON		0xdeadbeefu

/* Synthetic test-fixture ELDs; not real EDIDs or EDID-derived data. */
static const u8 stream_test_eld_a[32] = {
	[0] = 0x10, [2] = 0x05, [4] = 0x00, [5] = 0x10,
	[7] = 0x01, [20] = 0x09, [21] = 0x04, [22] = 0x01,
	[23] = 0xa0, [24] = 0xa1, [25] = 0xa2, [26] = 0xa3,
	[27] = 0xa4, [28] = 0xa5, [29] = 0xa6, [30] = 0xa7,
	[31] = 0xa8,
};

static const u8 stream_test_eld_b[32] = {
	[0] = 0x10, [2] = 0x05, [4] = 0x00, [5] = 0x10,
	[7] = 0x01, [20] = 0x09, [21] = 0x04, [22] = 0x01,
	[23] = 0xb0, [24] = 0xb1, [25] = 0xb2, [26] = 0xb3,
	[27] = 0xb4, [28] = 0xb5, [29] = 0xb6, [30] = 0xb7,
	[31] = 0xb8,
};

struct mock_provider {
	struct stream_provider base;
	u32 magic;
	const u8 *eld;
	size_t eld_len;
	int startup_ret;
	bool block_get_eld_once;
	atomic_t startup_calls;
	atomic_t shutdown_calls;
	atomic_t prepare_calls;
	atomic_t get_eld_calls;
	atomic_t quiesce_calls;
	atomic_t bad_magic;
	atomic_t calls_after_detach;
	atomic_t active_ops;
	atomic_t completed_ops;
	atomic_t quiesce_while_ops_active;
	atomic_t timed_out;
	atomic_t detached;
	struct completion get_eld_entered;
	struct completion get_eld_release;
	struct completion get_eld_completed;
};

static bool mock_provider_check(struct mock_provider *mp)
{
	if (READ_ONCE(mp->magic) != STREAM_TEST_MAGIC) {
		atomic_inc(&mp->bad_magic);
		return false;
	}
	if (atomic_read(&mp->detached))
		atomic_inc(&mp->calls_after_detach);
	return true;
}

static int mock_provider_startup(struct stream_provider *prov)
{
	struct mock_provider *mp =
		container_of(prov, struct mock_provider, base);

	if (!mock_provider_check(mp))
		return -EIO;
	atomic_inc(&mp->startup_calls);
	return mp->startup_ret;
}

static void mock_provider_shutdown(struct stream_provider *prov)
{
	struct mock_provider *mp =
		container_of(prov, struct mock_provider, base);

	if (!mock_provider_check(mp))
		return;
	atomic_inc(&mp->shutdown_calls);
}

static int mock_provider_prepare(struct stream_provider *prov)
{
	struct mock_provider *mp =
		container_of(prov, struct mock_provider, base);

	if (!mock_provider_check(mp))
		return -EIO;
	atomic_inc(&mp->prepare_calls);
	return 0;
}

static int mock_provider_get_eld(struct stream_provider *prov, u8 *buf,
				 size_t len)
{
	struct mock_provider *mp =
		container_of(prov, struct mock_provider, base);
	size_t copy_len;
	int ret = 0;

	if (!mock_provider_check(mp))
		return -EIO;
	atomic_inc(&mp->get_eld_calls);
	atomic_inc(&mp->active_ops);

	if (mp->block_get_eld_once) {
		mp->block_get_eld_once = false;
		complete(&mp->get_eld_entered);
		if (!wait_for_completion_timeout(&mp->get_eld_release,
				msecs_to_jiffies(STREAM_TEST_WAIT_MS))) {
			atomic_inc(&mp->timed_out);
			ret = -ETIMEDOUT;
			goto out;
		}
	}

	if (!mock_provider_check(mp)) {
		ret = -EIO;
		goto out;
	}
	if (buf && len) {
		memset(buf, 0, len);
		copy_len = min(len, mp->eld_len);
		memcpy(buf, mp->eld, copy_len);
	}

out:
	atomic_dec(&mp->active_ops);
	atomic_inc(&mp->completed_ops);
	complete(&mp->get_eld_completed);
	return ret;
}

static void mock_provider_quiesce(struct stream_provider *prov)
{
	struct mock_provider *mp =
		container_of(prov, struct mock_provider, base);

	if (!mock_provider_check(mp))
		return;
	atomic_inc(&mp->quiesce_calls);
	if (atomic_read(&mp->active_ops))
		atomic_inc(&mp->quiesce_while_ops_active);
}

static const struct stream_provider_ops mock_provider_ops = {
	.startup = mock_provider_startup,
	.shutdown = mock_provider_shutdown,
	.prepare = mock_provider_prepare,
	.get_eld = mock_provider_get_eld,
	.quiesce = mock_provider_quiesce,
};

static void init_mock_provider(struct mock_provider *mp, const u8 *eld,
			       size_t eld_len)
{
	memset(mp, 0, sizeof(*mp));
	mp->base.ops = &mock_provider_ops;
	mp->magic = STREAM_TEST_MAGIC;
	mp->eld = eld;
	mp->eld_len = eld_len;
	atomic_set(&mp->startup_calls, 0);
	atomic_set(&mp->shutdown_calls, 0);
	atomic_set(&mp->prepare_calls, 0);
	atomic_set(&mp->get_eld_calls, 0);
	atomic_set(&mp->quiesce_calls, 0);
	atomic_set(&mp->bad_magic, 0);
	atomic_set(&mp->calls_after_detach, 0);
	atomic_set(&mp->active_ops, 0);
	atomic_set(&mp->completed_ops, 0);
	atomic_set(&mp->quiesce_while_ops_active, 0);
	atomic_set(&mp->timed_out, 0);
	atomic_set(&mp->detached, 0);
	init_completion(&mp->get_eld_entered);
	init_completion(&mp->get_eld_release);
	init_completion(&mp->get_eld_completed);
}

static void poison_mock_provider(struct mock_provider *mp)
{
	atomic_set(&mp->detached, 1);
	WRITE_ONCE(mp->magic, STREAM_TEST_POISON);
}

static int stream_cpu_component_probe_calls;
static int stream_cpu_component_remove_calls;
static int stream_cpu_startup_calls;
static int stream_cpu_shutdown_calls;

static const struct snd_pcm_hardware stream_test_cpu_hw = {
	.info = SNDRV_PCM_INFO_INTERLEAVED | SNDRV_PCM_INFO_BLOCK_TRANSFER,
	.buffer_bytes_max = 128 * 1024,
	.period_bytes_min = 4096,
	.period_bytes_max = 8192,
	.periods_min = 2,
	.periods_max = 128,
};

static int stream_test_cpu_component_probe(struct snd_soc_component *component)
{
	stream_cpu_component_probe_calls++;
	return 0;
}

static int stream_test_cpu_component_open(struct snd_soc_component *component,
					 struct snd_pcm_substream *substream)
{
	return snd_soc_set_runtime_hwparams(substream, &stream_test_cpu_hw);
}

static void stream_test_cpu_component_remove(struct snd_soc_component *component)
{
	stream_cpu_component_remove_calls++;
}

static int stream_test_cpu_startup(struct snd_pcm_substream *substream,
				   struct snd_soc_dai *dai)
{
	stream_cpu_startup_calls++;
	return 0;
}

static void stream_test_cpu_shutdown(struct snd_pcm_substream *substream,
				     struct snd_soc_dai *dai)
{
	stream_cpu_shutdown_calls++;
}

static const struct snd_soc_dai_ops stream_test_cpu_ops = {
	.startup = stream_test_cpu_startup,
	.shutdown = stream_test_cpu_shutdown,
};

static struct snd_soc_dai_driver stream_test_cpu_dai = {
	.name = "test-cpu-dai",
	.playback = {
		.stream_name = "Test CPU Playback",
		.channels_min = 2,
		.channels_max = 2,
		.rates = SNDRV_PCM_RATE_44100 | SNDRV_PCM_RATE_48000,
		.formats = SNDRV_PCM_FMTBIT_S16_LE | SNDRV_PCM_FMTBIT_S24_LE,
	},
	.ops = &stream_test_cpu_ops,
};

static const struct snd_soc_component_driver stream_test_cpu_component = {
	.name = STREAM_TEST_CPU_NAME,
	.probe = stream_test_cpu_component_probe,
	.remove = stream_test_cpu_component_remove,
	.open = stream_test_cpu_component_open,
};

static int stream_test_cpu_pdev_probe(struct platform_device *pdev)
{
	return snd_soc_register_component(&pdev->dev,
					  &stream_test_cpu_component,
					  &stream_test_cpu_dai, 1);
}

static void stream_test_cpu_pdev_remove(struct platform_device *pdev)
{
	snd_soc_unregister_component(&pdev->dev);
}

static struct platform_driver stream_test_cpu_driver = {
	.probe = stream_test_cpu_pdev_probe,
	.remove = stream_test_cpu_pdev_remove,
	.driver = {
		.name = STREAM_TEST_CPU_NAME,
	},
};

struct stream_exp_ctx {
	struct stream_endpoint ep;
	struct mock_provider prov_a;
	struct mock_provider prov_b;
	struct snd_soc_card card;
	struct snd_soc_dai_link link;
	struct snd_soc_dai_link_component cpu_dlc;
	struct snd_soc_dai_link_component codec_dlc;
	struct snd_soc_dai_link_component platform_dlc;
	struct platform_device *card_pdev;
	struct platform_device *cpu_pdev;
	struct platform_device *codec_pdev;
	struct snd_soc_component *codec_comp;
	struct snd_soc_dai *codec_dai;
	struct snd_pcm *pcm;
	struct snd_pcm_substream *substream;
	struct snd_pcm_substream *new_substream;
	struct task_struct *detach_task;
	struct task_struct *open_task;
	struct completion detach_started;
	struct completion detach_done;
	struct completion open_done;
	struct file file;
	int detach_ret;
	int open_ret;
	bool ep_initialized;
	bool card_registered;
	bool cpu_driver_registered;
};

static struct task_struct *spawn_test_thread(int (*fn)(void *), void *data,
					      const char *name)
{
	struct task_struct *task;

	task = kthread_create(fn, data, "%s", name);
	if (IS_ERR(task))
		return task;
	get_task_struct(task);
	wake_up_process(task);
	return task;
}

static void stop_test_thread(struct task_struct **task)
{
	struct task_struct *t = *task;

	if (!t)
		return;
	*task = NULL;
	if (!IS_ERR(t))
		kthread_stop_put(t);
}

static int detach_thread(void *data)
{
	struct stream_exp_ctx *c = data;

	complete(&c->detach_started);
	c->detach_ret = stream_endpoint_detach(&c->ep);
	complete(&c->detach_done);
	wake_up_all(&c->ep.drain_wq);
	return 0;
}

static int open_thread(void *data)
{
	struct stream_exp_ctx *c = data;

	c->open_ret = snd_pcm_open_substream(c->pcm,
					     SNDRV_PCM_STREAM_PLAYBACK,
					     &c->file, &c->substream);
	complete(&c->open_done);
	return 0;
}

static void stream_exp_cleanup(void *data)
{
	struct stream_exp_ctx *c = data;

	complete_all(&c->prov_a.get_eld_release);
	complete_all(&c->prov_b.get_eld_release);
	stop_test_thread(&c->open_task);
	stop_test_thread(&c->detach_task);
	if (c->new_substream) {
		snd_pcm_release_substream(c->new_substream);
		c->new_substream = NULL;
	}
	if (c->substream) {
		snd_pcm_release_substream(c->substream);
		c->substream = NULL;
	}
	if (c->card_registered) {
		snd_soc_unregister_card(&c->card);
		c->card_registered = false;
	}
	if (!IS_ERR_OR_NULL(c->cpu_pdev)) {
		platform_device_unregister(c->cpu_pdev);
		c->cpu_pdev = NULL;
	}
	if (c->cpu_driver_registered) {
		platform_driver_unregister(&stream_test_cpu_driver);
		c->cpu_driver_registered = false;
	}
	if (!IS_ERR_OR_NULL(c->codec_pdev)) {
		platform_device_unregister(c->codec_pdev);
		c->codec_pdev = NULL;
	}
	if (!IS_ERR_OR_NULL(c->card_pdev)) {
		platform_device_unregister(c->card_pdev);
		c->card_pdev = NULL;
	}
	if (c->ep_initialized) {
		stream_endpoint_destroy(&c->ep);
		c->ep_initialized = false;
	}
}

static int stream_exp_setup_card(struct kunit *test, struct stream_exp_ctx *c)
{
	struct hdmi_codec_pdata pdata = {
		.ops = &stream_endpoint_codec_ops,
		.i2s = 1,
		.no_i2s_capture = true,
		.max_i2s_channels = 2,
		.data = &c->ep,
	};
	struct snd_soc_dai *dai;
	int ret;

	stream_cpu_component_probe_calls = 0;
	stream_cpu_component_remove_calls = 0;
	stream_cpu_startup_calls = 0;
	stream_cpu_shutdown_calls = 0;

	c->file.f_flags = O_RDWR;

	c->card_pdev = platform_device_register_simple(STREAM_TEST_CARD_NAME,
						       PLATFORM_DEVID_NONE,
						       NULL, 0);
	if (IS_ERR_OR_NULL(c->card_pdev))
		return c->card_pdev ? PTR_ERR(c->card_pdev) : -ENOMEM;

	ret = platform_driver_register(&stream_test_cpu_driver);
	if (ret)
		return ret;
	c->cpu_driver_registered = true;

	c->cpu_pdev = platform_device_register_simple(STREAM_TEST_CPU_NAME,
						       PLATFORM_DEVID_NONE,
						       NULL, 0);
	if (IS_ERR_OR_NULL(c->cpu_pdev))
		return c->cpu_pdev ? PTR_ERR(c->cpu_pdev) : -ENOMEM;

	c->codec_pdev = platform_device_register_data(NULL,
						       HDMI_CODEC_DRV_NAME,
						       PLATFORM_DEVID_AUTO,
						       &pdata,
						       sizeof(pdata));
	if (IS_ERR_OR_NULL(c->codec_pdev))
		return c->codec_pdev ? PTR_ERR(c->codec_pdev) : -ENOMEM;
	if (!c->codec_pdev->dev.driver)
		return -ENODEV;

	c->codec_comp = snd_soc_lookup_component(&c->codec_pdev->dev, NULL);
	if (!c->codec_comp)
		return -ENODEV;
	if (list_empty(&c->codec_comp->dai_list))
		return -ENODEV;
	dai = list_first_entry(&c->codec_comp->dai_list, struct snd_soc_dai,
			       list);
	c->codec_dai = dai;

	c->cpu_dlc.name = STREAM_TEST_CPU_NAME;
	c->cpu_dlc.dai_name = "test-cpu-dai";
	c->codec_dlc.name = c->codec_comp->name;
	c->codec_dlc.dai_name = "i2s-hifi";
	c->platform_dlc = snd_soc_dummy_dlc;
	c->link.name = "stream-exp-link";
	c->link.stream_name = "Stream Exp Playback";
	c->link.cpus = &c->cpu_dlc;
	c->link.num_cpus = 1;
	c->link.codecs = &c->codec_dlc;
	c->link.num_codecs = 1;
	c->link.platforms = &c->platform_dlc;
	c->link.num_platforms = 1;
	c->link.playback_only = 1;
	c->card.name = STREAM_TEST_CARD_NAME;
	c->card.driver_name = STREAM_TEST_CARD_NAME;
	c->card.dev = &c->card_pdev->dev;
	c->card.owner = THIS_MODULE;
	c->card.dai_link = &c->link;
	c->card.num_links = 1;

	ret = snd_soc_register_card(&c->card);
	if (!ret)
		c->card_registered = true;
	if (ret)
		return ret;
	if (!snd_soc_card_is_instantiated(&c->card) || !c->card.snd_card)
		return -ENODEV;
	{
		struct snd_soc_pcm_runtime *rtd =
			snd_soc_get_pcm_runtime(&c->card, &c->link);
		if (!rtd || !rtd->pcm)
			return -ENODEV;
		c->pcm = rtd->pcm;
	}
	KUNIT_EXPECT_STREQ(test, c->codec_dai->driver->name, "i2s-hifi");
	return 0;
}

static void stream_experiment_endpoint_model_test(struct kunit *test)
{
	struct stream_exp_ctx *c;
	u8 eld_buf[32];
	u32 gen_a, gen_b;
	int ret;

	c = kunit_kzalloc(test, sizeof(*c), GFP_KERNEL);
	KUNIT_ASSERT_NOT_NULL(test, c);
	ret = kunit_add_action_or_reset(test, stream_exp_cleanup, c);
	KUNIT_ASSERT_EQ(test, ret, 0);

	stream_endpoint_init(&c->ep);
	c->ep_initialized = true;
	init_mock_provider(&c->prov_a, stream_test_eld_a,
			   sizeof(stream_test_eld_a));
	init_mock_provider(&c->prov_b, stream_test_eld_b,
			   sizeof(stream_test_eld_b));

	KUNIT_ASSERT_EQ(test,
		stream_endpoint_codec_ops.audio_startup(NULL, &c->ep),
		-ENODEV);
	KUNIT_ASSERT_EQ(test, stream_endpoint_attach(&c->ep,
						      &c->prov_a.base), 0);
	gen_a = c->ep.generation;

	KUNIT_ASSERT_EQ(test,
		stream_endpoint_codec_ops.audio_startup(NULL, &c->ep), 0);
	KUNIT_EXPECT_TRUE(test, c->ep.stream_active);
	KUNIT_EXPECT_PTR_EQ(test, c->ep.owner_provider, &c->prov_a.base);
	KUNIT_EXPECT_EQ(test, c->ep.owner_generation, gen_a);
	KUNIT_EXPECT_EQ(test,
		stream_endpoint_codec_ops.audio_startup(NULL, &c->ep),
		-EBUSY);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.startup_calls), 1);

	memset(eld_buf, 0xa5, sizeof(eld_buf));
	KUNIT_ASSERT_EQ(test,
		stream_endpoint_codec_ops.get_eld(NULL, &c->ep, eld_buf,
						  sizeof(eld_buf)), 0);
	KUNIT_EXPECT_EQ(test, memcmp(eld_buf, stream_test_eld_a,
				     sizeof(eld_buf)), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.get_eld_calls), 1);

	stream_endpoint_codec_ops.audio_shutdown(NULL, &c->ep);
	KUNIT_EXPECT_FALSE(test, c->ep.stream_active);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.shutdown_calls), 1);

	KUNIT_ASSERT_EQ(test,
		stream_endpoint_codec_ops.audio_startup(NULL, &c->ep), 0);
	KUNIT_ASSERT_EQ(test, stream_endpoint_detach(&c->ep), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.quiesce_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.quiesce_while_ops_active),
			0);
	KUNIT_EXPECT_TRUE(test, c->ep.stream_active);
	KUNIT_EXPECT_TRUE(test, c->ep.owner_tombstoned);
	KUNIT_EXPECT_PTR_EQ(test, c->ep.owner_provider, &c->prov_a.base);
	poison_mock_provider(&c->prov_a);

	KUNIT_ASSERT_EQ(test, stream_endpoint_attach(&c->ep,
						      &c->prov_b.base), 0);
	gen_b = c->ep.generation;
	KUNIT_EXPECT_GT(test, gen_b, gen_a);
	KUNIT_EXPECT_EQ(test,
		stream_endpoint_codec_ops.audio_startup(NULL, &c->ep),
		-EBUSY);

	memset(eld_buf, 0xa5, sizeof(eld_buf));
	KUNIT_EXPECT_EQ(test,
		stream_endpoint_codec_ops.get_eld(NULL, &c->ep, eld_buf,
						  sizeof(eld_buf)), -ENODEV);
	KUNIT_EXPECT_EQ(test, eld_buf[0], 0xa5);
	KUNIT_EXPECT_EQ(test, eld_buf[31], 0xa5);

	stream_endpoint_codec_ops.audio_shutdown(NULL, &c->ep);
	KUNIT_EXPECT_FALSE(test, c->ep.stream_active);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.shutdown_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.shutdown_calls), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.bad_magic), 0);

	KUNIT_ASSERT_EQ(test,
		stream_endpoint_codec_ops.audio_startup(NULL, &c->ep), 0);
	KUNIT_EXPECT_PTR_EQ(test, c->ep.owner_provider, &c->prov_b.base);
	KUNIT_EXPECT_EQ(test, c->ep.owner_generation, gen_b);
	memset(eld_buf, 0xa5, sizeof(eld_buf));
	KUNIT_ASSERT_EQ(test,
		stream_endpoint_codec_ops.get_eld(NULL, &c->ep, eld_buf,
						  sizeof(eld_buf)), 0);
	KUNIT_EXPECT_EQ(test, memcmp(eld_buf, stream_test_eld_b,
				     sizeof(eld_buf)), 0);
	stream_endpoint_codec_ops.audio_shutdown(NULL, &c->ep);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.shutdown_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.shutdown_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.bad_magic), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.calls_after_detach), 0);
	KUNIT_ASSERT_EQ(test, stream_endpoint_detach(&c->ep), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.quiesce_calls), 1);
}

static void stream_experiment_hdmi_asoc_detach_reconnect_test(struct kunit *test)
{
	struct stream_exp_ctx *c;
	struct snd_pcm_substream *dup = NULL;
	struct snd_pcm_substream probe = {
		.stream = SNDRV_PCM_STREAM_PLAYBACK,
	};
	struct file dup_file = { .f_flags = O_RDWR };
	u8 eld_buf[32];
	u32 gen_a, gen_b;
	long wait_ret;
	int ret;

	c = kunit_kzalloc(test, sizeof(*c), GFP_KERNEL);
	KUNIT_ASSERT_NOT_NULL(test, c);
	ret = kunit_add_action_or_reset(test, stream_exp_cleanup, c);
	KUNIT_ASSERT_EQ(test, ret, 0);

	stream_endpoint_init(&c->ep);
	c->ep_initialized = true;
	init_mock_provider(&c->prov_a, stream_test_eld_a,
			   sizeof(stream_test_eld_a));
	init_mock_provider(&c->prov_b, stream_test_eld_b,
			   sizeof(stream_test_eld_b));
	init_completion(&c->detach_started);
	init_completion(&c->detach_done);
	init_completion(&c->open_done);

	KUNIT_ASSERT_EQ(test, stream_exp_setup_card(test, c), 0);
	KUNIT_ASSERT_EQ(test, stream_endpoint_attach(&c->ep,
						      &c->prov_a.base), 0);
	gen_a = c->ep.generation;

	c->prov_a.block_get_eld_once = true;
	c->open_task = spawn_test_thread(open_thread, c, "stream-open");
	KUNIT_ASSERT_FALSE(test, IS_ERR_OR_NULL(c->open_task));
	KUNIT_ASSERT_GT(test, wait_for_completion_timeout(
		&c->prov_a.get_eld_entered,
		msecs_to_jiffies(STREAM_TEST_WAIT_MS)), 0);

	c->detach_task = spawn_test_thread(detach_thread, c, "stream-detach");
	KUNIT_ASSERT_FALSE(test, IS_ERR_OR_NULL(c->detach_task));
	KUNIT_ASSERT_GT(test, wait_for_completion_timeout(
		&c->detach_started,
		msecs_to_jiffies(STREAM_TEST_WAIT_MS)), 0);

	wait_ret = wait_event_timeout(c->ep.drain_wq,
		stream_endpoint_get_state(&c->ep) == STREAM_ENDPOINT_DRAINING ||
		completion_done(&c->detach_done),
		msecs_to_jiffies(STREAM_TEST_WAIT_MS));
	KUNIT_ASSERT_GT(test, wait_ret, 0);
	KUNIT_ASSERT_EQ(test, wait_for_completion_timeout(&c->detach_done,
		msecs_to_jiffies(STREAM_TEST_NEG_MS)), 0);
	KUNIT_EXPECT_EQ(test, stream_endpoint_get_state(&c->ep),
			STREAM_ENDPOINT_DRAINING);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.quiesce_calls), 0);

	KUNIT_EXPECT_EQ(test, stream_endpoint_attach(&c->ep,
						      &c->prov_b.base), -EBUSY);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.startup_calls), 0);
	memset(eld_buf, 0xa5, sizeof(eld_buf));
	KUNIT_EXPECT_EQ(test,
		stream_endpoint_codec_ops.get_eld(NULL, &c->ep, eld_buf,
						  sizeof(eld_buf)), -ENODEV);
	KUNIT_EXPECT_EQ(test, eld_buf[0], 0xa5);
	KUNIT_EXPECT_EQ(test, eld_buf[31], 0xa5);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.get_eld_calls), 1);

	complete(&c->prov_a.get_eld_release);
	KUNIT_ASSERT_GT(test, wait_for_completion_timeout(
		&c->prov_a.get_eld_completed,
		msecs_to_jiffies(STREAM_TEST_WAIT_MS)), 0);
	KUNIT_ASSERT_GT(test, wait_for_completion_timeout(
		&c->open_done, msecs_to_jiffies(STREAM_TEST_WAIT_MS)), 0);
	KUNIT_ASSERT_GT(test, wait_for_completion_timeout(
		&c->detach_done, msecs_to_jiffies(STREAM_TEST_WAIT_MS)), 0);
	stop_test_thread(&c->open_task);
	stop_test_thread(&c->detach_task);

	KUNIT_ASSERT_EQ(test, c->open_ret, 0);
	KUNIT_ASSERT_NOT_NULL(test, c->substream);
	KUNIT_EXPECT_EQ(test, c->detach_ret, 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.quiesce_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.quiesce_while_ops_active),
			0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.timed_out), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.startup_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.get_eld_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.shutdown_calls), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.shutdown_calls), 0);
	KUNIT_EXPECT_TRUE(test, c->ep.stream_active);
	KUNIT_EXPECT_TRUE(test, c->ep.owner_tombstoned);
	KUNIT_EXPECT_PTR_EQ(test, c->ep.owner_provider, &c->prov_a.base);
	KUNIT_EXPECT_EQ(test, c->ep.owner_generation, gen_a);
	KUNIT_EXPECT_EQ(test, stream_endpoint_get_state(&c->ep),
			STREAM_ENDPOINT_EMPTY);
	poison_mock_provider(&c->prov_a);

	KUNIT_ASSERT_EQ(test, stream_endpoint_attach(&c->ep,
						      &c->prov_b.base), 0);
	gen_b = c->ep.generation;
	KUNIT_EXPECT_GT(test, gen_b, gen_a);

	dup = NULL;
	ret = snd_pcm_open_substream(c->pcm, SNDRV_PCM_STREAM_PLAYBACK,
				     &dup_file, &dup);
	KUNIT_EXPECT_EQ(test, ret, -EAGAIN);
	KUNIT_EXPECT_NULL(test, dup);
	if (dup)
		snd_pcm_release_substream(dup);

	ret = snd_soc_dai_startup(c->codec_dai, &probe);
	KUNIT_EXPECT_EQ(test, ret, -EINVAL);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.startup_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.startup_calls), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.get_eld_calls), 0);

	snd_pcm_release_substream(c->substream);
	c->substream = NULL;
	KUNIT_EXPECT_FALSE(test, c->ep.stream_active);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.shutdown_calls), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.shutdown_calls), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.bad_magic), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.calls_after_detach), 0);

	ret = snd_pcm_open_substream(c->pcm, SNDRV_PCM_STREAM_PLAYBACK,
				     &c->file, &c->new_substream);
	KUNIT_ASSERT_EQ(test, ret, 0);
	KUNIT_ASSERT_NOT_NULL(test, c->new_substream);
	KUNIT_EXPECT_TRUE(test, c->ep.stream_active);
	KUNIT_EXPECT_PTR_EQ(test, c->ep.owner_provider, &c->prov_b.base);
	KUNIT_EXPECT_EQ(test, c->ep.owner_generation, gen_b);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.startup_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.get_eld_calls), 1);

	memset(eld_buf, 0xa5, sizeof(eld_buf));
	KUNIT_ASSERT_EQ(test,
		stream_endpoint_codec_ops.get_eld(NULL, &c->ep, eld_buf,
						  sizeof(eld_buf)), 0);
	KUNIT_EXPECT_EQ(test, memcmp(eld_buf, stream_test_eld_b,
				     sizeof(eld_buf)), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.get_eld_calls), 2);

	snd_pcm_release_substream(c->new_substream);
	c->new_substream = NULL;
	KUNIT_EXPECT_FALSE(test, c->ep.stream_active);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.shutdown_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.shutdown_calls), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.bad_magic), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_a.calls_after_detach), 0);

	KUNIT_ASSERT_EQ(test, stream_endpoint_detach(&c->ep), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.quiesce_calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&c->prov_b.quiesce_while_ops_active),
			0);
	KUNIT_EXPECT_EQ(test, stream_cpu_startup_calls, 2);
	KUNIT_EXPECT_EQ(test, stream_cpu_shutdown_calls, 2);
}

static struct kunit_case stream_experiment_test_cases[] = {
	KUNIT_CASE(stream_experiment_endpoint_model_test),
	KUNIT_CASE(stream_experiment_hdmi_asoc_detach_reconnect_test),
	{}
};

static struct kunit_suite stream_experiment_test_suite = {
	.name = "stream-experiment",
	.test_cases = stream_experiment_test_cases,
};

kunit_test_suite(stream_experiment_test_suite);

MODULE_LICENSE("GPL");
