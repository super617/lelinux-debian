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
| `lontium-lt9611uxd.c` | vendor 6.6 tree | ported and built, see below |
| `lontium-lt9611uxc-quectel.c` | vendor 6.6 tree | **dropped**, see 5 |
| `panel-waveshare-dsi.c` | vendor 6.6 tree | ported and built, see 5 |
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

The definition lives in `lontium-lt9611uxd.c` with `.detected = 2` ("no panel,
pass") so the bridge can probe first; `-1` would deadlock, because the bridge
driver is itself the symbol provider. The panel driver, which loads later, sets
`1` when it finds a panel and `2` when it does not.

Since 2026-12-16 the value no longer decides which bridge variant is fitted; see
5 for the presence-based arbitration and the measured failure it fixes.

## 3. Board DTS (in boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts)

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

## 5. All three drivers are built; variant decided by each driver's own probe

`boards/quectel-pi-h1/kernel/board.config` enables them as modules:

| Source | Module | Matches | DTS node |
|---|---|---|---|
| `lt9611uxd/lontium-lt9611uxd.c` | `lontium_lt9611uxd` | `lontium,lt9611uxd` | `hdmi-bridge@41` |
| in-tree `drivers/gpu/drm/bridge/lontium-lt9611uxc.c` + `patches/0002` | `lontium_lt9611uxc` | `lontium,lt9611uxc` | `hdmi-bridge@2b` |
| `panel-waveshare/panel-waveshare-dsi.c` | `panel-waveshare-dsi` | MIPI panel | panel node |

The UXC port needed the same class of work as UXD: `.get_edid` is gone from
`drm_bridge_funcs`, `.detect` has the new signature, `drm_do_get_edid()` is no
longer exported (a local `drm_edid` copy is used), and
`DRM_ELD_SAD_COUNT_CONN_TYPE` / `DRM_ELD_SAD_COUNT_MASK` were renamed. All of it
was done and compiled, and it still never lit the screen (see below), so the
file was deleted: UXC now runs from the in-tree driver plus `patches/0002`.

### Measured failure on a UXC carrier (2026-12-16)

On a board fitted with the LT9611UXC the UXC driver never probed. Root causes,
in the order they were found (each one masked the next):

1. **The image blacklisted it.** `debian/recipes/rootfs.yaml` wrote
   `/etc/modprobe.d/lt9611-uxd-only.conf` with `blacklist lontium_lt9611uxc`, a
   leftover from when only UXD carriers existed. A blacklist only blocks alias
   autoload, so a manual `modprobe` worked and hid the cause at first.
2. **It deferred forever when loaded.** Probe required `lcd_info.detected == 3`;
   the UXD failure path set 3 at 11.34 s, the panel driver overwrote it with 2 at
   11.36 s, and UXD returns `-ENODEV` so nothing set 3 again. It printed
   `Waiting for LT9611UXD probe` and never probed.
3. **`drm_bridge_add()` oopsed** (`pc : drm_bridge_add+0x48`, NULL deref at
   offset 8) because the bridge came from `devm_kzalloc()`; 7.2 touches
   `bridge->container`. Converted to `devm_drm_bridge_alloc()`, same fix UXD
   already had.
4. **`drm_bridge_edid_read()` jumped to 0** (`pc : 0x0`,
   `lr : drm_bridge_edid_read+0x28`). The bridge sets `DRM_BRIDGE_OP_EDID`, so
   7.2 calls `funcs->edid_read` unconditionally, and the op was missing from
   `lt9611uxc_bridge_funcs` (the function existed for the connector path only).
   Added `.edid_read = lt9611uxc_bridge_edid_read`.

Fixes 1 and 2 make the driver run at all; 3 and 4 were unreachable until it did.

Fixes: `boards/quectel-pi-h1/rootfs/etc/modules-load.d/lt9611.conf` loads both
bridges explicitly, and the UXC probe no longer requires `lcd_info.detected == 3`,
so it runs whenever the panel does not own the DSI.

### Arbitration rule

A driver's own probe result decides. UXC probes as soon as the panel is not using
the DSI; on a UXD carrier it then fails on its own at the revision read
(`failed to read chip rev`, measured earlier as `-6` = `-ENXIO`), which is
harmless and no longer defers; on a UXC carrier it succeeds. UXD keeps its
existing handshake: its error path still sets `lcd_info.detected = 3`.

The `lcd_info` value keeps only its panel meaning: `-1` defers until the panel
driver has decided, `1` means the panel owns the single DSI controller.

An earlier idea, an explicit `i2c_smbus_read_byte()` presence check before the
driver's own reset sequence, was rejected: a pre-reset read can NACK on a chip
that is actually fitted, which would break the board where UXD works today.

Verified on hardware 2026-12-16 (UXC carrier, adb, module hot-swapped and rebooted):

```
lt9611uxc 0-002b: LT9611 revision: 0x17.04.93
lt9611uxc 0-002b: LT9611 version: 0x50
panel not connected (-6), DSI stays on LT9611
lt9611uxc 0-002b: probe HPD status: irq=0x00 hpd=0x02 edid_read=0 connected=1
lt9611uxc 0-002b: audio_init: exit ret=0
```

and `/sys/class/drm/card0-HDMI-A-1` reports `connected`, `enabled`, first mode
`2560x1440`, with no oops in the boot log. The UXD counterpart on the same boot
still logs `0-0041: failed to read chip id`, which is the expected answer from a
carrier that has no chip at that address.

### The vendor UXC port was dropped: it probed but never lit the screen

All of the above still produced a black screen. The vendored driver's
`mode_set` only writes the raw timing registers (`0xd00d`..`0xd01b`) and it has
no HDMI-TX enable path; the UXD port escapes this because it drives the chip's
MCU with a `"WM3:"` timing command instead.

Switching `drivers/gpu/drm/bridge/lontium-lt9611uxc.c` back to the in-tree 7.2
driver (`.hpd_notify` plus the HDMI-audio ops) gives a picture immediately
(1920x1080 on the same monitor). It needs no `lcd_info`: it binds by compatible
and fails on its own when 0x2b does not answer, which is the arbitration we
want. The vendor file was deleted on 2026-12-16 together with the rest of the
Yocto layer (`le2.1/meta-quectel`): this repo is Debian-only now, and the in-tree
driver plus `boards/quectel-pi-h1/kernel/patches/0002` is the whole UXC story.

Measured A/B on the DSI mux: `pin 6 (GPIO_6)` is UNCLAIMED — the panel probe sets
it and releases it on `-ENODEV` — and the display still works, so the mux rests
on the LT9611 side in hardware. An explicit non-devm
`gpiod_get(..., GPIOD_OUT_HIGH)` was tried and then removed: it changed nothing.

Cosmetic wart: the in-tree driver logs `failed to parse device tree` twice before
probing, because `parse_dt()` resolves port 2 via
`of_drm_get_bridge_by_endpoint()`, which returns `-EPROBE_DEFER` until the
connector bridge exists.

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
