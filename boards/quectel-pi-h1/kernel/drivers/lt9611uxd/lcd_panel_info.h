/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Shared LCD/LT9611 detection state.
 *
 * The vendor drives two LT9611 variants (UXC at i2c 0x2b, UXD at 0x41) plus an
 * optional MIPI panel, and they must agree on who owns the DSI resources. The
 * vendor patches drm_mipi_dsi.h for this; we keep it out-of-tree instead so the
 * stock kernel headers stay untouched.
 *
 * Arbitration state, shared by the panel and both bridges:
 *   -1  panel not decided yet  -> both LT9611 probes return -EPROBE_DEFER
 *    1  MIPI panel is present  -> panel owns DSI, both LT9611s back out
 *    2  no panel               -> UXD may probe, UXC defers
 *    3  UXD failed or absent   -> UXC may probe
 *    4  UXD bound              -> UXC backs out
 * The transition table is the contract in log/2026-12-17-display-arbitration.
 */
#ifndef __QUECTEL_LCD_PANEL_INFO_H
#define __QUECTEL_LCD_PANEL_INFO_H

#include <linux/types.h>

struct lcd_panel_info {
	int width;
	int height;
	int detected;
	int panel_id;		/* panel type id, used for touch config */
	bool invert_x;
	bool invert_y;
	bool swap_xy;
};

/* Defined in panel-waveshare-dsi.c with detected = -1: the panel is the decider,
 * so it provides the symbol and modprobe loads it before both bridges.
 */
extern struct lcd_panel_info lcd_info;

#endif /* __QUECTEL_LCD_PANEL_INFO_H */
