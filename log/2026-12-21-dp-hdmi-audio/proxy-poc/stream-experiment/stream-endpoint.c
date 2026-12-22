// SPDX-License-Identifier: GPL-2.0-only
/* Isolated synthetic stream endpoint model (experiment, not production). */
#include <linux/device.h>
#include <linux/errno.h>
#include <linux/jiffies.h>
#include <linux/kernel.h>

#include "stream-endpoint.h"

void stream_endpoint_init(struct stream_endpoint *ep)
{
	mutex_init(&ep->lock);
	ep->state = STREAM_ENDPOINT_EMPTY;
	ep->provider = NULL;
	ep->generation = 0;
	atomic_set(&ep->in_flight, 0);
	init_waitqueue_head(&ep->drain_wq);
	ep->stream_active = false;
	ep->owner_provider = NULL;
	ep->owner_generation = 0;
	ep->owner_tombstoned = false;
}

enum stream_endpoint_state stream_endpoint_get_state(struct stream_endpoint *ep)
{
	enum stream_endpoint_state state;

	mutex_lock(&ep->lock);
	state = ep->state;
	mutex_unlock(&ep->lock);
	return state;
}

int stream_endpoint_attach(struct stream_endpoint *ep,
			   struct stream_provider *prov)
{
	if (!ep || !prov || !prov->ops || !prov->ops->startup ||
	    !prov->ops->shutdown || !prov->ops->prepare ||
	    !prov->ops->get_eld || !prov->ops->quiesce)
		return -EINVAL;

	mutex_lock(&ep->lock);
	if (ep->state != STREAM_ENDPOINT_EMPTY) {
		mutex_unlock(&ep->lock);
		return -EBUSY;
	}
	ep->provider = prov;
	ep->generation++;
	ep->state = STREAM_ENDPOINT_ATTACHED;
	mutex_unlock(&ep->lock);
	return 0;
}

int stream_endpoint_detach(struct stream_endpoint *ep)
{
	struct stream_provider *prov;
	u32 detach_generation;
	long timeout;

	if (!ep)
		return -EINVAL;

	mutex_lock(&ep->lock);
	if (ep->state == STREAM_ENDPOINT_EMPTY) {
		mutex_unlock(&ep->lock);
		return -ENODEV;
	}
	if (ep->state == STREAM_ENDPOINT_DRAINING) {
		mutex_unlock(&ep->lock);
		return -EBUSY;
	}
	prov = ep->provider;
	detach_generation = ep->generation;
	ep->state = STREAM_ENDPOINT_DRAINING;
	mutex_unlock(&ep->lock);
	wake_up_all(&ep->drain_wq);

	timeout = wait_event_timeout(ep->drain_wq,
			atomic_read(&ep->in_flight) == 0,
			msecs_to_jiffies(STREAM_ENDPOINT_DRAIN_TIMEOUT_MS));
	if (!timeout)
		return -ETIMEDOUT;

	prov->ops->quiesce(prov);

	mutex_lock(&ep->lock);
	if (ep->stream_active && ep->owner_provider == prov &&
	    ep->owner_generation == detach_generation)
		ep->owner_tombstoned = true;
	ep->provider = NULL;
	ep->state = STREAM_ENDPOINT_EMPTY;
	ep->generation++;
	mutex_unlock(&ep->lock);
	wake_up_all(&ep->drain_wq);
	return 0;
}

void stream_endpoint_destroy(struct stream_endpoint *ep)
{
	if (!ep)
		return;

	mutex_lock(&ep->lock);
	ep->provider = NULL;
	ep->state = STREAM_ENDPOINT_EMPTY;
	ep->stream_active = false;
	ep->owner_provider = NULL;
	ep->owner_generation = 0;
	ep->owner_tombstoned = false;
	mutex_unlock(&ep->lock);
}

static int stream_endpoint_audio_startup(struct device *dev, void *data)
{
	struct stream_endpoint *ep = data;
	struct stream_provider *prov;
	u32 generation;
	int ret;

	if (!ep)
		return -EINVAL;

	mutex_lock(&ep->lock);
	if (ep->state != STREAM_ENDPOINT_ATTACHED || !ep->provider) {
		mutex_unlock(&ep->lock);
		return -ENODEV;
	}
	if (ep->stream_active) {
		mutex_unlock(&ep->lock);
		return -EBUSY;
	}
	prov = ep->provider;
	generation = ep->generation;
	ep->stream_active = true;
	ep->owner_provider = prov;
	ep->owner_generation = generation;
	ep->owner_tombstoned = false;
	atomic_inc(&ep->in_flight);
	mutex_unlock(&ep->lock);

	ret = prov->ops->startup(prov);

	mutex_lock(&ep->lock);
	if (ret) {
		ep->stream_active = false;
		ep->owner_provider = NULL;
		ep->owner_generation = 0;
	}
	atomic_dec(&ep->in_flight);
	wake_up_all(&ep->drain_wq);
	mutex_unlock(&ep->lock);
	return ret;
}

static void stream_endpoint_audio_shutdown(struct device *dev, void *data)
{
	struct stream_endpoint *ep = data;
	struct stream_provider *target = NULL;

	if (!ep)
		return;

	mutex_lock(&ep->lock);
	if (!ep->stream_active) {
		mutex_unlock(&ep->lock);
		return;
	}
	if (ep->state == STREAM_ENDPOINT_ATTACHED && ep->provider &&
	    ep->provider == ep->owner_provider &&
	    ep->generation == ep->owner_generation) {
		target = ep->owner_provider;
		atomic_inc(&ep->in_flight);
	} else {
		ep->owner_tombstoned = true;
	}
	if (!target) {
		ep->stream_active = false;
		ep->owner_provider = NULL;
		ep->owner_generation = 0;
		mutex_unlock(&ep->lock);
		return;
	}
	mutex_unlock(&ep->lock);

	target->ops->shutdown(target);

	mutex_lock(&ep->lock);
	ep->stream_active = false;
	ep->owner_provider = NULL;
	ep->owner_generation = 0;
	atomic_dec(&ep->in_flight);
	wake_up_all(&ep->drain_wq);
	mutex_unlock(&ep->lock);
}

static int stream_endpoint_prepare(struct device *dev, void *data,
				   struct hdmi_codec_daifmt *fmt,
				   struct hdmi_codec_params *params)
{
	struct stream_endpoint *ep = data;
	struct stream_provider *prov;
	int ret;

	if (!ep)
		return -EINVAL;

	mutex_lock(&ep->lock);
	if (ep->state != STREAM_ENDPOINT_ATTACHED || !ep->provider ||
	    !ep->stream_active || ep->owner_provider != ep->provider ||
	    ep->owner_generation != ep->generation) {
		mutex_unlock(&ep->lock);
		return -ENODEV;
	}
	prov = ep->provider;
	atomic_inc(&ep->in_flight);
	mutex_unlock(&ep->lock);

	ret = prov->ops->prepare(prov);

	mutex_lock(&ep->lock);
	atomic_dec(&ep->in_flight);
	wake_up_all(&ep->drain_wq);
	mutex_unlock(&ep->lock);
	return ret;
}

static int stream_endpoint_get_eld(struct device *dev, void *data,
				   uint8_t *buf, size_t len)
{
	struct stream_endpoint *ep = data;
	struct stream_provider *prov;
	int ret;

	if (!ep || !buf)
		return -EINVAL;

	mutex_lock(&ep->lock);
	if (ep->state != STREAM_ENDPOINT_ATTACHED || !ep->provider ||
	    !ep->stream_active || ep->owner_provider != ep->provider ||
	    ep->owner_generation != ep->generation) {
		mutex_unlock(&ep->lock);
		return -ENODEV;
	}
	prov = ep->provider;
	atomic_inc(&ep->in_flight);
	mutex_unlock(&ep->lock);

	ret = prov->ops->get_eld(prov, buf, len);

	mutex_lock(&ep->lock);
	atomic_dec(&ep->in_flight);
	wake_up_all(&ep->drain_wq);
	mutex_unlock(&ep->lock);
	return ret;
}

static int stream_endpoint_hook_plugged_cb(struct device *dev, void *data,
					   hdmi_codec_plugged_cb fn,
					   struct device *codec_dev)
{
	if (fn && codec_dev)
		fn(codec_dev, false);
	return 0;
}

const struct hdmi_codec_ops stream_endpoint_codec_ops = {
	.audio_startup = stream_endpoint_audio_startup,
	.audio_shutdown = stream_endpoint_audio_shutdown,
	.prepare = stream_endpoint_prepare,
	.get_eld = stream_endpoint_get_eld,
	.hook_plugged_cb = stream_endpoint_hook_plugged_cb,
};
