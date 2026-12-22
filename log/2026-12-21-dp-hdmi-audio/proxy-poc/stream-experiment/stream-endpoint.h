/* SPDX-License-Identifier: GPL-2.0-only */
/* Isolated synthetic stream endpoint model (experiment, not production). */
#ifndef _STREAM_ENDPOINT_H
#define _STREAM_ENDPOINT_H

#include <linux/atomic.h>
#include <linux/mutex.h>
#include <linux/types.h>
#include <linux/wait.h>
#include <sound/hdmi-codec.h>

#define STREAM_ENDPOINT_DRAIN_TIMEOUT_MS	2000

struct stream_provider;

struct stream_provider_ops {
	int (*startup)(struct stream_provider *prov);
	void (*shutdown)(struct stream_provider *prov);
	int (*prepare)(struct stream_provider *prov);
	int (*get_eld)(struct stream_provider *prov, u8 *buf, size_t len);
	void (*quiesce)(struct stream_provider *prov);
};

struct stream_provider {
	const struct stream_provider_ops *ops;
};

enum stream_endpoint_state {
	STREAM_ENDPOINT_EMPTY = 0,
	STREAM_ENDPOINT_ATTACHED,
	STREAM_ENDPOINT_DRAINING,
};

struct stream_endpoint {
	struct mutex lock;
	enum stream_endpoint_state state;
	struct stream_provider *provider;
	u32 generation;
	atomic_t in_flight;
	wait_queue_head_t drain_wq;
	bool stream_active;
	struct stream_provider *owner_provider;
	u32 owner_generation;
	bool owner_tombstoned;
};

extern const struct hdmi_codec_ops stream_endpoint_codec_ops;

void stream_endpoint_init(struct stream_endpoint *ep);
enum stream_endpoint_state stream_endpoint_get_state(struct stream_endpoint *ep);
int stream_endpoint_attach(struct stream_endpoint *ep,
			   struct stream_provider *prov);
int stream_endpoint_detach(struct stream_endpoint *ep);
void stream_endpoint_destroy(struct stream_endpoint *ep);

#endif /* _STREAM_ENDPOINT_H */
