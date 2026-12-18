# DSI panel validation — third board (Waveshare DSI panel fitted)

Image: the same artefacts as `BOARD.md` (`efi.img` + `system-small.img`).
Kernel `7.2.0-qcom-next-20260826 #1quecpih1`.
Date: 2026-12-16, 17:07–17:24 local. No tracked file was edited by this task.

## Verdict

| Check | Expected | Measured | Verdict |
|---|---|---|---|
| panel driver probed | panel recognised, DSI grabbed | module loaded, probe ran, **panel rejected** (`panel not connected (-6)`) | **FAIL** |
| DSI connector `connected` with a mode | `connected` + `modes` | **no DSI connector at all** — no `card0`, no `/dev/dri` | **FAIL** |
| no Oops / panic | 0 | `dmesg \| grep -icE 'Oops\|panic\|BUG:'` → `0` | **PASS** |

So: board boots to a root shell, no crash, but the display stack never comes up.
There is nothing to light: with no DRM card the DSI connector does not exist.

## Flash

Two qdl runs were needed. Both wrote only `efi` + `system` (`rawprogram0.xml`).

`7-qdl-panel.log` (first, 17:07–17:08):

```
Flashing device (PID 0x9008, serial: EBAF82C6)
Sahara: sending prog_firehose_Qcm6490_ddr.elf (1040384 bytes)
waiting for Firehose programmer...
flashed "efi" successfully at 174762kB/s
flashed "system" successfully at 164482kB/s
```

After it the board re-enumerated as `05c6:9008` (device 078 → 079) and the UART
stayed at 0 bytes for 6 min. Reflashed on lead's instruction into
`7-qdl-panel-2.log` (17:12), identical output, same chip serial `EBAF82C6`.
After this run the EDL device disappeared at 17:12:30.

## Boot: the board reset once, then came up

`7-serial-panel.log` contains **two** boots (line numbers in that file):

| Line | Event |
|---|---|
| 3 | XBL `BOOT.MXF.1.0.c1-00475-KODIAKLA-1`, `Boot Interface: UFS`, `Secure Boot: Off` |
| 341 | `[ 0.000000] Linux version 7.2.0-qcom-next-20260826 … #1quecpih1` |
| 1454 | `[ 11.332997] lt9611uxd 0-0041: Failed to write unlock register: -6` |
| 1455 | `[ 11.359787] ws_touchscreen 3-0045: I2C read failed: 1` |
| 1469 | boot 1 ends here — no panic message, board restarts |
| 1470 | XBL header again (second power-on) |
| 1801 | `[ 0.000000] Linux version …` (second boot) |
| 2936 | `[ 13.519414] lt9611uxd 0-0041: failed to read chip id.` |
| 2937 | `[ 13.531137] ws_touchscreen 3-0045: I2C read failed: -6` |
| 3022 | `debian login:` (t≈23.7 s of the second boot) |

First UART byte arrived 17:15:2x, i.e. ~3 min after qdl returned; nothing during
that window (this is why the first flash looked like a hang). Login `root` /
`debian` succeeded; the shell above is root.

## Console output, verbatim

`uname -r`:

```
7.2.0-qcom-next-20260826
```

`lsmod | grep -E 'panel|waveshare|lt9611|msm|dsi'`:

```
panel_waveshare_dsi    20480  0
lontium_lt9611uxd      28672  1 panel_waveshare_dsi
msm                  1863680  0
ubwc_config            24576  2 qcom_iris,msm
drm_client_lib         12288  1 msm
mdt_loader             12288  3 qcom_iris,msm,qcom_q6v5_pas
ocmem                  16384  1 msm
drm_gpuvm              45056  1 msm
drm_exec               12288  2 msm,drm_gpuvm
gpu_sched              69632  1 msm
drm_display_helper    233472  1 msm
drm_dp_aux_bus         16384  1 msm
drm_kms_helper        221184  6 msm,display_connector,lontium_lt9611uxd,aux_bridge,drm_display_helper,drm_client_lib
drm                   729088  12 gpu_sched,panel_waveshare_dsi,drm_kms_helper,msm,drm_exec,display_connector,drm_gpuvm,lontium_lt9611uxd,aux_bridge,drm_display_helper,drm_client_lib,aux_hpd_bridge
llcc_qcom              53248  1 msm
backlight              24576  3 panel_waveshare_dsi,drm_display_helper,drm
```

`ls /dev/dri`:

```
ls: cannot access '/dev/dri': No such file or directory
```

`ls -l /sys/class/drm/`:

```
total 0
-r--r--r-- 1 root root 4096 Apr 13 19:41 version
```

`for c in /sys/class/drm/card?-*; do echo $c $(cat $c/status) $(cat $c/enabled); head -3 $c/modes; done`:

```
cat: '/sys/class/drm/card?-*/status': No such file or directory
/sys/class/drm/card?-*
head: cannot open '/sys/class/drm/card?-*/modes' for reading: No such file or directory
```

`dmesg | grep -iE 'waveshare|panel|dsi|lt9611|drm' | grep -v 'dependency cycle' | tail -40`
(second boot; `lt9611uxc` was modprobed by hand at t=223 s, which added it to
`lsmod` — the block above was captured before that):

```
[    3.107044] msm_serial: driver initialized
[    4.087222] 994000.serial: ttyMSM0 at MMIO 0x994000 (irq = 119, base_baud = 0) is a MSM
[    4.155187] printk: legacy console [ttyMSM0] enabled
[    4.184331] 99c000.serial: ttyHS1 at MMIO 0x99c000 (irq = 120, base_baud = 0) is a MSM
[    4.251181] sdhci_msm 8804000.mmc: Got CD GPIO
[    5.479204] msm-dp-display ae90000.displayport-controller: error -EINVAL: invalid resource (null)
  (… repeated 9x …)
[    6.482993] msm-dp-display aea0000.edp: error -EINVAL: invalid resource (null)
  (… repeated …)
[    9.884401] systemd[1]: Starting modprobe@drm.service - Load Kernel Module drm...
[   13.512468] lt9611uxd 0-0041: Failed to write unlock register: -6
[   13.519414] lt9611uxd 0-0041: failed to read chip id.
[   13.537118] panel not connected (-6), DSI stays on LT9611
```

`systemctl --failed --no-pager`:

```
  UNIT                   LOAD   ACTIVE SUB    DESCRIPTION
● tee-supplicant.service loaded failed failed TEE Supplicant

1 loaded units listed.
```

`journalctl -b -u gdm --no-pager | tail -15`:

```
Apr 13 19:43:31 debian systemd[1]: gdm.service: Scheduled restart job, restart counter is at 16.
Apr 13 19:43:31 debian systemd[1]: Starting gdm.service - GNOME Display Manager...
Apr 13 19:43:31 debian systemd[1]: Started gdm.service - GNOME Display Manager.
Apr 13 19:43:41 debian gdm-autologin][1778]: gkr-pam: no password is available for user
Apr 13 19:43:41 debian unix_chkpwd[1783]: account gnome-initial-setup has password changed in future
Apr 13 19:43:41 debian gdm-autologin][1778]: pam_unix(gdm-autologin:session): session opened for user gnome-initial-setup(uid=107) by gnome-initial-setup(uid=0)
Apr 13 19:43:41 debian gdm-autologin][1778]: gkr-pam: couldn't unlock the login keyring.
Apr 13 19:43:41 debian gdm3[1751]: Gdm: GdmSession: no session desktop files installed, aborting...
Apr 13 19:43:41 debian systemd[1]: gdm.service: Main process exited, code=killed, status=5/TRAP
Apr 13 19:43:41 debian systemd[1]: Failed with result 'signal'.
Apr 13 19:43:43 debian systemd[1]: gdm.service: Scheduled restart job, restart counter is at 17.
```

## Why the panel check failed — measurements only

Facts collected on the running board:

1. Display platform devices exist and are bound:
   `ae00000.display-subsystem -> msm-mdss`, `ae01000.display-controller -> msm_dpu`,
   `ae94000.dsi -> msm_dsi`.
2. Yet no DRM card is registered: `/sys/class/drm` holds only `version`, and
   there is no `/dev/dri` at all (not even `renderD128`).
3. `panel_waveshare_dsi` is loaded and its detect ran, but it rejected the panel:
   boot 1 read the panel register and got `1` (logged as
   `I2C read failed: 1` — see the driver bug below), boot 2 got `-6` and printed
   `panel not connected (-6), DSI stays on LT9611`. `panel detected number:` was
   never printed in either boot.
4. The panel does not answer I2C now, independently of the driver:
   `i2cget -y 3 0x45 0x01` → `Error: Read failed`.
5. `lt9611uxd 0-0041` also fails (`failed to read chip id`, `-6`), so the
   HDMI bridge does not attach either.
6. `dmesg | grep -icE 'Oops|panic|BUG:'` → `0`; no panic in the console log.
7. No `/sys/class/gpio`, no `gpioinfo` on the image, so the switch/power GPIO
   state (`switch-gpio` tlmm 6, `power-gpio` tlmm 54, `dsi-gpio` tlmm 15 per
   `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`) could not be inspected
   without new tooling; **not verified**.

Reading (hypothesis, **not verified** by a rebuild): on the second board the
LT9611 attached, which completed the DSI component chain and produced `card0`.
Here both the panel driver (`-ENODEV`) and the LT9611 (`-EIO`) fail, so the
`msm-mdss` component master never finishes its bind and no DRM card is created —
which explains `/dev/dri` being absent rather than merely empty. The panel probe
returning a valid byte once (boot 1) and `-ENXIO` later (boot 2, and `i2cget`
now) points at the panel/mux power sequencing, not at DRM.

Driver issue worth fixing while there: `ws_panel_i2c_read()`
(`le2.1/kernel/drivers/gpu/drm/panel/panel-waveshare-dsi.c:380`) logs a failure
for every non-zero byte value because the test is `if (ret)` instead of
`if (ret < 0)`; a healthy read of `0x01` therefore prints
`I2C read failed: 1`. The caller checks `data < 0`, so this is a misleading log
only, not the cause of the failure.

## Notes

- The Waveshare compatible in the board DTS is `waveshare,8.0inch-panel`; the
  module's modaliases list `waveshare,13.3inch-2lane-panel`. The driver did bind
  to the node (its probe ran and printed the panel messages), so the alias
  mismatch is not what stopped it — but the panel model in the DTS is worth
  re-checking against the physical panel.
- Raw console: `7-serial-panel.log` (continuous, 251 KB, two boots).
  qdl: `7-qdl-panel.log`, `7-qdl-panel-2.log`.
- Console tee for this run: `console-tee.py /dev/ttyUSB0 …/7-serial-panel.log /tmp/serial-tx`.
- The first flash's 6-minute silence and boot 1's reset at ~11.4 s were not
  explained; both were resolved by reflashing and by the board's own reset.
