// SPDX-License-Identifier: GPL-2.0-only
#include <linux/errno.h>
#include <linux/mutex.h>
#include "arb_probe_state.h"

void arb_probe_init(struct arb_probe *arb)
{
	mutex_init(&arb->lock);
	arb->state = ARB_STATE_STARTING;
	arb->panel_decided = false;
	arb->uxd_resolved = false;
	arb->uxc_resolved = false;
	arb->uxd_final = ARB_OUTCOME_SUCCESS;
	arb->uxc_final = ARB_OUTCOME_SUCCESS;
	arb->uxd_deferred = 0;
	arb->uxc_deferred = 0;
	arb->reports = 0;
}

void arb_probe_destroy(struct arb_probe *arb)
{
	mutex_destroy(&arb->lock);
}

static int arb_report_starting(struct arb_probe *arb, enum arb_source src,
			       enum arb_outcome outcome)
{
	if (src != ARB_SRC_PANEL)
		return -EINVAL;

	switch (outcome) {
	case ARB_OUTCOME_SUCCESS:
		arb->panel_decided = true;
		arb->state = ARB_STATE_OWNER_PANEL;
		return 0;
	case ARB_OUTCOME_ABSENT:
		arb->panel_decided = true;
		arb->state = ARB_STATE_UXD_PROBING;
		return 0;
	case ARB_OUTCOME_DEFER:
	case ARB_OUTCOME_IOFAIL:
		return 0; /* panel not decided yet; retry without bridge probing */
	}

	return -EINVAL;
}

static int arb_report_uxd_probing(struct arb_probe *arb, enum arb_source src,
				  enum arb_outcome outcome)
{
	if (src == ARB_SRC_PANEL)
		return -EINVAL;

	if (src == ARB_SRC_UXC) {
		/* Isolated transient notice; must never resolve or finalize. */
		if (outcome == ARB_OUTCOME_DEFER || outcome == ARB_OUTCOME_IOFAIL) {
			arb->uxc_deferred++;
			return 0;
		}
		return -EINVAL;
	}

	switch (outcome) {
	case ARB_OUTCOME_SUCCESS:
		arb->uxd_resolved = true;
		arb->uxd_final = ARB_OUTCOME_SUCCESS;
		arb->state = ARB_STATE_OWNER_UXD;
		return 0;
	case ARB_OUTCOME_ABSENT:
		arb->uxd_resolved = true;
		arb->uxd_final = ARB_OUTCOME_ABSENT;
		arb->state = ARB_STATE_UXC_PROBING;
		return 0;
	case ARB_OUTCOME_DEFER:
	case ARB_OUTCOME_IOFAIL:
		/* Retryable outcome: not resolved, not absent, state unchanged. */
		arb->uxd_deferred++;
		return 0;
	}

	return -EINVAL;
}

static int arb_report_uxc_probing(struct arb_probe *arb, enum arb_source src,
				  enum arb_outcome outcome)
{
	if (src != ARB_SRC_UXC)
		return -EINVAL;

	switch (outcome) {
	case ARB_OUTCOME_SUCCESS:
		arb->uxc_resolved = true;
		arb->uxc_final = ARB_OUTCOME_SUCCESS;
		arb->state = ARB_STATE_OWNER_UXC;
		return 0;
	case ARB_OUTCOME_ABSENT:
		arb->uxc_resolved = true;
		arb->uxc_final = ARB_OUTCOME_ABSENT;
		arb->state = ARB_STATE_NO_BRIDGE;
		return 0;
	case ARB_OUTCOME_DEFER:
	case ARB_OUTCOME_IOFAIL:
		/* Retryable outcome: not resolved, not absent, state unchanged. */
		arb->uxc_deferred++;
		return 0;
	}

	return -EINVAL;
}

static int arb_report_final(struct arb_probe *arb, enum arb_source src,
			    enum arb_outcome outcome)
{
	switch (arb->state) {
	case ARB_STATE_OWNER_UXD:
		if (src == ARB_SRC_UXD && outcome == ARB_OUTCOME_SUCCESS)
			return 0;
		if (src == ARB_SRC_UXC && outcome == ARB_OUTCOME_SUCCESS)
			return -EEXIST;
		return -EINVAL;
	case ARB_STATE_OWNER_UXC:
		if (src == ARB_SRC_UXC && outcome == ARB_OUTCOME_SUCCESS)
			return 0;
		if (src == ARB_SRC_UXD && outcome == ARB_OUTCOME_SUCCESS)
			return -EEXIST;
		return -EINVAL;
	case ARB_STATE_OWNER_PANEL:
		if (src == ARB_SRC_PANEL && outcome == ARB_OUTCOME_SUCCESS)
			return 0;
		if (src == ARB_SRC_PANEL && outcome == ARB_OUTCOME_ABSENT)
			return -EEXIST;
		return -EINVAL;
	case ARB_STATE_NO_BRIDGE:
		if ((src == ARB_SRC_UXD || src == ARB_SRC_UXC) &&
		    outcome == ARB_OUTCOME_SUCCESS)
			return -EEXIST;
		return -EINVAL;
	default:
		return -EINVAL;
	}
}

int arb_probe_report(struct arb_probe *arb, enum arb_source src,
		     enum arb_outcome outcome)
{
	int ret;

	if (!arb)
		return -EINVAL;
	if (src < ARB_SRC_PANEL || src > ARB_SRC_UXC)
		return -EINVAL;
	if (outcome < ARB_OUTCOME_SUCCESS || outcome > ARB_OUTCOME_IOFAIL)
		return -EINVAL;

	mutex_lock(&arb->lock);
	arb->reports++;
	switch (arb->state) {
	case ARB_STATE_STARTING:
		ret = arb_report_starting(arb, src, outcome);
		break;
	case ARB_STATE_UXD_PROBING:
		ret = arb_report_uxd_probing(arb, src, outcome);
		break;
	case ARB_STATE_UXC_PROBING:
		ret = arb_report_uxc_probing(arb, src, outcome);
		break;
	default:
		ret = arb_report_final(arb, src, outcome);
		break;
	}
	mutex_unlock(&arb->lock);
	return ret;
}

enum arb_state arb_probe_get_state(struct arb_probe *arb)
{
	enum arb_state state;

	mutex_lock(&arb->lock);
	state = arb->state;
	mutex_unlock(&arb->lock);
	return state;
}

bool arb_probe_is_final(enum arb_state state)
{
	return state == ARB_STATE_OWNER_UXD ||
	       state == ARB_STATE_OWNER_UXC ||
	       state == ARB_STATE_OWNER_PANEL ||
	       state == ARB_STATE_NO_BRIDGE;
}

enum arb_boot_action arb_probe_action(enum arb_state state)
{
	switch (state) {
	case ARB_STATE_STARTING:
		return ARB_ACTION_WAIT_PANEL;
	case ARB_STATE_UXD_PROBING:
	case ARB_STATE_UXC_PROBING:
		return ARB_ACTION_PROBE_BRIDGES;
	case ARB_STATE_OWNER_UXD:
	case ARB_STATE_OWNER_UXC:
		return ARB_ACTION_USE_HDMI;
	case ARB_STATE_OWNER_PANEL:
		return ARB_ACTION_USE_PANEL;
	case ARB_STATE_NO_BRIDGE:
		return ARB_ACTION_SKIP_HDMI;
	}
	return ARB_ACTION_INVALID;
}

const char *arb_probe_state_name(enum arb_state state)
{
	switch (state) {
	case ARB_STATE_STARTING:
		return "STARTING";
	case ARB_STATE_UXD_PROBING:
		return "UXD_PROBING";
	case ARB_STATE_UXC_PROBING:
		return "UXC_PROBING";
	case ARB_STATE_OWNER_UXD:
		return "OWNER_UXD";
	case ARB_STATE_OWNER_UXC:
		return "OWNER_UXC";
	case ARB_STATE_OWNER_PANEL:
		return "OWNER_PANEL";
	case ARB_STATE_NO_BRIDGE:
		return "NO_BRIDGE";
	}
	return "INVALID";
}
