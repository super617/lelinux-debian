---
name: atci-factory-debug
description: >-
  Debug and operate the Quectel Pi H1 AT/ATCI factory-mode path on Debian:
  no AT response on the USB AT port, `AT`/`ATI` returning empty or `ERROR`,
  `AT+QMAC` MAC read/write, `AT+QFCT="done"`, `fct_done_flag` factory flag
  (factory mode / 产测), USB ACM gadget or `ttyGS0`/`ttyACM*` missing, the
  `atci`/`fct-usb-client`/`quectel-atci-done` services, factory-mode
  sleep/screen-off prevention and restore, and `fan_ctrl`/`pwmfan` hwmon
  control. Use when asked why the AT port does not answer, how to enter
  or exit factory mode, or why the fan does not follow temperature. Not for
  generic camera, audio or display bring-up — use those skills (audio-wcd9370,
  display); not for flashing mechanics — see flash.
---

# atci-factory-debug: AT/ATCI factory mode, ACM port and fan control on Pi H1

## 1. Scope

This skill covers the Debian implementation under `boards/quectel-pi-h1/sources/atcid/`:
the trimmed `atcid` AT daemon, the C-only `atci_media` helper, `fct_done_flag` service gating, the conditional
USB ACM function added to the `adbd-usb-gadget` flow, `fct_client` Type-C lock,
and `fan_ctrl` PWM control. It answers: why no `/dev/ttyACM*` appears, why an AT
command returns `ERROR` or empty, how to enter/exit factory mode safely, and why
the fan hwmon or temperature response is wrong. Not covered: camera/audio/display
bring-up (`audio-wcd9370`, `display`), board flashing (`flash`), kernel rebuild
details (`kernel-build`), and deliberately unported QLI/Yocto features.

## 2. Debian vs QLI 1.7 (Yocto) differences

Do not apply QLI recipes or commands blindly; these facts differ on Debian H1:

| Topic | Debian H1 (this SDK) | QLI 1.7 / Yocto reference |
|---|---|---|
| USB gadget identity | `adbd` gadget VID/PID `0x18d1:0x0100` ("Google Inc."), ACM function added conditionally | custom `0x05c6:0x902d` RNDIS+DIAG+ADB+ACM composition |
| ACM presence | wrapper adds/removes `acm.usb0` in configfs gadget `g1` | qusb `usb_init` / `run_902D` |
| AT source | `boards/quectel-pi-h1/sources/atcid/` (trimmed C daemon) | `layers/meta-quectel/recipes-quectel/atcid/files/` |
| Package | `quectel-pi-h1-atci` (`1.0.0+<rev>`) from `tools/build-source-debs.sh` | `atcid` Yocto recipe |
| `AT+QFCT="done"` | creates flag, sync, stops `atci-screen-hold`/`atci`/`fct-usb-client`, restores sleep/screen state (`atci_pre.sh --restore`), restarts `adbd`, starts `fan_ctrl` | also stops gdm, deletes user `pi` and `/home/pi`, removes gdm config |
| Sleep/screen hold | `atci_pre.sh` runtime-masks sleep targets, `consoleblank=0`, GNOME idle/lock/power timeouts from `atci.service` `ExecStartPre=` and `atci-screen-hold.service`; normal boot restores leftovers via `atci-pre-restore.service` | no equivalent |
| `pi-cleanup` / user cleanup | not shipped; Debian owns user accounts, persistence and time sync | `pi-cleanup.sh` stops/removes `pi`, mounts persist, repairs fs |
| `fct_client` lock | kernel patch `0022-usb-typec-ucsi-add-fct-client-mode.patch`, set by `fct_usb_client.sh` | same kernel concept, different recipe/script wiring |
| Fan control | `fan_ctrl.sh` finds hwmon by name `pwmfan`, selects CPU thermal zone by type | same concept, Yocto unit paths |
| fan LED / config tools | no `qpi-config`, no `/sys/class/leds/fanfan`; write hwmon directly | `qpi-config fan` / LED class path |

Prerequisites for any factory/AT testing on this SDK: kernel patch `0022`
(adds `/sys/module/typec_ucsi/parameters/fct_client`) and the board DTS
`fanfan: pwm-fan` node with pinctrl (`fanfan_pwm_ctrl_default`,
`fanfan_tach_default`). Both are in `23quecpih1`.

## 3. Which mode is the board in?

A single 0-byte file decides everything:

```sh
ls /var/persist/fct_done_flag >/dev/null 2>&1 && echo NORMAL || echo FACTORY
```

| Component | Factory mode (flag absent) | Normal mode (flag present) |
|---|---|---|
| `atci.service` | active (`ConditionPathExists=!flag`); `ExecStartPre=atci_pre.sh` applies sleep/screen hold | inactive / skipped at start |
| `fct-usb-client.service` | active, writes `fct_client=1` | inactive / skipped at start |
| `atci-screen-hold.service` | active, `atci_pre.sh --loop` re-applies screen settings every 5 s while flag absent | inactive / skipped at start |
| `atci-pre-restore.service` | inactive (`ConditionPathExists=!flag`) | active, `atci_pre.sh --restore` undoes leftover state |
| `fan_ctrl.service` | inactive (fan driven by AT) | active |
| sleep/suspend targets, `consoleblank`, GNOME idle/lock/power | runtime-masked / `0` / disabled (state in `/var/lib/quectel-atci-pre`) | unmasked / restored |
| `/sys/module/typec_ucsi/parameters/fct_client` | `Y` | `N` |
| USB role (`a600000.usb-role-switch/role`) | `device` | UCSI-controlled |
| Board `/dev/ttyGS0` | present | absent |
| Host `/dev/ttyACM*` for the board | present (CDC ACM function) | absent |
| `pwmfan` hwmon | present, initial `pwm1=255` | present, `pwm1=85`, `pwm1_enable=1` |
| `adbd` / adb | active | active |

Exact checks on the board:

```sh
cat   /sys/module/typec_ucsi/parameters/fct_client
systemctl is-active atci fct-usb-client fan_ctrl
ls -l /dev/ttyGS0
cat   /sys/class/usb_role/a600000.usb-role-switch/role
for d in /sys/class/hwmon/hwmon*; do
  [ "$(cat "$d/name" 2>/dev/null)" = pwmfan ] && echo "$d" && \
    cat "$d/pwm1" "$d/pwm1_enable" "$d/fan1_input"
done
journalctl -b -u atci -u fct-usb-client -u fan_ctrl -u adbd --no-pager | tail -50
```

**Condition pitfall:** systemd evaluates `ConditionPathExists=` only when a unit
starts. Removing or creating the flag at runtime does not start or stop any
service; restart the units or reboot (and see the QFCT transition in §6).

## 4. Finding the board's host AT port

The host may have several `/dev/ttyACM*` devices (other CDC ACM boards, dev
kits). Never assume `/dev/ttyACM0` is the target.

```sh
ls -l /sys/class/tty/ttyACM*/device
lsusb | grep -E '18d1:0100|05c6:9008|Google Inc'
# map ttyACM to USB port path, then correlate with the board's USB port:
readlink -f /sys/class/tty/ttyACM1
# e.g. .../usb4/4-2/4-2.2/4-2.2:1.1 -> port 4-2.2, interface 1
```

Pick the `ttyACM*` whose USB path matches the physical port of the target board.
Confirm identity from the board side with `systemctl is-active atci` and
`ls /dev/ttyGS0`, then verify the host port with a short `AT` transaction.

Permissions and line settings: the user must be in the `dialout` group
(`ls -l /dev/ttyACM*` shows `crw-rw---- root dialout`; re-login after
`usermod -aG dialout <user>`). Use 115200 8N1, raw mode, no flow control.
`ttyGS0`/USB ACM is baudless, but 115200 8N1 is the conventional setting.

Minimal pyserial and `termios` examples:

```python
import serial, time
ser = serial.Serial('/dev/ttyACM1', 115200, timeout=2)
ser.write(b'AT\r'); time.sleep(0.2); print(ser.read(ser.in_waiting or 256)); ser.close()
# termios raw mode (no extra packages)
import os, tty
fd = os.open('/dev/ttyACM1', os.O_RDWR | os.O_NOCTTY); tty.setraw(fd)
os.write(fd, b'AT\r'); time.sleep(0.2); print(os.read(fd, 512)); os.close(fd)
```

If the port was just enumerated, retry opening briefly: ModemManager or another
tool may momentarily hold it (`Device or resource busy`); check `lsof
/dev/ttyACM*` for a competing process.

## 5. AT command reference (verified on Debian H1)

Operation parsing pitfall: the dispatcher splits on `=` and `?`, so a bare
command is an **ACTION** (`AT+QMAC`), `AT+XXX?` is **READ**, `AT+XXX=...` is
**SET**, and `AT+XXX=?` is **TEST**. A handler that accepts only READ can
return empty/ERROR for the bare ACTION form. This was a real bug: `ATI` and
`AT+QMAC` were empty/ERROR until handlers accepted the bare ACTION form. Both
are fixed in `23quecpih1`; when adding a command, accept ACTION where the
syntax has no parameter.

| Command | Verified behavior on Debian H1 |
|---|---|
| `AT` | `OK` |
| `ATI` | `Quectel` / `QCS6490` / `Revision: <ati_vesion>` (default `QSM565DWFPARL1A01`) / `OK` |
| `AT+GMI` / `AT+CGMI` | `Quectel` |
| `AT+GMM` / `AT+CGMM` | project name (default `QSM565DWF`) |
| `AT+GMR` / `AT+CGMR` / `AT+QGMR` | `Quectel` / `QCS6490` / `Revision: <full rev>` (default `QSM565DWFPARL1A01_BP01.001_Linux6.6.38_V01`) / `OK` |
| `AT+QHVN` | `+QHVN: R1.0` |
| `AT+QSVN` | `+QSVN: DEBIAN/STD` (custom name) |
| `AT+QAPSUB` / `AT+CSUB` | `APSubEdition: V01` / `SubEdition: V01` (subversion) |
| `AT+QTEMP` | one `+QTEMP:"<zone>","<tenths C>"` line per thermal zone, then `OK` |
| `AT+QMAC` or `AT+QMAC?` | `+QMAC: <12 hex no colons>` read from `/var/persist/mac_addr` |
| `AT+QMAC="MACR",0` | `MACR: "<12 hex>"` |
| `AT+QMAC="MACW",0,<12 hex>` | writes colon-formatted MAC to `/var/persist/mac_addr`, sync, `OK` |
| `AT+FANON` / `AT+FANOFF` | sets `pwm1_enable=1`, `pwm1=255` / `pwm1=0` with readback check |
| `AT+QFCT="done"` | creates `/var/persist/fct_done_flag`, sync, starts transition service, `OK` |
| `AT+CFUN=1,1` / `AT%REBOOT` | schedules reboot after replying `OK` |
| `AT+QCFG="dumpenable"` | query `DumpEnable: 0/1`; `AT+QCFG="dumpenable",1` writes `full` to `qcom_scm` `download_mode` |
| `AT+QUSBMODE` | reads `/sys/class/udc/a600000.usb/current_speed`; `+QUSBMODE: 3` (super-speed) or `2` (high-speed) |
| `AT+QREDDAVN` | `+QREDDAVN: PIH1LINUXREDDAVN001` |
| `AT+CCLK?` / `AT+CCLK="yy/MM/dd,hh:mm:ss±tz"` | reads/sets system time (SET also accepts the quoted form) |
| `AT+CSDF?` / `AT+CSDF=...`, `AT+CMEC?` / `AT+CMEC=...`, `AT+VZWATCICFG?` / `=...` | local configuration values |
| `AT+CARDGET` | `df -h` filtered for `/media` and `/mnt` |
| `ATE0` / `ATE1` / `ATQ0V1E` | toggles echo on the AT port |
| `AT+HEADSET_START` / `AT+HEADSET_STOP` | `OK` spawns/stops the C helper `/usr/lib/quectel-pi-h1/atci_media`; checks `Headset Jack` evdev, resolves PipeWire `Headset microphone`/`Headphones` node IDs dynamically via `wpctl`, records 3 s with `pw-record`, computes peak/RMS in C, plays with `pw-play`; log `/tmp/atci_headset.log`, pidfile `/run/atci-headset.pid` |
| `AT+CAMERA0_START` / `AT+CAMERA1_START` / `AT+CAMERA2_START` / `AT+CAMERA_STOP` | `OK` spawns/stops `atci_media`: V4L2 `/dev/video10` NV12 1280x720 30 fps into an xdg-shell Wayland window; H1 has one camera so all three aliases use it; log `/tmp/atci_camera.log`, pidfile `/run/atci-camera.pid` |

Media helper notes: `atci_media` is compiled C (no Python or shell helper).
`HEADSET_START` returns `OK` after spawning; the helper logs `PASS` and exits
on its own, but its pidfile is cleaned only by `HEADSET_STOP` (or camera stop
for the camera pidfile). PipeWire node/session IDs are looked up at runtime,
never hardcoded. The helper's WAV normalization gain and headphone sink-volume
save/restore logic works, and headset-mic capture is fixed with caveats
(known-issues I8; jack `hp=1 mic=0` is expected under HEADPHONE
classification). Camera visuals and audible playback are not visually/audibly
verified; logs report `window ready` and measured peak/RMS.

Unknown or unported commands return `ERROR` immediately (no backend socket can
block). Bare `AT+CSDF`, `AT+CMEC`, `AT+VZWATCICFG`, `AT+CCLK` without `?` or
arguments return `ERROR`; use the `?`/value forms.

Deferred or dropped in `boards/quectel-pi-h1/sources/atcid/TODO.md`:
`AT+QNVW`/`AT+QNVR` (NV MAC persistence; verify Debian persist paths),
`AT+QADC`, `AT+QSCLK`, `AT+QTEST`, `AT+QPCIE`, `AT+QFTCMD`, `AT+IPR`,
`AT+QBASELINE`, `AT+EGMR`, `AT+QWSETMAC`, `AT+QUIMSLOT`; QLI LED, 40-pin,
`AT+SSDTEST`, hardware `AT+KEYGET` paths and the `AT+QFCT`
WiFi/BT/ETH/BLE branches are deliberately dropped (Yocto binaries, unsafe or
no Debian backend). `AT+KEYGET` currently reports zero keys.

### 5.1 Version queries and buildconfig

Version strings come from `boards/quectel-pi-h1/sources/atcid/buildconfig.env`
(defaults `QUECTEL_PROJECT_NAME=QSM565DWF`,
`QUECTEL_PROJECT_REV=QSM565DWFPARL1A01_BP01.001_Linux6.6.38_V01`,
`QUECTEL_CUSTOM_NAME=DEBIAN/STD`) compiled into generated
`quectel-buildconfig-gen.h`; override any of these environment variables at
build time, e.g. `QUECTEL_PROJECT_NAME=TESTPROJ \
QUECTEL_PROJECT_REV=TEST_BD01_V09 QUECTEL_CUSTOM_NAME=LINUX/DBG \
tools/build-source-debs.sh quectel-pi-h1`.

The deb installs `/etc/build_version_wf` (0644), matching the RK version-query
convention with fields `mainversion=<full rev>` (AT+GMR/QGMR),
`subversion=<trailing V<digits>, fallback V01>` (AT+QAPSUB/CSUB), and
`ati_vesion=<rev before first '_', else full rev>` (ATI). `atcid` reads this
file at startup with compiled-header fallbacks. Note the ATI/GMR split: ATI
shows only the short `Revision: QSM565DWFPARL1A01`, while GMR/CGMR/QGMR show
the full `QSM565DWFPARL1A01_BP01.001_Linux6.6.38_V01`.

## 6. Factory mode enter / exit and ACM gadget internals

### 6.1 Enter factory mode (flag absent)

The flag lives on the persist partition (`/dev/sda2`, ext4, `/var/persist`);
flashing `efi`/`system` does not remove it. Always back it up first:

```sh
adb -s <serial> shell 'cp -a /var/persist/fct_done_flag /root/fct_flag_bak; ls -l /root/fct_flag_bak'
adb -s <serial> shell 'rm -f /var/persist/fct_done_flag; sync; reboot'
```

Wait for the board to return, then verify: flag absent, `fct_client=Y`, USB
role `device`, `atci` and `fct-usb-client` active, `fan_ctrl` inactive,
`/dev/ttyGS0` exists, host board `ttyACM*` enumerates. Reboot is the verified
path because unit conditions and the gadget role are re-evaluated at boot.

### 6.2 Exit factory mode: `AT+QFCT="done"`

Send on the board's host `ttyACM*`:

```
AT+QFCT="done"
```

Source behavior (`atcid.c`, `scripts/quectel-atci-done`): create/truncate
`/var/persist/fct_done_flag`, `fsync`+`sync`, reply `OK`, then start
`quectel-atci-done.service`. After ~1 s that unit stops `fct-usb-client.service`
and `atci.service`, restarts `adbd.service`, and starts `fan_ctrl.service`.
Unlike QLI it does **not** delete the `pi` user, home directory or gdm config,
and does not create `/opt/persist_backup`.

Measured transition on `23quecpih1`: within ~3 s the flag exists (0 bytes),
`fct_client=N`, `atci`/`fct-usb-client` inactive, `fan_ctrl` active,
`/dev/ttyGS0` gone, host board `ttyACM*` removed, `pwm1` back to 85, adb alive.
Verify explicitly:

```sh
adb -s <serial> shell 'ls -l /var/persist/fct_done_flag; cat /sys/module/typec_ucsi/parameters/fct_client; systemctl is-active atci fct-usb-client fan_ctrl; ls /dev/ttyGS0 2>&1'
ls -l /dev/ttyACM* 2>&1   # board port must be gone; other ACM devices may remain
```

Restore the backup if the test must return to the previous state:
`cp -a /root/fct_flag_bak /var/persist/fct_done_flag` (or remove it to stay in
factory mode), then reboot so unit conditions are re-evaluated.

### 6.3 Factory-mode sleep/screen-off prevention and restore

`atci_pre.sh` prevents the board idling, blanking or suspending during factory
mode; state lives under `/var/lib/quectel-atci-pre/` (`masked`,
`consoleblank.orig`, `gs-values`).

- `atci.service` runs `ExecStartPre=/usr/sbin/atci_pre.sh` (default apply mode)
  only when factory mode starts (`ConditionPathExists=!flag`). Default mode
  runtime-masks `sleep.target`, `suspend.target`, `hibernate.target` and
  `hybrid-sleep.target` (`systemctl mask --runtime`, recorded in `masked`), sets
  `/sys/module/kernel/parameters/consoleblank` to `0` when writable (the sysfs
  parameter is read-only `0444` on the current kernel and already reads `0`, so
  the write is suppressed, without a Permission denied log), and for each active
  `loginctl` session with a `/run/user/<uid>/bus` applies GNOME `gsettings`
  (saving originals in `gs-values`):
  `org.gnome.desktop.session idle-delay=uint32 0`,
  `org.gnome.desktop.screensaver lock-enabled=false`,
  `idle-activation-enabled=false`,
  `org.gnome.settings-daemon.plugins.power sleep-inactive-ac-timeout=0`,
  `sleep-inactive-battery-timeout=0`.
- `atci-screen-hold.service` (`ConditionPathExists=!flag`, `After=local-fs.target
  systemd-logind.service`, deliberately **not** `After=graphical.target` to
  avoid a boot ordering cycle) runs `atci_pre.sh --loop`; it becomes active at
  factory boot and every 5 s reapplies the screen/consoleblank settings
  (`--screen-only`), exiting once `fct_done_flag` appears, so late or
  re-logged-in sessions are covered.
- Exit via `AT+QFCT="done"`: `quectel-atci-done` stops
  `atci-screen-hold.service`, `fct-usb-client.service` and `atci.service`, runs
  `atci_pre.sh --restore` (unmask the recorded targets with `systemctl unmask
  --runtime`, restore original `consoleblank`, restore/reset recorded gsettings
  — waiting up to 30 s for a user session bus and leaving pending entries in
  `gs-values` otherwise — remove `/var/lib/quectel-atci-pre` when fully
  restored), restarts `adbd.service`, and starts `fan_ctrl.service`.
- Normal boot with the flag present runs `atci-pre-restore.service`
  (`ConditionPathExists=flag`, `After=local-fs.target`, oneshot
  `atci_pre.sh --restore`), undoing leftover persistent state after manual flag
  edits or an unclean shutdown; it also waits up to 30 s for the user bus
  before restoring gsettings.

Verify in factory mode (after flag removal + reboot or unit restart):

```sh
systemctl is-active atci-screen-hold atci
systemctl is-enabled sleep.target suspend.target hibernate.target hybrid-sleep.target 2>&1  # masked-runtime
ls -l /sys/module/kernel/parameters/consoleblank                                   # 0444 root r--r--r--
cat /sys/module/kernel/parameters/consoleblank                                    # 0
ls -l /var/lib/quectel-atci-pre/                                                  # masked, gs-values, consoleblank.orig
runuser -u <user> -- env XDG_RUNTIME_DIR=/run/user/<uid> \
  DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/<uid>/bus \
  gsettings get org.gnome.desktop.session idle-delay                            # uint32 0
```

Verify after `AT+QFCT="done"`: targets unmasked (`systemctl is-enabled
sleep.target` → `static`/not masked-runtime), `cat
/sys/module/kernel/parameters/consoleblank` returns the saved original,
gsettings values restored to originals (or reset), and
`/var/lib/quectel-atci-pre` is gone. On a normal-mode boot,
`atci-pre-restore.service` should be `active (exited)` if it ran and removed
leftover state; `atci-screen-hold.service` inactive.

**Manual flag pitfall:** both units gate on `ConditionPathExists=`, evaluated
only when a unit starts; creating or removing `/var/persist/fct_done_flag` by
hand does not start `atci-pre-restore` or `atci-screen-hold`. Reboot, or restart
the relevant services explicitly (`systemctl restart atci-pre-restore` in
normal mode, `systemctl restart atci-screen-hold atci` in factory mode), to
apply or undo the hold.

### 6.4 How the ACM AT port is wired

- `adbd.service.d/10-quectel-atci.conf` resets inherited command lists
  (`ExecStartPre=`, `ExecStartPost=`, `ExecStopPost=`) before installing the
  wrapper calls; otherwise the drop-in appends instead of replacing.
- `/usr/sbin/adbd-usb-gadget-wrapper setup` calls the distro helper
  `/usr/lib/android-sdk/platform-tools/adbd-usb-gadget setup`, then, only when
  `fct_done_flag` is absent, `modprobe usb_f_acm`, `mkdir` `functions/acm.usb0`,
  and creates the configfs symlink `configs/c.1/acm.usb0` from the gadget root
  (`cd /sys/kernel/config/usb_gadget/g1 && ln -s functions/acm.usb0
  configs/c.1/acm.usb0`). The link is created only if absent.
- On `reset`, the wrapper unlinks the UDC (`echo "" > UDC`), removes the
  configfs symlink and `rmdir`s the function, then calls the distro helper.
  This is what removes the ACM port after the flag is created and `adbd` is
  restarted.

Kernel facts: `CONFIG_USB_CONFIGFS_ACM=y`, `CONFIG_USB_F_ACM=m` (`usb_f_acm.ko`),
and `usb4` gadget `g1` is owned by the distro `adbd-usb-gadget` flow. Kernel
patch `0022` adds the `typec_ucsi` bool parameter `fct_client` and forces
`USB_ROLE_DEVICE` (while keeping a real detach visible) when set.

## 7. Fan control, thermal and hwmon

The active policy is `/usr/sbin/fan_ctrl.sh` via `fan_ctrl.service` (only when
the flag exists). Thresholds are on the hottest readable thermal zone whose
`type` contains `cpu` (fallback: hottest readable zone), so do not hardcode a
thermal zone index.

| Temperature | `pwm1` | Description |
|---|---:|---|
| `< 40 °C` (`< 40000` mC) | `0` (`pwm1_enable=0`) | OFF |
| `40–60 °C` | `85` | LOW |
| `60–75 °C` | `170` | MID |
| `>= 75 °C` | `255` | HIGH |

Behavior details:

- Find the device by `name == "pwmfan"`, never by hardcoded `hwmonN`
  (index varies with probe/load order; `hwmon38` on the tested image).
- Stop requires both `pwm1_enable=0` and `pwm1=0`; writing only `pwm1=0` is not
  the stop path.
- On a transition from 0 to a non-zero target, the script briefly writes `255`
  for 1 s (kickstart) before the target value. It logs changes to journal/logger
  (`FAN_CTRL` / `fan_ctrl` tag).
- `fan1_input` (tach) reads 0 in two cases: fan not connected, or PWM disabled/
  stopped. In the current Debian tests `fan1_input` stayed 0 even at
  `pwm1=255`, so the tach path is **not confirmed** on this image; only the PWM
  register (`pwm1`/`pwm1_enable`) was verified physically.
- In factory mode `fan_ctrl.service` is inactive; `AT+FANON` / `AT+FANOFF` set
  `pwm1` directly (verified: `255` / `0`; `fan1_input` still 0).

Hardware/DTS facts (verified in the 23 kernel DTB by `dtc` decompile):

```dts
fanfan: pwm-fan {
    compatible = "pwm-fan";
    pinctrl-names = "default";
    pinctrl-0 = <&fanfan_pwm_ctrl_default>, <&fanfan_tach_default>;
    pwms = <&pm8350c_pwm 3 65535>;        /* PM8350C PWM channel 3 */
    interrupt-parent = <&tlmm>;
    interrupts = <112 IRQ_TYPE_EDGE_FALLING>;  /* tach on tlmm112 */
    pulses-per-revolution = <2>;
    cooling-levels = <0 85 128 170 212 255>;
    #cooling-cells = <2>;
    status = "okay";
};
```

Pinctrl: `fanfan_pwm_ctrl_default` (pm8350c gpio9, `func1`, output-high) and
`fanfan_tach_default` (tlmm gpio112, input-enable). Kernel config:
`CONFIG_SENSORS_PWM_FAN=m` (`pwm-fan.ko`). DTS `cooling-levels` has 6 entries
(including 128/212) but the userspace script is what runs; treat the script as
authoritative. The QLI `qpi-config fan` and `/sys/class/leds/fanfan` paths do
not exist here — use the `pwmfan` hwmon directly.

## 8. Build, package and flash loop

- Source tree: `boards/quectel-pi-h1/sources/atcid/` (`atcid.c`, `Makefile`,
  `build.sh`, `scripts/`, `adbd.service.d/`, `TODO.md`). The package installs
  `/usr/sbin/atcid`, helper scripts/units and the adbd drop-in, and enables
  `atci`, `fct-usb-client`, `fan_ctrl`.
- Source deb into local repo: `tools/build-source-debs.sh quectel-pi-h1` (runs
  every `boards/<board>/sources/*/build.sh`, `repo_put`, `repo_index`).
  Standalone `boards/quectel-pi-h1/sources/atcid/build.sh <outdir>` also works;
  `PKG_VERSION` overrides the default `1.0.0+<KDEBVER>`.
- Full pipeline: `./build-firmware.sh quectel-pi-h1` builds kernel deb (patch
  `0022`, DTS, config fragment), driver debs, vendor deb, source debs, local
  repo, rootfs/UKI/images. If only the source deb changed, the incremental
  path reinstalls changed debs into `out/<board>/rootfs.tar`; verify with
  `tar tf out/quectel-pi-h1/rootfs.tar | grep -E 'atcid|atci_init|adbd.service.d'`
  and extract `/var/lib/dpkg/status` to check the installed version.
- Kernel revision coupling: `PREBUILT_DEBS_REQUIRE_KERNEL=yes` requires the
  prebuilt `camx-camera` deb in `boards/quectel-pi-h1/debs/` to depend on
  `linux-image-$KVER`; the recommended form is `(>= $KDEBVER-at-build)`.
  Bumping `BOARD_KERNEL_REV` alone does not require repacking the camera deb;
  rebuild it only when `KVER` changes or the kernel ABI breaks the module.
- Verify kernel/DTS before flashing: `dpkg-deb -x` the kernel deb and check
  `modinfo` of `typec_ucsi.ko` for `fct_client`, `pwm-fan.ko` presence, and
  `dtc -I dtb -O dts` for the `pwm-fan` node.

Flashing notes (mechanics in `flash`):

- Entry to EDL may fail with `adb reboot edl` (`error: closed` / no reboot).
  `adb shell 'sh -c "/sbin/reboot edl"'` worked; the board then enumerates as
  `05c6:9008`.
- `qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml` writes only
  `efi` and `system`; persist and the boot chain are untouched.
- After a successful `qdl`, the board may remain at `05c6:900e` and not
  re-enumerate adb; power-cycle it (physical button or a controlled power
  switch). Do not assume a failed flash solely from a missing adb device.
- Flash, then re-verify `uname -a`, the installed kernel/atci package versions,
  and the mode checks in §3.

## 9. Troubleshooting

| Symptom | Check / cause / fix |
|---|---|
| No host `/dev/ttyACM*` appears in factory mode | Host may already have other ACM devices; map `readlink -f /sys/class/tty/ttyACM*/device` to the board USB port. On-board check: `flag absent`, `fct_client=Y`, `atci` active, `/dev/ttyGS0` exists. If `ttyGS0` is absent, check `10-quectel-atci.conf` drop-in, wrapper `setup` logs, `modprobe usb_f_acm`, and `configs/c.1/acm.usb0` symlink. |
| Board has no `/dev/ttyGS0` | `atci` waits for it in `atci_init.sh`; it exists only when the gadget has `acm.usb0`. Check `ls /sys/kernel/config/usb_gadget/g1/configs/c.1/`, `dmesg | grep -i acm`, `systemctl status adbd`. |
| ACM remains after `AT+QFCT="done"` | The transition restarts `adbd`, and the wrapper `reset` removes the symlink/function. Check `quectel-atci-done.service` status and journal; if the flag was created manually without restarting adbd, run `systemctl restart adbd` or reboot. |
| `AT` works but `ATI` is empty | Handler accepted only `OP_BASIC`, not bare `OP_ACTION`. Fixed in `23quecpih1`; confirm installed deb and `ATI` output (`Revision: QSM565DWFPARL1A01`). |
| `HEADSET_START` returns `OK` but helper logs `FAIL wpctl status failed` | Inherited `SIGCHLD=SIG_IGN` from `atcid`; `atci_media` resets `SIGCHLD` to `SIG_DFL` in its main, so rebuild/reinstall the deb if `wpctl`/`pw-record`/`pw-play` `waitpid()` fails. Verify `Headset Jack` evdev and PipeWire nodes. |
| `AT+HEADSET_START` logs `FAIL headset jack unplugged` | Old `atci_media` required `hp && mic`; with the fixed DTB the 4-pole headset is classified HEADPHONE (`hp=1 mic=0`), so rebuild/reinstall the updated atci deb (`hp \|\| mic`) or check `EVIOCGSW` on the `Headset Jack` event. |
| `AT+HEADSET_START` logs `FAIL` silence or records a DC/zero WAV | Fixed with caveats 2026-12-28 via DTS MBHC threshold change + helper jack acceptance (known-issues I8, `log/2026-12-28-mic-compare/`). If it recurs, verify the flashed DTB has `qcom,mbhc-headphone-vthreshold-microvolt` and NOT the old `qcom,mbhc-headset-vthreshold-microvolt`, check installed atci deb, and run `log/2026-12-28-mic-compare/e2e/VERIFICATION.txt`; do not change mixer defaults. |
| `atci-screen-hold` inactive at factory boot | Boot ordering cycle from `After=graphical.target`; the unit must depend only on `local-fs.target`/`systemd-logind.service`. Check `systemctl status atci-screen-hold` for `Start job deleted`. |
| Sleep targets still `masked-runtime` after restore | `atci_pre.sh --restore` must unmask with `systemctl unmask --runtime`; plain `systemctl unmask` leaves `/run/systemd/system/*.target` symlinks. Check `/run/systemd/system`, `systemctl is-enabled sleep.target`, then restart `atci-pre-restore` or reboot. |
| `AT+QMAC` returns `ERROR` | Read path requires `/var/persist/mac_addr` with 12 hex digits; ACTION was not accepted before the 23 fix. Check `ls -l /var/persist/mac_addr`, `cat`, and installed version. |
| `AT` returns nothing / no `OK` | Wrong host `ttyACM` (another device), wrong permissions (join `dialout`), port busy (`lsof`), or `atci` not running. Check `systemctl status atci` and `journalctl -b -u atci`. |
| Unknown command hangs or waits | Should return `ERROR` immediately; only local tables exist on Debian (no rild/atci-service/battery sockets). Unported commands are listed in `TODO.md`. |
| No `pwmfan` hwmon | Kernel DTB lacks the `pwm-fan` node or `pwm-fan.ko` is not loaded. Check `dtc` decompile for `pwm-fan`, `CONFIG_SENSORS_PWM_FAN=m`, and `ls /sys/class/hwmon/*/name`. |
| Fan script writes to wrong hwmon | A hardcoded `hwmonN` was used; always match `name == "pwmfan"`. hwmon indices vary across boots/kernels. |
| Fan does not change with temperature | In factory mode `fan_ctrl` is intentionally inactive (use `AT+FANON/OFF`). In normal mode check `systemctl is-active fan_ctrl`, `journalctl -t fan_ctrl`, and that a zone type contains `cpu`; the script selects by type, not a fixed index. |
| `fct_client` parameter missing | Kernel patch `0022` not in the installed kernel deb; `fct-usb-client` logs "kernel parameter absent, skipping". Rebuild/reflash the matching kernel revision. |
| Mode changes have no effect until reboot | `ConditionPathExists=` is evaluated at unit start; restart units or reboot. Manual flag edits also need a restart of `atci-pre-restore` (normal) or `atci-screen-hold`/`atci` (factory). |
| Screen still blanks/locks or board suspends in factory mode | Check `systemctl is-active atci-screen-hold`, `atci_pre.sh` journal logs, `/var/lib/quectel-atci-pre`, `consoleblank`, and that the GNOME user session has `/run/user/<uid>/bus` (gsettings only applies to active loginctl sessions with a session bus; the `--loop` service retries after graphical login). |
| Sleep masked or gsettings altered in normal mode | Leftover state after a manual flag change/reboot: `atci-pre-restore.service` restores from `/var/lib/quectel-atci-pre`; run `systemctl restart atci-pre-restore` or reboot with the flag present. |
| Old behavior after flash/build | Stale artifacts: check `out/<board>/local-repo` has only the target revision debs, `dpkg-query -W` on the board, and that `efi`/`system` came from the same build. |

## 10. Acceptance checklist and unverified items

Acceptance (all verified on `23quecpih1` unless marked):

- [ ] Normal: flag exists, `fct_client=N`, `atci`/`fct-usb-client` inactive,
      `fan_ctrl` active, no board ACM on host, `pwm1=85`.
- [ ] Factory (after backup+remove+reboot): flag absent, `fct_client=Y`, role
      `device`, `atci`/`fct-usb-client` active, `fan_ctrl` inactive,
      `/dev/ttyGS0` exists, host board `ttyACM*` enumerates.
- [ ] `AT` → `OK`; `ATI` → `Quectel` / `QCS6490` / `Revision: QSM565DWFPARL1A01`;
      `AT+GMR`/`AT+QGMR` → full `QSM565DWFPARL1A01_BP01.001_Linux6.6.38_V01`;
      `AT+GMM` → `QSM565DWF`; `AT+QSVN` → `DEBIAN/STD`;
      `AT+QAPSUB`/`AT+CSUB` → `V01`; `AT+QHVN` → `R1.0`;
      `/etc/build_version_wf` matches `mainversion`/`subversion`/`ati_vesion`.
- [ ] `AT+QMAC` returns the 12-hex MAC from `/var/persist/mac_addr`.
- [ ] `AT+CAMERA{0,1,2}_START` → `OK` with `/run/atci-camera.pid` and
      `/tmp/atci_camera.log` `window ready`; `AT+CAMERA_STOP` → `OK`, helper and
      pidfile gone.
- [ ] `AT+HEADSET_START` → `OK`; `/tmp/atci_headset.log` records jack
      `headphone=1 mic=0`, source/sink IDs, measured peak/RMS, gain, restore
      sink volume, and `PASS`; helper exits, pidfile stays until
      `AT+HEADSET_STOP` → `OK` removes it. Run two full START/STOP rounds plus
      the checks in `log/2026-12-28-mic-compare/e2e/VERIFICATION.txt`
      (`Headphone Jack=on`, `Headphones` sink, capture stats, 1 kHz probe,
      camera/version/QTEMP/QMAC/QFCT normal restore, user audible confirmation).
- [ ] `AT+QTEMP` lists thermal zones; `AT+FANON`/`AT+FANOFF` set `pwm1` to 255/0.
- [ ] `AT+QFCT="done"` → `OK`; within seconds flag recreated, `fct_client=N`,
      `atci`/`atci-screen-hold`/`fct-usb-client` inactive, `fan_ctrl` active,
      `/dev/ttyGS0` gone, host board ACM gone, adb still works, `pwm1=85`;
      sleep targets unmasked, `consoleblank` restored,
      `/var/lib/quectel-atci-pre` removed.
- [ ] Factory mode boot: `atci-screen-hold` active/enabled (no ordering
      cycle), sleep targets runtime-masked, `consoleblank=0`, GNOME
      idle/lock/power gsettings set for active sessions; normal mode boot with
      flag present runs `atci-pre-restore` (waits up to 30 s for user bus) and
      restores leftovers, leaving `systemctl is-enabled sleep.target` = `static`
      and `/var/lib/quectel-atci-pre` removed.
- [ ] Kernel deb has `fct_client` in `typec_ucsi.ko`; DTB has the `pwm-fan`
      node; `pwm-fan.ko` exists.
- [ ] `rootfs.tar`, UKI, `efi.img`, `system-small.img` come from the same build
      and installed packages match the target revision.

Unverified / limits (do not overclaim):

- Physical fan RPM: `fan1_input` stayed `0` throughout the Debian tests, even
  at `pwm1=255`. Only the PWM register writes (`pwm1`, `pwm1_enable`) were
  verified; tachometer wiring/readback and actual airflow/noise were not.
- Serial-console boot capture on the test board produced NUL bytes after the
  reflash; boot evidence came from adb (`uname`, `dmesg`, `dpkg-query`), not
  the serial console.
- Visual Camera Preview window content and audible headset playback were not
  confirmed on hardware; logs show `window ready` and measured peak/RMS with
  `PASS`.
- QLI-only commands (NV MAC `QNVW`/`QNVR`, `AT+EGMR`, QFCT WiFi/BT/ETH,
  LED/40-pin/SSDTEST) are out of scope and intentionally not ported; `TODO.md`
  is the list.
- The `AT+QCFG="dumpenable"` sysfs write works, but persistence across boot
  relies on the kernel `qcom_scm` parameter; no Debian boot restore hook is
  shipped (documented in `TODO.md`).
