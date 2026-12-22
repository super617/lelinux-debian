// SPDX-License-Identifier: GPL-2.0-only
#ifndef ARB_PROBE_STATE_H
#define ARB_PROBE_STATE_H

#include <linux/mutex.h>
#include <linux/types.h>

/* Synthetic boot-time display bridge arbitration model; no hardware access. */
enum arb_state {
	ARB_STATE_STARTING = 0,
	ARB_STATE_UXD_PROBING,
	ARB_STATE_UXC_PROBING,
	ARB_STATE_OWNER_UXD,
	ARB_STATE_OWNER_UXC,
	ARB_STATE_OWNER_PANEL,
	ARB_STATE_NO_BRIDGE,
};

enum arb_source {
	ARB_SRC_PANEL = 0,
	ARB_SRC_UXD,
	ARB_SRC_UXC,
};

/* ABSENT is explicit no-ACK/not-fitted; DEFER/IOFAIL are retryable, never absent. */
enum arb_outcome {
	ARB_OUTCOME_SUCCESS = 0,	/* panel present or bridge probe success */
	ARB_OUTCOME_ABSENT,		/* panel absent or bridge not fitted (no ACK) */
	ARB_OUTCOME_DEFER,		/* transient EPROBE_DEFER, retryable */
	ARB_OUTCOME_IOFAIL,		/* bus/I2C I/O failure, retryable */
};

enum arb_boot_action {
	ARB_ACTION_INVALID = 0,
	ARB_ACTION_WAIT_PANEL,
	ARB_ACTION_PROBE_BRIDGES,
	ARB_ACTION_USE_HDMI,
	ARB_ACTION_USE_PANEL,
	ARB_ACTION_SKIP_HDMI,
};

struct arb_probe {
	struct mutex lock;
	enum arb_state state;
	bool panel_decided;
	bool uxd_resolved;
	bool uxc_resolved;
	enum arb_outcome uxd_final;
	enum arb_outcome uxc_final;
	unsigned int uxd_deferred;
	unsigned int uxc_deferred;
	unsigned int reports;
};

void arb_probe_init(struct arb_probe *arb);
void arb_probe_destroy(struct arb_probe *arb);
int arb_probe_report(struct arb_probe *arb, enum arb_source src,
		     enum arb_outcome outcome);
enum arb_state arb_probe_get_state(struct arb_probe *arb);
bool arb_probe_is_final(enum arb_state state);
enum arb_boot_action arb_probe_action(enum arb_state state);
const char *arb_probe_state_name(enum arb_state state);

#endif /* ARB_PROBE_STATE_H */
