// SPDX-License-Identifier: GPL-2.0-only
/* Isolated synthetic provider endpoint state machine (experiment, not production). */
#include <linux/errno.h>
#include <linux/sched.h>

#include "provider-state.h"

void provider_state_ep_init(struct provider_endpoint *ep)
{
	mutex_init(&ep->lock);
	ep->state = PROVIDER_STATE_EMPTY;
	ep->provider = NULL;
	atomic_set(&ep->in_flight, 0);
	init_waitqueue_head(&ep->drain_wq);
}

enum provider_state provider_state_ep_get_state(struct provider_endpoint *ep)
{
	enum provider_state state;

	mutex_lock(&ep->lock);
	state = ep->state;
	mutex_unlock(&ep->lock);
	return state;
}

int provider_state_ep_cleanup(struct provider_endpoint *ep)
{
	int ret = 0;

	mutex_lock(&ep->lock);
	if (ep->state != PROVIDER_STATE_EMPTY)
		ret = -EBUSY;
	mutex_unlock(&ep->lock);
	return ret;
}

int provider_state_ep_attach(struct provider_endpoint *ep, struct provider *prov)
{
	int ret = 0;

	if (!ep || !prov || !prov->ops || !prov->ops->call)
		return -EINVAL;

	mutex_lock(&ep->lock);
	if (ep->state != PROVIDER_STATE_EMPTY) {
		ret = -EBUSY;
	} else {
		ep->provider = prov;
		ep->state = PROVIDER_STATE_ACTIVE;
	}
	mutex_unlock(&ep->lock);
	return ret;
}

int provider_state_ep_call(struct provider_endpoint *ep, int arg)
{
	struct provider *prov;
	int ret;

	if (!ep)
		return -EINVAL;

	mutex_lock(&ep->lock);
	if (ep->state != PROVIDER_STATE_ACTIVE || !ep->provider) {
		mutex_unlock(&ep->lock);
		return -ENODEV;
	}
	prov = ep->provider;
	atomic_inc(&ep->in_flight);
	mutex_unlock(&ep->lock);

	ret = prov->ops->call(prov, arg);

	mutex_lock(&ep->lock);
	atomic_dec(&ep->in_flight);
	wake_up_all(&ep->drain_wq);
	mutex_unlock(&ep->lock);
	return ret;
}

int provider_state_ep_detach(struct provider_endpoint *ep)
{
	if (!ep)
		return -EINVAL;

	mutex_lock(&ep->lock);
	if (ep->state == PROVIDER_STATE_EMPTY) {
		mutex_unlock(&ep->lock);
		return -ENODEV;
	}
	if (ep->state == PROVIDER_STATE_DRAINING) {
		mutex_unlock(&ep->lock);
		return -EBUSY;
	}
	ep->state = PROVIDER_STATE_DRAINING;
	mutex_unlock(&ep->lock);

	/* Experiment-only unbounded wait; only safe under caller-owned barriers/lifetime. */
	wake_up_all(&ep->drain_wq);
	wait_event(ep->drain_wq, atomic_read(&ep->in_flight) == 0);

	mutex_lock(&ep->lock);
	ep->provider = NULL;
	ep->state = PROVIDER_STATE_EMPTY;
	mutex_unlock(&ep->lock);
	return 0;
}
