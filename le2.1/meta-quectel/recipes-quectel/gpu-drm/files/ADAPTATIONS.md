# LT9611 / DSI bridge drivers: what was ported and changed

The stock 7.2 kernel ships `lontium-lt9611.c`, `lontium-lt9611c.c` and
`lontium-lt9611uxc.c`, but **no LT9611UXD driver at all**. The reference board
turns out to carry the UXD variant, so the driver had to be brought over from the
vendor tree and adapted.

Measured on the board: `i2cdetect -y 0` answers at **0x41 (UXD)** while 0x2b
(UXC) stays silent. That single fact explains why every earlier attempt using
only the in-tree UXC driver reported `failed to read revision: -6`.

## Files

| File | Origin | Notes |
|---|---|---|
| `lontium-lt9611uxd.c` | vendor 6.6 tree | ported, see below |
| `lontium-lt9611uxc-quectel.c` | vendor 6.6 tree | **not built yet** - see "UXC" |
| `panel-waveshare-dsi.c` | vendor 6.6 tree | **not built yet** - see "panel" |
| `lcd_panel_info.h` | extracted from vendor `drm_mipi_dsi.h` | the vendor patches that header; we keep it out-of-tree |

## 1. DRM API changes (6.6 -> 7.2)

Four call sites in `lontium-lt9611uxd.c`, all of the same kind: 7.2 threads
encoder/connector context through the bridge callbacks.

```c
/* attach: encoder argument added */
static int lt9611uxd_bridge_attach(struct drm_bridge *bridge,
                                   struct drm_encoder *encoder,          /* new */
                                   enum drm_bridge_attach_flags flags)

/* detect: connector argument added, on the bridge op and on the funcs call */
static enum drm_connector_status lt9611uxd_bridge_detect(struct drm_bridge *bridge,
                                                         struct drm_connector *connector)
        lt9611uxd->bridge.funcs->detect(&lt9611uxd->bridge, connector);

/* connector mode_valid: mode is now const */
static enum drm_mode_status lt9611uxd_connector_mode_valid(
        struct drm_connector *connector, const struct drm_display_mode *mode)
```

## 2. `lcd_info` - the vendor's cross-driver handshake

The vendor coordinates UXD, UXC and the DSI panel through one global:

```c
struct lcd_panel_info lcd_info;    /* .detected: -1 wait, 1 panel present, 3 try UXC */
```

`lcd_info.detected == -1` makes probe defer, `== 1` makes it bail out because the
MIPI panel owns the DSI, and the UXD error path sets `3` so UXC gets a turn.

Upstream `drm_mipi_dsi.h` has no such struct; the vendor patched that header. We
put it in `lcd_panel_info.h` instead so kernel headers stay pristine.

The definition lives in `lontium-lt9611uxd.c` with `.detected = 0` ("undecided,
may probe") because the panel driver is not built. **If `panel-waveshare-dsi.c`
is ever enabled, move the definition there** or there will be a duplicate symbol.

## 3. Board DTS (in boards/quectel-pi-h1/qcs6490-quectel-pi-h1.dts)

- `hdmi-connector` node (`type = "a"`) so the bridge has an output endpoint
- `lt9611_uxd_codec: hdmi-bridge@41` on i2c0 with the vendor pinout:
  reset `tlmm 158`, enable (5V) `tlmm 7`, irq `tlmm 44`,
  `vcc` = `lt9611_3v3_vreg` (tlmm 46), `vdd` = `lt9611_1v2_vreg` (tlmm 121)
- `&mdss_dsi0_out` repointed at `lt9611_uxd_in`
- both LT9611 regulators marked `regulator-always-on`, see 4.

## 4. Root cause found on the way: regulator never powered the chip

The board DTS declared the fixed regulators with the **deprecated singular
`gpio` property**:

```dts
gpio = <&tlmm 46 GPIO_ACTIVE_HIGH>;      /* ignored by 7.x */
```

7.2's `drivers/regulator/fixed.c` calls `gpiod_get_optional(dev, NULL, ...)`,
which with `con_id == NULL` looks for **`gpios`**. With `gpio` the GPIO is never
acquired, so the regulator registers fine but can never be enabled - and the
chip stays unpowered, which is why I2C saw nothing at all.

Symptom chain: `i2cdetect` empty -> driver probe fails -> probe error path
disables the regulators -> `state=disabled` -> deadlock.

Fix: `gpios` (plural) plus `regulator-always-on`. After that the board answers on
0x41 and the driver reads the chip:

```
lt9611uxd 0-0041: current version:0x0101
```

## 5. Not built yet

**UXC** (`lontium-lt9611uxc-quectel.c`) fails to compile against 7.2 in ways that
need real work, not mechanical fixes: `.get_edid` no longer exists on
`drm_bridge_funcs`, `.detect` needs the new signature, `drm_do_get_edid()` is no
longer exported, and `DRM_ELD_SAD_COUNT_CONN_TYPE` / `DRM_ELD_SAD_COUNT_MASK`
were renamed. Since the board has UXD, the in-tree mainline UXC driver already
covers the 0x2b case (it simply fails to probe here), so this file is staged for
carriers that populate UXC.

**waveshare panel** (`panel-waveshare-dsi.c`) also needs porting. It matters only
if a MIPI panel is fitted; HDMI and the panel are mutually exclusive anyway
because they share the single DSI controller.

## 6. Blocked upstream of this driver

The bridge now identifies correctly, but display does not come up because the
display subsystem itself fails:

```
msm-mdss ae00000.display-subsystem: probe with driver msm-mdss failed with error -22
```

`/sys/class/drm` contains only `version`, i.e. no `card0`. `-22` is `-EINVAL`;
the remaining suspect in `msm_mdss_init()` is `_msm_mdss_irq_domain_add()`
(`irq_domain_create_linear`). ICC paths, clocks, `reg-names` ("mdss") and the
interrupt-controller properties all check out in the DTB. Nothing downstream of
mdss can work until this probe succeeds.
