# Panel-present boot hang: source/DTS evidence and the cheapest way to see inside

Task #11, 2026-12-17. Evidence gathering only: no tracked file was edited, nothing
was built, no board/serial/adb was touched.

Inputs used:

| file | what it gives |
|---|---|
| `log/2026-12-17-display-arbitration/serial-check.log` | hang boot A (7quecpih1, panel detected) |
| `log/2026-12-17-display-arbitration/boot-1.log` | hang boot B (same image) |
| `log/2026-12-17-incremental-rootfs/boot-serial.log` | earlier 6quecpih1 boot, panel detected, lt9611uxc still bound |
| `log/2026-12-16-board-refactor/build/PANEL.md` | panel never lit; the "no card0" era |
| `boards/quectel-pi-h1/kernel/drivers/panel-waveshare/panel-waveshare-dsi.c` | our driver |
| `Pi-H1-Linux-SDK/sources/quectel-src/kernel/qcom-6.6/...` | vendor 6.6 driver, DTS, qcom mdss panel DT |
| `out/quectel-pi-h1/kernel/src/` | the exact 7.2 tree we build (patched) |

## 0. What the hang looks like, in numbers

| | boot A (`serial-check.log`) | boot B (`boot-1.log`) |
|---|---|---|
| panel probe | `8.725760` (line 1281) | `8.531173` (line 1289) |
| `[drm] Initialized msm 1.13.0` | `10.877757` (line 1458) | `10.579658` (line 1457) |
| `[drm] Loaded GMU firmware v3.1.10` | `10.880484` (line 1462) | `10.591586` (line 1462) |
| last printed line | `11.029759` (line 1472) | `10.733628` (line 1480) |
| silence between `Initialized msm` and the last line | **152 ms** | **154 ms** |
| after that | 170 s of capture with 0 bytes | reboot-free, no further bytes |

Both boots stop 150 ms after the DRM device is registered, and at that point
*userspace* output (systemd `[ OK ]` lines) stops as well, not just kernel
messages. There is no Oops, no BUG, no panic, and no reboot.

## 1. The panel driver, line by line

File: `boards/quectel-pi-h1/kernel/drivers/panel-waveshare/panel-waveshare-dsi.c`
(every line of it is indented by one space — cosmetic, it compiles).

### 1a. What probe() does (driver source lines)

| line | action | blocking? |
|---|---|---|
| 522 | `ws_panel_probe()` entry (i2c client `3-0045`) | |
| 551 / 557 | `regulator_get("vddio_i2c")` + `regulator_enable()` → `vreg_l18b_1p8` | may sleep (RPMh) |
| 565/571/577 | `devm_gpiod_get_optional("switch"/"power"/"dsi")`, OUT_LOW / OUT_HIGH / OUT_HIGH | |
| 584 | `gpiod_set_value_cansleep(switch, 1)` — **mux to LT9611/HDMI side** | sleeps (i2c GPIO expander? no, TLMM: direct) |
| 586-587 | `set_cansleep(power,1)`, `set_cansleep(dsi,1)` | |
| 588 | `udelay(800)` | 800 µs busy |
| 593 | `ws_panel_i2c_read(0x01)` — the panel-present test | i2c, 100 kHz |
| 598 / 602 | `lcd_info.detected = 2` (no panel) / `= 1` (panel present) | |
| 605-607 | `i2c_write(0xc0,0x01)`, `(0xc2,0x01)`, `(0xac,0x01)` | i2c |
| 616-624 | of_graph walk to the DSI host, `of_find_mipi_dsi_host_by_node()` | returns `-EPROBE_DEFER` at 624 if the host is not up yet |
| 637 | `devm_mipi_dsi_device_register_full()` — registers the DSI *device* | |
| 645-647 | `base.funcs/dev/connector_type` set by hand (**no `drm_panel_init()`**) | |
| 649-652 | `devm_backlight_device_register()` | |
| 661-662 | `gpiod_set_value_cansleep(switch, 0)` — **mux to the panel** + `udelay(800)` | |
| 664 | `drm_panel_add()` — the panel becomes findable by `of_drm_find_panel()` | |
| 666-668 | `dsi->mode_flags`, `dsi->format = RGB888`, `dsi->lanes = 2` | must be before attach |
| 670 | `devm_mipi_dsi_attach()` — from here msm owns the link | |

### 1b. prepare / enable / get_modes / backlight — the whole runtime side

```
403 disable:    ws_panel_i2c_write(0xad, 0x00)      /* i2c in the panel_bridge disable path */
412 unprepared: return 0
417 prepare:    return 0                            /* no reset, no power sequencing, no DCS */
422 enable:     i2c_write(0xad, 0x01)  (0x02 for the 13.3" 2-lane)
434 get_modes:  drm_mode_duplicate(ts->mode); drm_mode_probed_add(); bpc=8; bus_format RGB888_1X24
486 bl_update:  i2c_write(0xab, 0xff-brightness); i2c_write(0xaa, 0x01)
```

Facts that matter for a hang:

1. **The driver sends no DSI command at all.** No `mipi_dsi_dcs_write*`, no
   `mipi_dsi_generic_write`, no reset GPIO, no `mipi_dsi_msleep`. The only
   panel-facing traffic is I2C: `0x01` read, `0xc0/0xc2/0xac` writes in probe,
   `0xad` in enable/disable, `0xab/0xaa` in backlight. So nothing in the driver
   can wedge the DSI link from its own code — everything after `attach` is msm.
2. `mode_flags = MIPI_DSI_MODE_VIDEO_HSE | MIPI_DSI_MODE_VIDEO |
   MIPI_DSI_CLOCK_NON_CONTINUOUS` (line 234-235 for the 8.0", identical for
   every panel): **video mode, HS clock, non-continuous clock**. `lanes = 2`.
3. `prepare`/`unprepare` are empty and `enable` is one I2C byte, so the panel is
   completely passive: it cannot be the thing that waits.
4. Two sleeps exist in probe only: `udelay(800)` at 588 and 662.
5. Risky-but-unverified: `ws_panel_disable()` (403-409) does a sleeping
   `i2c_smbus_write_byte_data()` from the `panel_bridge` disable path;
   `CONFIG_DEBUG_ATOMIC_SLEEP` is **not set** (see §5), so if that path ever ran
   in atomic context it would misbehave silently rather than splat.
6. Two latent bugs, neither matching this hang: `ws_panel_i2c_read()` logs a
   failure for any non-zero byte (`if (ret)` at 386 instead of `ret < 0`), and
   `ws_panel_get_modes()` returns 1 and then dereferences `mode` (441-453)
   without a NULL check, so a `drm_mode_duplicate()` failure would Oops.

Timings used for the 8.0" panel (`ws_panel_8_0_data` → `ws_panel_10_1_mode`):
`clock 83333, 1280x800`, hsync_start `1280+156`, hsync_end `+20`, htotal `+40`,
vsync_start `800+40`, vsync_end `+48`, vtotal `+40` — i.e. **h front porch 156 /
h sync 20 / h back porch 40** and **v front porch 40 / v sync 48 / v back porch
40**.

## 2. Vendor / reference sources of the same driver on this disk

`locate` is not installed. `find ~/Downloads -name 'panel-waveshare*'` alone
times out; the targeted search found three copies and no mainline one:

| path | note |
|---|---|
| `Pi-H1-Linux-SDK/sources/quectel-src/kernel/qcom-6.6/drivers/gpu/drm/panel/panel-waveshare-dsi.c` | 800 lines, the vendor original (Quectel 6.6) |
| `1.7-QuecPi-QCLinux-BL01/sources/.../panel-waveshare-dsi.c` | same vendor file |
| `Pi-H1-Linux-SDK/build-qcom-wayland/tmp-glibc/work-shared/.../panel/panel-waveshare-dsi.c` | build copy of the same |
| `out/quectel-pi-h1/kernel/src/drivers/gpu/drm/panel/panel-waveshare-dsi.c` | **our** file, dropped in by `KERNEL_FILES` |
| `out/quectel-pi-h1/kernel/src/drivers/gpu/drm/bridge/waveshare-dsi.c` | unrelated DSI→DPI bridge driver that happens to ship in this tree |
| `out/quectel-pi-h1/kernel/src/arch/.../qcom/kodiak.dtsi` | SoC DTSI (see §3) |

There is **no mainline `panel-waveshare-dsi.c`** (the Waveshare panels only ever
existed as an RPi/Qualcomm vendor driver), so there is no upstream behaviour to
compare against.

`diff -u vendor ours` — only these differences, none in the DSI/modeset path:

| difference | ours vs vendor |
|---|---|
| `lcd_info` symbol | vendor `EXPORT_SYMBOL`, ours `EXPORT_SYMBOL_GPL` |
| `lcd_info.detected` publishing | ours sets `1` **at line 602, before** `drm_panel_add()`; vendor set it only via the shared header state |
| error exits | ours added `ws_panel_no_panel()` (515) so every non-deferral exit publishes `2` |
| `drm_panel_init()` | vendor calls it; ours assigns `funcs/dev/connector_type` (645-647) because it no longer exists in 7.2 |
| module init | ours added `ws_panel_init()` + `ws_panel_dt_available()` to publish `2` when no panel node is enabled |

Everything else — probe order, I2C register map, `udelay(800)`s, `prepare`/
`enable`, `mode_flags`, `lanes = 2`, mode tables — is byte-identical to the
vendor 6.6 driver. **Conclusion: the driver itself is not new behaviour; what is
new is that this upstream `drm_panel` is now attached to upstream msm's DSI0 on
this board.**

The vendor's *own* way of driving this panel was different and never used this
driver: `SR-QuecPi-QCLinux-BL01/sources/quectel-src/display-devicetree/display/dsi-panel-waveshare-8inch-video.dtsi`
drives it through the **qcom mdss panel** framework
(`qcom,mdss-dsi-panel-type = "dsi_video_mode"`, `burst_mode`, DSC-less,
`qcom,dsi-ctrl-num = <0>`, `qcom,dsi-phy-num = <0>`), i.e. the techpack/QCOM DRM
path, not the upstream msm + `drm_panel` path we use. So this exact
combination has never been validated by anyone, which matches PANEL.md's
"panel was never lit".

The vendor panel DT also disagrees with our timing table:

| | vendor mdss panel | our `ws_panel_10_1_mode` (used for 8.0") |
|---|---|---|
| lanes | lane 0,1 only (2/3 commented out) | 2 |
| h front porch | 20 | **156** |
| h back porch | 156 | **40** |
| h pulse width | 40 | **20** |
| v front porch | 40 | 40 |
| v back porch | 48 | **40** |
| v pulse width | 40 | **48** |
| frame rate | 60 | 60 (`clock 83333`) |
| htotal / vtotal | 1496 / 928 | 1496 / 928 (same totals) |

Front/back porch are swapped on both axes (totals identical, so the clocks still
come out legal). That is a wrong-picture bug, **not** by itself a system hang —
but it is the kind of thing that makes msm program a DSI timing it has never run.

## 3. DTS: what is actually connected to DSI0

`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`:

* `&mdss_dsi { ports { port@1 { endpoint@1 → lt9611_a (UXC), endpoint@2 →
  lt9611_uxd_in } } }` (lines 212-234), and the inherited **reg-less
  `mdss_dsi0_out` endpoint of port 1** is re-pointed at the panel at lines
  236-239 (`remote-endpoint = <&panel_in>; data-lanes = <0 1 2 3>`).
* The panel node is on i2c3 at 0x45 (lines 251-271) with `port { panel_in }` →
  `mdss_dsi0_out` (267-268), `switch-gpio tlmm 6`, `power-gpio tlmm 54`,
  `dsi-gpio tlmm 15` (256-258) — identical GPIOs and `vddio_i2c = vreg_l18b_1p8`
  to the vendor `qcs6490-idp-pi.dts` node (Pi-H1-Linux-SDK …:781-796), so the
  pin muxing described by the DTS is vendor-verified.
* `&mdss_dsi_phy { vdds-supply = <&vreg_l10c_0p88>; status = "okay" }` (241-244)
  — also identical to vendor (`…qcs6490-idp-pi.dts:954-957`), **but note
  `vreg_l10c_0p88` is simultaneously `&pcie0_phy`'s `vdda-phy-supply`
  (this DTS, lines 66-70)**. Unverified whether that matters; it is the only
  supply shared between the DSI PHY and a live consumer.

In the SoC DTSI, `mdss_dsi` **is** DSI0 (`kodiak.dtsi:5525`, `dsi@ae94000`,
`phys = <&mdss_dsi_phy>` at 5560, port@1 with a single reg-less
`mdss_dsi0_out` at 5576, PHY at 5601). Our board DTS therefore puts **three**
things on the one DSI0 port@1: endpoint 0 = panel, endpoint 1 = LT9611UXC,
endpoint 2 = LT9611UXD.

Which one wins is decided by `of_graph_parse_endpoint()`
(`out/.../kernel/src/drivers/of/property.c`): it defaults a missing `reg` to 0,
so the reg-less `mdss_dsi0_out` **is** endpoint 0. Two consequences:

1. `data-lanes = <0 1 2 3>` at line 238 is a 4-lane declaration while the panel
   device is 2-lane (driver line 234). msm computes the byte/pixel clocks from
   `dsi->lanes` (`dsi_host.c:638-659`), so this is inert for msm, but it is
   wrong and misleading; the vendor's own panel DT uses 2 lanes.
2. The panel node and the DSI node are mutual graph suppliers, which is why the
   boot logs contain the repeated
   `Fixed dependency cycle(s) with …/waveshare-panel@45`
   (`boot-serial.log:561,634,651,755,991-993,1061,1072`) — 9 times per boot.
   fw_devlink breaks the cycle, but this is the only structural oddity that is
   *new with the panel node present* and it is in the driver core, not in DRM.

## 4. `0001-dsi-bind-allow-missing-ext-bridge.patch` — real effect

`boards/quectel-pi-h1/kernel/patches/0001-dsi-bind-allow-missing-ext-bridge.patch`
loops `devm_drm_of_get_bridge(dev, dsi_node, 1, i)` for `i = 0..4` and, if
nothing is found, sets `ext_bridge = NULL` instead of returning the error.

With the panel present, endpoint 0 of port 1 is the panel node, so the loop
matches **on the first iteration** and does *not* produce the NULL the comment
claims:

* `devm_drm_of_get_bridge()` → `drm_of_find_panel_or_bridge(&panel, &bridge)`
  (`drivers/gpu/drm/drm_of.c`) finds the `drm_panel` (registered at 8.7 s by
  `drm_panel_add()`, driver line 664) → `panel_bridge = devm_drm_panel_bridge_add()`
  (`drivers/gpu/drm/bridge/panel.c:497-515`) → a **valid bridge** is returned.
* So `msm_dsi->next_bridge` = the Waveshare panel bridge and the encoder chain is
  `dpu_encoder → msm_dsi_bridge → panel_bridge(waveshare)`.

This is provable from the logs: `dsi_mgr_bridge_attach()`
(`dsi_manager.c:436-444`) calls `drm_bridge_attach(encoder, msm_dsi->next_bridge, …)`
unconditionally, and `drm_bridge_attach()` returns `-EINVAL` immediately when
that pointer is NULL (`drm_bridge.c:551-558`). Had it been NULL, the chain would
have printed `DRM_ERROR: failed to attach bridge…`, `failed to create dsi
connector: -22` (`dsi.c:266-271`) and `modeset_init failed for dsi[0]`
(`dpu_kms.c:631-635`), and **`[drm] Initialized msm` would never print**. It
printed. Therefore the panel bridge was attached.

Note this was already true *before* the patch: the pre-patch code looked up the
same `(port 1, endpoint 0)`. The arbitration patch changes only the fallback
order for UXC/UXD and is **not** the cause of the hang. The pre-arbitration
capture `log/2026-12-17-incremental-rootfs/boot-serial.log` (6quecpih1) shows a
panel-detected boot that also ends at `11.151606` — that capture has no note
saying whether it was still progressing, so treat "the older build hung too" as
**not verified**, but the code path was identical.

### The one thing the panel changes that runs by itself

msm's `msm_drm_bind()` ends with `msm_drm_kms_post_init()` (`msm_drv.c:179`),
and that function is (`msm_kms.c:381-389`):

```c
void msm_drm_kms_post_init(struct device *dev)
{
	…
	drm_kms_helper_poll_init(ddev);
	drm_client_setup(ddev, NULL);      /* <-- fbdev client, i.e. the first modeset */
}
```

`drm_client_setup()` runs the generic fbdev client, which programs the first
CRTC/connector state in the kernel on a work item — no userspace needed
(`drivers/gpu/drm/clients/drm_client_setup.c`: `drm_fbdev_client_setup()`, with
`CONFIG_DRM_FBDEV_EMULATION=y` in our `.config`). That is
exactly 150 ms before both logs go silent, and it is the point at which
`dsi_mgr_bridge_pre_enable()` → `dsi_mgr_bridge_power_on()` →
`msm_dsi_host_enable()` → DSI0 PHY/PLL/timing get programmed for the panel for
the first time. With no panel, the same commit runs against the LT9611 bridge
and the board boots.

## 5. A DEBUG UKI, without editing a tracked file

### 5a. How the cmdline is set

`tools/make-uki.sh` (native `ukify` branch lines 55-67, container branch 68-84)
passes `--cmdline="$CMDLINE"` to `ukify` (lines 63 and 79), and `CMDLINE` comes
from `boards/quectel-pi-h1/board.env:47` via `sdk_init()` in `tools/lib.sh:42-63`.
That file is sourced with plain assignments, so **an environment override of
`CMDLINE` does not work** (`tools/lib.sh:5` "environment always wins" applies
only to the `:=` variables such as `OUT`/`REPO`). There is no `CMDLINE_EXTRA`
hook either (`grep -rn CMDLINE tools/ build-firmware.sh` → only make-uki.sh).

So the no-tracked-edit way is to call `ukify` yourself with the same arguments
the script uses. The debos container has it: `docker run --rm debos-trixie:3
ukify --version` → `ukify 257`. Build artifacts needed all exist:
`out/quectel-pi-h1/rootfs-x/{boot/vmlinuz,initrd.img}-7.2.0-qcom-next-20260826`,
`out/quectel-pi-h1/rootfs-x/usr/lib/linux-image-7.2.0-qcom-next-20260826/qcom/qcs6490-quectel-pi-h1.dtb`,
`debian/quectel-pi-h1/hw/linuxaa64.efi.stub`.

### 5b. The commands (debug UKI next to the good one, originals untouched)

Requested set minus the inert options plus one addition (§5c explains why):

```
requested: initcall_debug ignore_loglevel printk.devkmsg=on
           dyndbg="module panel_waveshare_dsi +p; module msm +p"
           softlockup_panic=1 hardlockup_panic=1 nmi_watchdog=1
           rcupdate.rcu_cpu_stall_timeout=10 panic=0
kept     : initcall_debug ignore_loglevel printk.devkmsg=on
           rcupdate.rcu_cpu_stall_timeout=10 panic=0
added    : keep_bootcon      (keeps the early console registered)
dropped  : dyndbg=…, softlockup_panic=1, hardlockup_panic=1, nmi_watchdog=1
```

```bash
cd /home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK
KVER=7.2.0-qcom-next-20260826
OUT=$PWD/out/quectel-pi-h1
DBG='root=/dev/disk/by-partlabel/system rw rootwait console=tty0 console=ttyMSM0,115200n8 earlycon qcom_geni_serial.con_enabled=1 pcie_pme=nomsi rcupdate.rcu_expedited=1 rcu_nocbs=0-7 kpti=off kasan=off kasan.stacktrace=off no-steal-acc nokaslr swiotlb=128 mitigations=auto net.ifnames=0 initcall_debug ignore_loglevel printk.devkmsg=on keep_bootcon rcupdate.rcu_cpu_stall_timeout=10 panic=0'

docker run --rm \
  -v "$OUT/rootfs-x:/rootfs:ro" -v "$OUT:/out" \
  -v "$PWD/debian/quectel-pi-h1/hw:/stub:ro" \
  -v "$OUT/rootfs-x/usr/lib/linux-image-$KVER/qcom:/dtb:ro" \
  debos-trixie:3 bash -c "
    ukify build --stub=/stub/linuxaa64.efi.stub \
      --linux=/rootfs/boot/vmlinuz-$KVER \
      --initrd=/rootfs/boot/initrd.img-$KVER \
      --devicetree=/dtb/qcs6490-quectel-pi-h1.dtb \
      --cmdline='$DBG' \
      --os-release='@/rootfs/usr/lib/os-release' \
      --output=/out/linux-quectel-pi-h1-debug.efi"

# the two sanity checks make-uki.sh:86-103 does, on the debug file
python3 - <<'PY'
import struct
d=open('out/quectel-pi-h1/linux-quectel-pi-h1-debug.efi','rb').read()
pe=struct.unpack('<I',d[0x3c:0x40])[0]
n=struct.unpack('<H',d[pe+6:pe+8])[0]; o=struct.unpack('<H',d[pe+20:pe+22])[0]
secs=[d[pe+24+o+40*i:pe+24+o+40*i+8].rstrip(b'\x00').decode() for i in range(n)]
print('PE machine=0x%04x sections=%s' % (struct.unpack('<H',d[pe+4:pe+6])[0], ','.join(secs)))
PY
```

To put it on the board, replace only the **generated** artifact (not a tracked
file — `tools/make-uki.sh` reproduces it) and rebuild the ESP:

```bash
cp -a out/quectel-pi-h1/linux-quectel-pi-h1.efi out/quectel-pi-h1/linux-quectel-pi-h1.efi.good
cp -a out/quectel-pi-h1/linux-quectel-pi-h1-debug.efi out/quectel-pi-h1/linux-quectel-pi-h1.efi
tools/make-flash-image.sh quectel-pi-h1     # writes $OUT/flash/efi.img
# flash efi only (tools/make-flash-image.sh:113 copies $UKI to EFI/Linux/$ESP_UKI_NAME
# = linux-qcm6490-idp.efi, which is what the board UEFI loads)
```

Roll back with `mv out/quectel-pi-h1/linux-quectel-pi-h1.efi.good out/quectel-pi-h1/linux-quectel-pi-h1.efi`
and re-run `tools/make-flash-image.sh`.

### 5c. Which requested options are actually valid on *this* kernel

Checked against `out/quectel-pi-h1/kernel/obj/.config`:

| cmdline option | state in .config | verdict |
|---|---|---|
| `initcall_debug` | core param, always present (`init/main.c:779-780`) | **valid**; prints `calling …` for initcalls and `probe of <dev> returned N after X usecs` for every device probe (`drivers/base/dd.c:782-801`) — the last printed "probe of … returned" names how far boot got |
| `ignore_loglevel` | always present | **valid**, needed or the `probe of …` lines stay in the ring buffer |
| `printk.devkmsg=on` | `CONFIG_PRINTK=y` | **valid** (`kernel/printk/printk.c:144-176`); only affects /dev/kmsg write pacing |
| `keep_bootcon` | always present (`printk/printk.c:3871`) | **valid**; keeps the earlycon console registered (`printk.c:3986,4211`) |
| `panic=0` | always present | **valid** (also the current default: `CONFIG_PANIC_ON_OOPS` is not set) |
| `rcupdate.rcu_cpu_stall_timeout=10` | `CONFIG_RCU_CPU_STALL_TIMEOUT=21` | **valid** (documented at `Documentation/admin-guide/kernel-parameters.txt:6263`; the module param lives in `kernel/rcu/update.c:575-576`). 10 s stall reports instead of 21 s |
| `softlockup_panic=1` | `# CONFIG_SOFTLOCKUP_DETECTOR is not set` | **INERT** — no softlockup detector is compiled in |
| `nmi_watchdog=1` | `# CONFIG_HARDLOCKUP_DETECTOR is not set` | **INERT** (also needs `CONFIG_LOCKUP_DETECTOR`) |
| `dyndbg="module panel_waveshare_dsi +p; module msm +p"` | `# CONFIG_DYNAMIC_DEBUG is not set` | **INERT** — `dyndbg` does not even exist as a parameter |

Additional configuration gaps that decide how much a debug boot can tell us:

| option | value | consequence |
|---|---|---|
| `CONFIG_SOFTLOCKUP_DETECTOR` | not set | a CPU spinning in the kernel **cannot** report itself |
| `CONFIG_HARDLOCKUP_DETECTOR` | not set | same for a CPU with IRQs off |
| `CONFIG_DETECT_HUNG_TASK` | not set | a blocked task in D state is never reported |
| `CONFIG_WQ_WATCHDOG` | not set | a workqueue (which is where the fbdev modeset runs) is never reported |
| `CONFIG_PROVE_LOCKING` / `DEBUG_SPINLOCK` / `DEBUG_ATOMIC_SLEEP` | not set | deadlocks and atomic-context sleeps are silent |
| `CONFIG_DYNAMIC_DEBUG` | not set | no per-module debug you can switch on at runtime |
| `CONFIG_DEBUG_INFO` / `FRAME_POINTER` | `y` | symbolised stack traces work (useful once something does report) |

So the option list from the task is ~half inert. If a debug boot is done, add
the two lockup detectors + `CONFIG_DETECT_HUNG_TASK` + `CONFIG_WQ_WATCHDOG` to
`boards/quectel-pi-h1/kernel/board.config` and rebuild once (~50 min) — that is
what turns a silent hang into a named CPU with a stack. Boot-time-only additions
cannot do it.

Watch for this line in the debug boot: since 6.x the kernel prints
`Unknown kernel command line parameters "...", will be passed to user space.`
(`init/main.c:858`) — with `ignore_loglevel` it shows up and proves which of the
above were accepted.

### 5d. `modprobe.blacklist=panel_waveshare_dsi` — is it a good control?

It is cheap but **not a clean one**:

* the module is pulled in as a *dependency*: `lcd_panel_info.h`'s `lcd_info` is
  defined and exported by `panel-waveshare-dsi.c` (definition at line 55) and
  imported by `lontium-lt9611uxd.c` / the UXC patch, so `modprobe lt9611uxd`
  loads `panel_waveshare_dsi` regardless of blacklists (`modprobe.d` blacklists
  only block alias-driven autoload, not dependency loads).
* even if it did block it, the result is not "panel present but not attached": the
  i2c device gets no driver, no `mipi_dsi_attach`, no `drm_panel_add`, so
  `of_drm_find_panel()` returns `-EPROBE_DEFER`, endpoint 0 yields no bridge,
  endpoints 1/2 belong to LT9611 drivers that are also out, `next_bridge = NULL`,
  and the boot ends in `failed to create dsi connector: -22` with **no card at
  all** — i.e. it reproduces the PANEL.md "no /dev/dri" state, not a panel-lit
  state.

Duplicated already-available evidence: the panel-absent boots (LT9611UXD/HDMI)
are the same A/B and cost nothing.

## 6. Top three hypotheses, evidence, and the cheapest way to separate them

### H1 (primary) — the first automatic modeset on DSI0+panel never returns

Evidence *for*:

* `msm_drm_kms_post_init()` → `drm_client_setup()` (`msm_kms.c:381-389`) schedules
  the first commit from `msm_drm_bind()`, i.e. right after `drm_dev_register()`
  printed `[drm] Initialized msm` (`msm_drv.c:170-179`). Both hang captures go
  silent **152 / 154 ms** after that line, and GMU firmware loads in between —
  exactly that window.
* The chain provably ends at the panel bridge (§4) — otherwise the card could
  not have registered.
* With no panel the identical commit runs against the LT9611 bridge and boots.
* The panel path is the only part of the display stack that has never produced a
  frame on this board (PANEL.md), and its timing table is wrong (porch swap, §2).

Evidence *against* / caveats:

* nothing in msm's DSI enable path polls unboundedly: the 7 nm PLL lock is
  `readl_poll_timeout_atomic` with a 5 ms cap and prints
  `DSI PLL(%d) lock failed` (`dsi_phy_7nm.c:378-395, 500-520`), and
  `dsi_wait4video_done()` has a 70 ms timeout that prints
  (`dsi_host.c:1195-1215`). **None of those messages appear**, so the hang is
  before/outside every instrumented wait in the DSI driver — which is why this
  is still a hypothesis, not a conclusion.
* userspace output stops too, so either the console itself is wedged or the whole
  SoC is.

Cheapest separating experiment: the §5b debug UKI. `initcall_debug` +
`ignore_loglevel` makes every completed device probe print
(`drivers/base/dd.c:782-801`), so the last printed `probe of … returned` brackets
the hang; `rcupdate.rcu_cpu_stall_timeout=10` then fires a stall report (with a
stack, `FRAME_POINTER=y`) if a CPU has genuinely stopped; `keep_bootcon` keeps
the early console registered so we can tell "one CPU stuck" from "console dead".
One flash, no rebuild.

### H2 — the DSI0 PHY/DPU register access hangs the interconnect (a resource the panel path needs but the HDMI path never touches)

Evidence *for*:

* an AXI/AHB access to an unclocked/unpowered Qualcomm block stalls the master
  forever, with no Oops and no timeout — it matches "silence, no panic, no
  reboot" better than any bounded poll would.
* the DSI0 PHY shares `vreg_l10c_0p88` with the live `&pcie0_phy`
  (DTS 66-70 vs 241-244) — the one supply in the path that is not exclusive.
* the board's DP/eDP resources are already failing
  (`msm-dp-display … error -EINVAL: invalid resource (null)`, repeated 9-20× in
  every capture), i.e. the mdss side of this board is not fully described in the
  DTS we ship; DSI0 may be missing something similar.
* `dpu_kms`+`dsi` bring-up is what runs in the 150 ms window; the last few lines
  before the silence are unrelated remoteproc messages, which is what "the
  printing CPU died mid-stream" looks like.

Evidence *against*: the same DP/DSI0 blocks are already touched successfully
during `msm_drm_kms_init` (hardware revision read at `10.851`,
`dpu hardware revision:0x70020000`), so the blocks are powered at least once.

Cheapest separator: same debug boot (a hard hang produces **zero** further output
and **no** RCU stall dump visible; a CPU-only stall produces a stall dump naming
the CPU and its stack). If it is H2, the second boot must enable
`CONFIG_WQ_WATCHDOG`/lockup detectors (rebuild) or use JTAG.

### H3 — a userspace-triggered panel I2C/backlight access wedges geni-i2c3

Evidence *for*:

* the panel driver is the only new I2C client introduced by this change, and its
  very first accesses (`i2c_read(0x01)`, `0xc0/0xc2/0xac`) are immediately
  followed by the mux being flipped to the panel (`switch-gpio` low at line 661);
  if the mux/pull-ups are wrong, later transfers can stall the geni controller.
* `devm_backlight_device_register()` (649) creates
  `/sys/class/backlight/ws-ts-dsi`, so udev + `systemd-backlight@…` will write
  brightness from userspace within the same seconds window, and every such write
  is two I2C transfers (486-492).
* in the earlier PANEL.md boot the panel answered `-EIO/-ENXIO` intermittently
  (`I2C read failed: -6`, `Error: Read failed` from `i2cget`), so this panel's
  I2C link on this board is already known to be marginal.

Evidence *against*: the panel's I2C probe succeeded in all three captures
(`panel detected number:1`), and `i2c_smbus_*` time out with an error print
rather than hanging — we would expect `geni_i2c` timeout messages.

Cheapest separator: the same debug boot plus **not** the panel-driver-blacklist
idea (§5d) but the *next* run after it — if H1/H2 are excluded, the remaining
cheap check is whether the wedge needs the backlight device at all (e.g. boot
with `systemd.unit=rescue.target`, which skips `systemd-backlight@`; the fbdev
modeset still happens, so this separates the two H3 sub-cases only).

### Order to work them

1. One flash with the §5b debug UKI: `initcall_debug ignore_loglevel
   rcupdate.rcu_cpu_stall_timeout=10 keep_bootcon panic=0`. Answers "how far did
   boot get" and "is anything alive".
2. One kernel rebuild adding `CONFIG_SOFTLOCKUP_DETECTOR`,
   `CONFIG_DETECT_HUNG_TASK`, `CONFIG_WQ_WATCHDOG` (and
   `CONFIG_HARDLOCKUP_DETECTOR` if it links) to
   `boards/quectel-pi-h1/kernel/board.config`. Without these the kernel simply
   cannot report a hang, so no amount of flashing helps.
3. Only then look at fixing the panel path — starting with the porch swap in
   `ws_panel_10_1_mode` and the 4-lane `data-lanes` in the DTS, both of which are
   provably wrong against the vendor DT.

## 7. Not verified / explicitly out of scope

* Not measured: whether either hang boot was actually dead or only its console
  was; nothing was sent to the board.
* Not verified: that `boot-serial.log` (6quecpih1) was a hang and not an
  interrupted capture — no note exists in that directory.
* Not verified: any register-level behaviour of the DSI PHY on this board; all
  statements about msm internals are from the source in
  `out/quectel-pi-h1/kernel/src`, not from hardware.
* Not verified: whether the `Fixed dependency cycle(s)` warnings contribute
  anything; they are logged but fw_devlink resolves them.
