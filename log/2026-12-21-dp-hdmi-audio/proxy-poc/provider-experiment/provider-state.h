/* SPDX-License-Identifier: GPL-2.0-only */
/* Isolated synthetic provider endpoint state machine (experiment, not production). */
#ifndef _PROVIDER_STATE_H
#define _PROVIDER_STATE_H

#include <linux/atomic.h>
#include <linux/mutex.h>
#include <linux/wait.h>

struct provider;

struct provider_ops {
	int (*call)(struct provider *prov, int arg);
};

struct provider {
	const struct provider_ops *ops;
};

enum provider_state {
	PROVIDER_STATE_EMPTY = 0,
	PROVIDER_STATE_ACTIVE,
	PROVIDER_STATE_DRAINING,
};

/* Caller owns ep lifetime and provider lifetime until detach returns. */
struct provider_endpoint {
	struct mutex lock;
	enum provider_state state;
	struct provider *provider;
	atomic_t in_flight;
	wait_queue_head_t drain_wq;
};

void provider_state_ep_init(struct provider_endpoint *ep);
int provider_state_ep_cleanup(struct provider_endpoint *ep);
enum provider_state provider_state_ep_get_state(struct provider_endpoint *ep);
int provider_state_ep_attach(struct provider_endpoint *ep,
			     struct provider *prov);
int provider_state_ep_call(struct provider_endpoint *ep, int arg);
int provider_state_ep_detach(struct provider_endpoint *ep);

#endif /* _PROVIDER_STATE_H */
