Task #19 (worker flash2), 2026-12-17 15:22 .. 15:31 +08:00
Goal: flash the already-built panel-fix image (no rebuild) with the MIPI panel
attached, and capture serial + adb state read-only.

Files
-----
panelfix-qdl.txt    qdl output (2 lines of flash results + RC_QDL)
panelfix-boot.log   serial capture, 128345 bytes / 1684 lines, read-only `cat /dev/ttyUSB0`
panelfix-adb.txt    adb read-only collection (+ one extra block at the end)
panelfix-readme.txt this note

Image flashed (built before this task, not rebuilt here)
-------------------------------------------------------
out/quectel-pi-h1/flash/efi.img            536870912  17 Dec 15:21
out/quectel-pi-h1/flash/system-small.img  8589934592  17 Dec 15:21

1. Entering EDL
   `adb reboot edl` failed twice with `error: closed` (rc=1) and the board did
   NOT reboot (uptime still pointed at the 15:01 boot).
   Working command: `adb shell 'reboot edl'` (adbd runs as root, rc=0).
   05c6:9008 appeared 1 s later.

2. Flash (panelfix-qdl.txt), rc 0
     Flashing device (PID 0x9008, serial: 44AFA12F)
     flashed "efi" successfully at 174762kB/s
     flashed "system" successfully at 164482kB/s

3. Boot (panelfix-boot.log)
   Serial capture started 15:26:19, ~6 s after qdl returned; the log starts at
   the XBL tags ("B - ... usb: bulk_shutdown") so the whole kernel boot is in it.
   Kernel messages end at t=21.1 s with `debian login:` on ttyMSM0.
   No output after that: the serial console idles at the login prompt while
   GNOME runs on tty2 over DRM.
   Oops / `Unable to handle` / panic / BUG: **none** (grep count = 0).
   The only trace is a WARN at t=3.87 s in kernel/sched/idle.c:269 from
   do_idle on CPU#7 (swapper), unrelated to display and also present on the
   previous image's dmesg.

4. Display result
   dmesg:
     [ 8.195] panel detected number:1
     [ 8.206] LCD panel: 1280x800, touch: invert_x=1 invert_y=0 swap_xy=1
     [ 8.222] lt9611uxd 0-0041: MIPI panel owns the DSI, not probing
     [ 8.243] lt9611uxc 0-002b: MIPI panel owns the DSI, not probing
     [10.116] msm_dpu ae01000.display-controller: bound ae94000.dsi (ops dsi_ops [msm])
     [10.537] Console: switching to colour frame buffer device 160x50
     [10.598] msm_dpu ...: [drm] fb0: msmdrmfb frame buffer device
   sysfs:
     card0-DSI-1 connected enabled   modes: 1280x800
     card0-DP-1 / DP-2 disconnected disabled, Writeback-1 unknown disabled
   GDM: gdm + display-manager active, default target graphical.target,
        758 gdm3 / 772 gdm-session-wor / 837 gdm-wayland-ses / 884 gnome-shell
   So the first automatic modeset on DSI-1 completed and the kernel did not hang.
   Note: `drm.debug` was NOT set on this boot, so there are no drm atomic-commit
   lines; the evidence for the modeset is the msmdrmfb takeover of fb0
   (160x50 console) plus DSI-1 `enabled`.

5. Board state left behind
   Booted on the panel-fix image, adb reachable (44afa12f), uptime 3 min at
   15:30, `systemctl is-system-running` = degraded (Bluetooth hci0 command
   timeouts / qcom-apm CMD timeout, same class as on the previous image).
   Nothing was changed: no writes to the serial port, no module reload, no
   config edits. /sys/kernel/debug/dri/0/summary does not exist in this config.

Not verified: whether the panel is physically lit and shows a picture (needs an
operator looking at the LCD, or a readback that this SDK does not expose).
