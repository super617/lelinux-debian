---
name: display
description: >-
  Bring up MIPI-DSI / LT9611 DSI-to-HDMI display on a Qualcomm QCS6490 board
  running Debian with a Qualcomm Linux kernel. Covers the three independent
  failures that each black out the screen (regulator fixed-supply property name,
  machine compatible missing from the UBWC table, and the 7.2 drm_bridge
  allocation requirement), why an out-of-tree DRM module cannot work, and how to
  rebuild the kernel with the bridge driver in-tree. Use when asked "why is there
  no display", "HDMI not working", "/dev/dri missing", "card0 absent",
  "lt9611 failed to read revision", "msm-mdss probe failed", or "no video output".
---

# display: getting a DSI/LT9611 panel up on QCS6490 Debian

Target: Debian 13 with the QLI 2.1 kernel (`7.2.0-qcom-next-20260826`) on a
QCS6490 board. This file is the chip/DRM methodology; per-board facts (pin
numbers, I2C bus and addresses, mux polarity, whether a mux even exists) are in
that board's `boards/<board>/README.md`. The observations quoted below come
from Quectel Pi H1 unless stated otherwise.

On that board the HDMI is **not** SoC-native: it is an LT9611 DSI-to-HDMI bridge
on `i2c0`, and the fitted part is the **UXD** variant at address **0x41** (0x2b,
UXC, does not answer). Upstream has no UXD driver at all, so the driver had to
be brought over from the vendor tree. A second board may use the UXC, both, or
neither - check its board file.

---

## Board-specific details

Everything below is chip/DRM methodology and applies to any board using these
parts. Per-board facts (GPIO numbers, I2C addresses, compatible strings, the
DSI mux polarity on that board) live in a separate file per board:

- **Quectel Pi H1 (QCS6490)** -> [`boards/quectel-pi-h1/README.md`](../../boards/quectel-pi-h1/README.md)

Read that file too before touching display on a known board. When adding a
board, create `boards/<name>/README.md` next to its DTS and list it here; do not
copy board facts back into this document.

## 0. Three independent failures, in the order they hit you

Each one alone is enough to leave the screen black. Fixing only some of them
produces misleading symptoms, so work through them in order.

### 0.1 The bridge chip is never powered (regulator property name)

`regulators` declared as `regulator-fixed` used the **deprecated singular**
`gpio` property:

```dts
gpio = <&tlmm 46 GPIO_ACTIVE_HIGH>;      /* ignored by 7.x */
```

7.2's `drivers/regulator/fixed.c` calls
`gpiod_get_optional(dev, NULL, flags)`, and with `con_id == NULL` it looks for
**`gpios`**. With `gpio` the GPIO is never acquired, so the regulator registers
successfully but can never be enabled. The chip stays unpowered and *every*
I²C access fails:

```
# on the board this was measured on; substitute its own bus/addresses
sudo i2cdetect -y 0  -> all --      (nothing answers)
lt9611uxc 0-002b: failed to read revision: -6
```
Worse, it deadlocks: the driver's probe error path disables the regulators
again, so the `state` file reads `disabled` and it looks like a driver bug.

Fix:

```dts
gpios = <&tlmm 46 GPIO_ACTIVE_HIGH>;
regulator-always-on;
```

`regulator-always-on` matters because the bridge is probed by I²C and an
I²C-failing probe would otherwise keep the rail off.

Verify before moving on:

```bash
for d in /sys/class/regulator/*; do n=$(cat $d/name); case $n in *lt9611*) echo "$n: $(cat $d/state)";; esac; done
# both must be "enabled"
i2cdetect -y 0     # must show 41
```

### 0.2 The display subsystem never probes (machine compatible)

Even with the bridge powered, `/dev/dri` does not appear, and the boot log has
been saying this all along:

```
Couldn't find UBWC config data for this platform!
msm-mdss ae00000.display-subsystem: probe with driver msm-mdss failed with error -22
```

`drivers/soc/qcom/ubwc_config.c` matches the **machine** compatible against a
table that contains `qcom,qcm6490` but **not** `qcom,qcs6490`:

```c
data = of_machine_get_match_data(qcom_ubwc_configs);
if (!data) { pr_err("Couldn't find UBWC config data..."); return ERR_PTR(-EINVAL); }
```

`msm_mdss_init()` calls this first and returns the `-EINVAL`, so no display
subsystem, no `card0`, and nothing downstream of it can work. The vendor DTS
uses `"qcom,qcs6490-idp", "qcom,qcs6490"`, which matches nothing.

Fix — 7.2's own rb3gen2 uses `"qcom,qcs6490-rb3gen2", "qcom,qcm6490"`:

```dts
compatible = "quectel,quectel-pi-h1", "qcom,qcs6490-idp",
             "qcom,qcm6490", "qcom,qcs6490";
```

### 0.3 `drm_bridge_add()` rejects the bridge (7.2 allocation rule)

With 0.1 and 0.2 fixed, `msm-mdss` and `msm_dpu` bind, but the bridge still
oopses:

```
[drm] DRM bridge corrupted or not allocated by devm_drm_bridge_alloc()
Unable to handle kernel NULL pointer dereference at 0000000000000008
  drm_bridge_add+0x48 -> list_del_init
  lt9611uxd_probe
```

7.2's `drm_bridge_add()` is:

```c
if (!bridge->container)
        DRM_WARN("DRM bridge corrupted or not allocated by devm_drm_bridge_alloc()");
drm_bridge_get(bridge);                 /* continues anyway */
if (!list_empty(&bridge->list))
        list_del_init(&bridge->list);   /* writes a wild pointer */
```

A `devm_kzalloc`'d bridge has `container == NULL` and a zeroed `list`, so
`list_empty()` is false and `list_del_init()` dereferences NULL.

Fix — allocate through the managed helper, which sets `container`, initialises
`list` and `kref_init`s the refcount:

```c
lt9611uxd = devm_drm_bridge_alloc(dev, struct lt9611uxd, bridge,
                                   &lt9611uxd_bridge_funcs);
if (IS_ERR(lt9611uxd)) { ret = PTR_ERR(lt9611uxd); goto err_out; }

/* do NOT assign bridge.funcs by hand - the helper already did */
```

---

## 1. Why the driver must be built in-tree

An out-of-tree module **cannot** work here, and the proof is in the offsets:

| field | board `drm.ko` | module built from `linux-headers-*` |
|---|---|---|
| `list.next` | **128** | — |
| `list.prev` | 136 | — |
| `of_node` | — | **136** |
| `funcs` | 152 | — |
| `container` | 160 | — |

8 bytes apart: the module writes `of_node` onto the kernel's `list.prev`, and
the driver oopses inside `drm_bridge_add` regardless of §0.3.

Ruled out while investigating:

- the `.ko` on the board really was the one just built (`md5sum` matched)
- `out/<board>/kernel/src/include/drm/drm_bridge.h` and the Debian package's
  copy are **byte-identical** (`diff` of the struct is empty)
- headers and image are the same version (`7.2.0+20260826-0qli~bpo13+1`)
- LOCKDEP-family debug options are off on both sides

So the board's `drm.ko` was not built from these headers. Building the driver as
part of the kernel makes the layout self-consistent by construction.

The driver and the patch are already declared in `boards/<board>/board.env`
(`KERNEL_FILES`, `KERNEL_PATCH_DIRS`); rebuild the kernel deb to apply them:

```bash
tools/build-kernel-deb.sh <board>     # clone @ tag, KERNEL_FILES, patches, bindeb-pkg
```

---

## 1a. The core does need a patch, but ship it as a deb

`drivers/gpu/drm/msm/dsi/dsi.c` in 7.2 hardcodes the next bridge lookup:

```c
ext_bridge = devm_drm_of_get_bridge(dev, of_node, 1, 0);   /* endpoint 0 only */
if (IS_ERR(ext_bridge))
	return PTR_ERR(ext_bridge);                        /* dsi_bind aborts */
```

6.6 (the vendor tree) loops endpoints 0-4 in `dsi_manager_ext_bridge_init()`
and keeps going when none is found. That difference is why the vendor DTS can
list a panel plus two LT9611 variants on the same DSI controller.

**What `devm_drm_of_get_bridge()` actually accepts** (this is the part that is
easy to get wrong):

```c
drivers/gpu/drm/bridge/panel.c:497
devm_drm_of_get_bridge()
  ret = drm_of_find_panel_or_bridge(np, port, endpoint, &panel, &bridge);
  if (panel)
      bridge = devm_drm_panel_bridge_add(dev, panel);   /* drm_panel -> bridge */
```

So a plain `drm_panel` node connected on that endpoint is **auto-wrapped into a
`panel_bridge`**. A panel driver does *not* have to implement `drm_bridge_funcs`
itself; keep it as `drm_panel` + `devm_mipi_dsi_attach()` (which is what carries
`lanes`/`format` into `dsi_host_attach()`).

Patching `dsi_bind` to try endpoints 0-4 and to fall back to `NULL` when none is
found is therefore the *correct* arrangement for a three-driver board. What this
SDK forbids is carrying that patch as an ad-hoc `sed`/`python` edit of the
kernel tree. Ship it as a real deb instead:

```
tools/build-kernel-deb.sh                     clone @ pin, files, patches, bindeb-pkg
boards/<board>/kernel/patches/*.patch          the patches (git-tracked)
```

`build-kernel-deb.sh` clones `qualcomm-linux/kernel` at the tag `meta-qcom`
pins (`qcom-next-7.2-20260826`), applies every patch of `KERNEL_PATCH_DIRS`,
merges the config so `vermagic` stays
`7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64`, and publishes
`linux-image` / `linux-headers` debs into `out/<board>/local-repo/`
(`kernel-build`). Then build the image:

```bash
./build-firmware.sh <board>   # apt installs the kernel from out/<board>/local-repo
```

Patches applied by that script (see the directory for the current list):

- `0001-dsi-bind-allow-missing-ext-bridge.patch` — endpoint 0-4 fallback, and
  `ext_bridge = NULL` instead of returning `PTR_ERR` when nothing is found.

## 1b. The DSI mux polarity may be inverted from intuition

`panel-waveshare-dsi.c` drives up to three GPIOs: a DSI mux plus panel power and
panel DSI enable. The mux is a board design, not a chip feature: some boards
route high to the bridge and low to the panel, others do the opposite, and a
future board may not have a mux at all.

Getting it backwards fails silently: DSI goes to the MIPI side, LT9611 receives
nothing, and the screen stays dark while DRM happily reports `connected` /
`enabled` and the DSI pixel clock keeps running. **The polarity for the board in
front of you is recorded in its `boards/<board>/README.md`, not here.**

Two rules hold regardless of polarity:

- **Do not clear the mux on the "no panel" path.** Leave every GPIO untouched
  and return `-ENODEV`. The mux is already parked on the bridge side, and
  clearing it (an easy mistake) is what caused a long black-screen hunt here.
- `power-gpio` and `dsi-gpio`, where present, are panel-side only.

Verify from userspace rather than by reading the source, using the pin number
from the board file:

```bash
awk '/gpiochip4/,/gpiochip5/' /sys/kernel/debug/gpio | grep '^ gpio<N> '
```

If a board has no mux, this whole failure mode does not exist there; check the
board file before spending time on it.

## 1c. The LT9611UXD MCU firmware is mandatory

LT9611UXD is an MCU-based bridge. The driver loads `/lib/firmware/LT9611UXD.bin`
and the chip **cannot drive TMDS without it**. The stock kernel ships no such
file, so the board directory ships it (34 KB, from the vendor SDK).

How it reaches the image — do not hand-roll a second way:

| Build | Mechanism |
|---|---|
| Debian (the only build) | list the file in `FIRMWARE_FILES` (`boards/<board>/board.env`); `tools/build-vendor-debs.sh` packs all of them into the board's vendor `.deb`, which the rootfs build installs through the recipe's `aptlocalrepo` (see `skills/vendor-packaging/SKILL.md`) |

That means: `boards/quectel-pi-h1/firmware/LT9611UXD.bin` (tracked) ->
`tools/build-vendor-debs.sh` ->
`out/<board>/local-repo/quectel-pi-h1-vendor_*.deb` -> apt installs it to
`/lib/firmware/`. No overlay, no shell copy in `build-firmware.sh`, no `chown`
afterwards.
Note that `make-flash-image.sh` does **not** handle firmware; that path was
removed when the deb channel landed.

A missing firmware is easy to miss because probe still succeeds: the driver only
requests it when the chip reports version `0`, otherwise it silently continues:

```
lt9611uxd 0-0041: current version:0x0101    # non-zero -> firmware never loaded
```

### 1c.1 LT9611UXC has its own firmware too

The UXC variant is also MCU-based and loads `/lib/firmware/lt9611uxc_fw.bin`
(17,932 B). Note the naming difference — UXC is **lower-case with `_fw`**, UXD is
`LT9611UXD.bin`. The stock kernel ships neither.

On Debian both live in `firmware/` and go through the same deb channel:

```
firmware/LT9611UXD.bin        (34,697 B)
firmware/lt9611uxc_fw.bin     (17,932 B, taken from the 1.7 linux-firmware tree:
                              tmp-glibc/work/all-qcom-linux/linux-firmware/*/
                              linux-firmware-*/lt9611uxc_fw.bin)
```

Miss it and only UXC-based boards fail: the UXD path still works because it
loads a different file, which makes the failure look board-specific when it is
just a missing blob.

To install it manually on a running board:

```bash
adb push LT9611UXD.bin /tmp/ && adb shell \
  'sudo cp /tmp/LT9611UXD.bin /lib/firmware/'
adb shell 'echo 1 | sudo tee /sys/bus/i2c/devices/0-0041/lt9611uxd_firmware'
# expect: erase flash done / 136 pages / firmware upgrade success, CRC=0xdc
```

## 1d. Detection order is panel -> UXD -> UXC

`lcd_info.detected` is the state machine shared by all three drivers. The
**panel driver defines and exports it**, with `.detected = -1`, so depmod makes
modprobe load the panel module before either bridge (the decider is the symbol
provider, so no deferred-probe deadlock). Each probe reads the state as its
first statement, before any I2C, regulator or GPIO access.

| value | meaning | panel | UXD | UXC |
|---|---|---|---|---|
| `-1` | panel not decided (initial) | decides | `-EPROBE_DEFER` | `-EPROBE_DEFER` |
| `1` | panel present | owns DSI | `-ENODEV`, no I2C | `-ENODEV`, no I2C |
| `2` | no panel | - | probes | `-EPROBE_DEFER` |
| `3` | UXD failed or absent | - | `-ENODEV` | probes |
| `4` | UXD bound | - | `-ENODEV` | `-ENODEV`, no I2C |

Panel driver rules: every probe exit before the decision that is not
`-EPROBE_DEFER` sets `2`, including an I2C read failure; `1` is set only once the
panel answers. When the panel DT node is absent or `status = "disabled"`, module
init sets `2` so HDMI never waits for a panel that cannot probe. UXD sets `3` on
any probe failure and `4` on success; the contract table is
`log/2026-12-17-display-arbitration/PLAN.md`.

`hdmi-bridge@41` carries `depends-on = <&panel_ws>` so the panel probe always
runs first; without it the two fight over DSI in a nondeterministic order.

## 1e. One DSI controller, up to three sinks

With the `dsi_bind` patch from 1a, `port@1` can carry all three:

```
&mdss_dsi { ports { port@1 {
    mdss_dsi0_out: endpoint { remote-endpoint = <&panel_in>; };    /* no reg = endpoint 0 */
    mdss_dsi1_out: endpoint@1 { remote-endpoint = <&lt9611_a>; };  /* UXC */
    mdss_dsi2_out: endpoint@2 { remote-endpoint = <&lt9611_uxd_in>; }; /* UXD */
}; }; };
```

Only one of them binds at a time (the DSI mux plus `lcd_info.detected` decide
which), but all three can be described in DT. The old note that "panel and
bridge are mutually exclusive in DTS" applied to unpatched 7.2, which could
only ever look at `endpoint@0`.

### 1f. A driver that probes, reads EDID and still shows nothing (2026-12-16)

The vendor UXC port (deleted with the Yocto layer; the path is historical) passes
every visible check on a UXC carrier:

```
lt9611uxc 0-002b: LT9611 revision: 0x17.04.93
lt9611uxc 0-002b: LT9611 version: 0x50
lt9611uxc 0-002b: probe HPD status: ... edid_read=0 connected=1
/sys/class/drm/card0-HDMI-A-1: connected, enabled, 2560x1440
```

and the screen stays black, because its `mode_set` only writes the raw timing
registers `0xd00d`..`0xd01b` and never enables the HDMI transmitter. The UXD
port escapes this by driving the chip MCU with a `"WM3:"` timing command, which
the UXC vendor code has no support for.

Fix: use the **in-tree** `drivers/gpu/drm/bridge/lontium-lt9611uxc.c` (7.2, has
`.hpd_notify` and the HDMI-audio ops). It lit the same monitor immediately.

Two more things learned in the same session:

| Symptom | Cause | Note |
|---|---|---|
| UXC never loaded at boot, `modprobe` by hand works | `/etc/modprobe.d/lt9611-uxd-only.conf` had `blacklist lontium_lt9611uxc`, a leftover from UXD-only carriers | a blacklist stops alias autoload, not an explicit `modprobe`, which is why it looked like an autoload bug |
| vendor UXC probe oopsed at `drm_bridge_add+0x48` then at `pc : 0x0` | bridge allocated with `devm_kzalloc` (7.2 needs `devm_drm_bridge_alloc`), and `DRM_BRIDGE_OP_EDID` advertised without `funcs->edid_read` | both only become reachable once the driver actually probes |
| DSI mux (`tlmm6`, `switch-gpio`) reported UNCLAIMED yet HDMI works | the panel probe sets it, then releases it on `-ENODEV`; the line rests on the LT9611 side in hardware | an explicit non-devm `gpiod_get(..., GPIOD_OUT_HIGH)` changed nothing and was removed |

Details and register-level evidence: `boards/quectel-pi-h1/kernel/drivers/ADAPTATIONS.md` §5.

### 1g. UXC: black screen on about 40% of boots (fixed by `patches/0003`)

Symptom: `wait for EDID timeout` in dmesg, then gnome-shell loops on
`Page flip failed: drmModeAtomicCommit: Invalid argument`, and
`card0-HDMI-A-1/enabled` reads `disabled` until the next reboot. `drm.debug=0x16`
shows the real failure: `dpu_rm_reserve ... unable to find appropriate mixers`
on the late modeset, after which every flip hits `requesting event but off`.

Cause: the EDID arrives late or never. There are two triggers:
- the MCU sometimes raises HPD without reading EDID (`0xb022=0x02`,
  `0xb023=0x02`, BIT0 never set) and never retries;
- an HPD edge that fires before `request_threaded_irq()` is lost (probe reads
  `0xb023=0x19` and no IRQ ever comes).

The usual suspects did not help, and each change was measured and reverted:
- level-low IRQ trigger;
- polling the IRQ handler from the EDID wait;
- caching HPD in `detect()`;
- resetting the MCU from `get_edid`, which is too late because DRM is already
  broken.

Fix (`0003`): in probe, before `drm_bridge_add()`, service the latched status
once, wait 1.5 s for EDID, and reset the MCU if HPD is up without it (at most 3
times). Measured: 15/15 boots lit, 5 needed the reset, against 14/34 black
boots before. Logs: `log/2026-12-16-board-refactor/uxc-firstboot/`.

Cost: probe waits 1.5 s when no monitor is plugged in. Do not test a
hot `modprobe -r`, because re-attaching DSI fails with -28. Replace the `.ko`
and reboot instead.

---

## 2. Rebuild initrd or you will not get a root filesystem

Changing the kernel invalidates the initrd: the modules inside it are built for
the old ABI, so the UFS driver will not load and boot stops at

```
ALERT! /dev/disk/by-partlabel/system does not exist.  Dropping to a shell!
```

The initrd is zstd-compressed, so `zcat` will not unpack it. Regenerate it in
the target rootfs with qemu-user:

```bash
docker run --rm --privileged -v "$PWD/out/<board>/flash/rootfs:/rootfs" debos-trixie:3 bash -c "
  mount -t proc proc /rootfs/proc; mount -t sysfs sys /rootfs/sys; mount --bind /dev /rootfs/dev
  chroot /rootfs update-initramfs -u -k 7.2.0-qcom-next-20260826
"
```

The resulting initrd grows from ~16 MB to ~91 MB because it now matches the
kernel. That is expected.

---

## 3. Acceptance criteria

Do not accept "the screen looks black" as either success or failure - use these:

```bash
ls /dev/dri/                                  # card0, renderD128
for c in /sys/class/drm/card0-*/status; do echo "$c: $(cat $c)"; done
cat /sys/class/drm/card0-HDMI-A-1/modes | head -1
cat /sys/class/drm/card0-HDMI-A-1/enabled     # enabled
cat /sys/class/drm/card0-HDMI-A-1/dpms        # On
dmesg | grep -iE "lt9611uxd"                  # hactive/vactive/framerate
ps -ef | grep gnome-shell
```

Measured on the reference board:

```
card0-HDMI-A-1/status   connected
card0-HDMI-A-1/modes    2560x1440  (then 1920x1200, 1920x1080 ...)
card0-HDMI-A-1/enabled  enabled
card0-HDMI-A-1/dpms     On
lt9611uxd 0-0041        hactive=2560, vactive=1440, framerate=60
fb0: msmdrmfb           frame buffer device
gdm-wayland-session     gnome-session running
```

**`/dev/fb0` reading all-black is NOT a failure.** GNOME/Wayland scans out via
DRM atomic commits and never updates the fbdev compat layer. Judge by
`enabled`/`dpms`/`modes`, not by `dd if=/dev/fb0`.

---

## 4. Other traps seen here

- **Out-of-tree `drm_panel` drivers on 7.x must use `devm_drm_panel_alloc()`.**
  `drm_panel_init()` is `static` in 7.x, so a port that replaces it with three
  hand assignments (`funcs`/`dev`/`connector_type`) leaves `panel->followers`
  and `panel->follower_lock` zeroed on the `devm_kzalloc`'d struct.
  `drm_panel_prepare()` then walks that zeroed list under `follower_lock` and
  dereferences `0xfffffffffffffff8` on the first modeset. Observed symptom:
  console goes silent ~150 ms after `[drm] Initialized msm`, last line
  `msm_fbdev ... allocated 1280x800 fb`, no Oops, no BUG, no adb -- the fault
  dies holding `encoder->bridge_chain_mutex`, so every later bridge operation
  blocks. Fix: allocate with `devm_drm_panel_alloc(dev, struct ws_panel, base,
  &funcs, DRM_MODE_CONNECTOR_DSI)`; it also sets `container`/`refcount`.
  Root cause: `log/2026-12-17-display-arbitration/README.txt` section 3.
- **`Cannot find any crtc or sizes`** during probe is normal: it is printed
  before EDID is read. `fb0: msmdrmfb` appearing later is the success marker.
- **`failed to read HPD status`** followed by `MCU HPD ready (retry 0)` is a
  transient probe retry, not an error.
- **Both LT9611 variants** should be present in the DTS (`hdmi-bridge@2b` for
  UXC, `hdmi-bridge@41` for UXD) with the same three regulators; whichever is
  populated answers and the other simply fails to probe. Only UXD needs the
  out-of-tree driver - the in-tree mainline driver covers UXC.
- **`sha256`/`md5` of `devcfg.mbn`, `secimage`-signed blobs** are not
  reproducible; never compare them across builds. (Relevant when the boot chain,
  not display, is under test.)
- **HDMI and a MIPI panel are mutually exclusive** on this board: they share the
  single MDSS DSI controller. Do not expect both at once.
- **`i2cdetect` needs the rail on first** (0.1). Scanning before the regulators
  are `enabled` shows nothing and tempts you to chase the wrong problem.

---

## 5. Files

```
boards/quectel-pi-h1/
  kernel/drivers/
    lt9611uxd/lontium-lt9611uxd.c     ported + 7.2 adapted (devm_drm_bridge_alloc)
    lt9611uxd/lcd_panel_info.h        cross-driver handshake, out-of-tree
    panel-waveshare/panel-waveshare-dsi.c
    ADAPTATIONS.md                    every change and why
  firmware/LT9611UXD.bin              MCU firmware, mandatory
  firmware/lt9611uxc_fw.bin           UXC firmware
  kernel/patches/0001-dsi-bind-allow-missing-ext-bridge.patch
  kernel/patches/0001-drm-register-quectel-pi-h1-display-drivers.patch
  kernel/patches/0002-lt9611uxc-respect-panel-arbitration.patch
  dts/qcs6490-quectel-pi-h1.dts       the board DTS source
                                      (the DTB is built from it at image build time;
                                      not committed)
boards/quectel-pi-h1/README.md        board facts: GPIO map, I2C, mux polarity
```

The drivers reach the kernel tree through `KERNEL_FILES` in
`boards/quectel-pi-h1/board.env`; there is no Yocto layer and no install script.
