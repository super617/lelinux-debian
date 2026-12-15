/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Shared LCD/LT9611 detection state.
 *
 * The vendor drives two LT9611 variants (UXC at i2c 0x2b, UXD at 0x41) plus an
 * optional MIPI panel, and they must agree on who owns the DSI resources. The
 * vendor patches drm_mipi_dsi.h for this; we keep it out-of-tree instead so the
 * stock kernel headers stay untouched.
 *
 * detected values (vendor convention, kept as-is):
 *   -1  panel detection not finished yet  -> probe defers
 *    1  MIPI panel is present             -> LT9611 must not claim DSI
 *    3  UXD probe failed                  -> let UXC try
 *  0/2  undecided, may probe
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

/* Defined once in lontium-lt9611uxd.c with detected=2. It must live in the
 * bridge driver, not here: if the panel module owned the symbol, the UXD module
 * would fail to load whenever the panel module is absent, and a -1 default
 * would make UXD defer forever on its own provider.
 */
extern struct lcd_panel_info lcd_info;

#endif /* __QUECTEL_LCD_PANEL_INFO_H */
