Task #17 (worker adbboot), 2026-12-17 14:52 .. 15:06 +08:00
Goal: boot with the MIPI panel attached but WITHOUT the kernel's automatic
first modeset on DSI-1, so the system survives and adb comes up.

RESULT: PASS. Board boots with the panel attached, reaches the login prompt,
adbd is active, adb sees 44afa12f. No hang where boot A/B previously stopped.

Files
-----
adbboot-build.txt  build-firmware.sh run + DTB verification + make-uki/flash run
adbboot-qdl.txt    qdl output
adbboot-boot.log   serial console capture (128357 bytes, read-only cat)
adbboot-adb.txt    adb read-only collection

1. Waiting for the previous worker
   Stopped only after /tmp/p1-done appeared (14:58:41) and
   `pgrep -f 'build-firmware.sh|update-rootfs.sh'` was empty. The DTS was
   already back to <0 1 2 3> at 14:52 (git diff 2-lane count = 0).

2. Build (log/.../adbboot-build.txt), rc = 0, REAL 0:00.35 (all stages skipped)
   The 14:52 build of the incremental-rootfs worker had already rebuilt the
   kernel after the DTS was restored, so every stamp was fresh. The artifacts
   on disk are the 4-lane ones:
     dtbs.tar.gz (14:56)         8 data-lanes, all <0 1 2 3>, 2-lane = 0
     rootfs.tar  (14:56) dtb md5 c72615d89ef1e55dd766d52daab22c84
     UKI .dtb section is byte-identical to that DTB up to the section size.
   DTB proof (mdss_dsi0 dsi@ae94000 port@1 endpoint = the panel):
     data-lanes = <0x00 0x01 0x02 0x03>;
   (`llvm-objcopy --only-section=.dtb` did not work on this PE; the section was
   carved with its PointerToRawData 0x18000, size 0x258c6.)

3. Debug cmdline (board.env edited with the edit tool, then restored)
   CMDLINE + " video=DSI-1:d systemd.unit=multi-user.target drm.debug=0x16"
   tools/make-uki.sh rc=0, tools/make-flash-image.sh rc=0.
   UKI cmdline (strings -n 20 ... | grep -o 'root=.*'):
     root=... net.ifnames=0 video=DSI-1:d systemd.unit=multi-user.target drm.debug=0x16
   board.env restored: md5 5f3e27215c787e03acee3ce4d1d340ed (= /tmp/board.env.adbboot),
   `grep -c video=DSI-1 boards/quectel-pi-h1/board.env` = 0.

4. Flash (adbboot-qdl.txt), rc = 0
     Flashing device (PID 0x9008, serial: 44AFA12F)
     flashed "efi" successfully at 174762kB/s
     flashed "system" successfully at 164482kB/s

5. Boot
   Serial: reaches "Debian GNU/Linux 13 debian ttyMSM0 / debian login:" at
   ~21 s and keeps printing (previous boots went silent at 11.03 s).
   adb appeared 100 s after the flash started; uid=0, adbd active, udc
   a600000.usb, usb_role device.

6. Why the hang is gone (measured, drm.debug=0x16)
     [ 10.755] [CONNECTOR:36:DSI-1] disconnected       <- forced by video=DSI-1:d
     [ 10.830] No connectors reported connected with modes
     [ 10.830] [CONNECTOR:36:DSI-1] enabled? no
     [ 10.830] Cannot find any crtc or sizes
   So drm_client_modeset_probe finds nothing to commit and the DSI link is
   never brought up: no atomic commit on DSI-1, no hang, userspace continues.
   The panel driver itself probed normally and the arbitration still holds:
     [ 8.406] panel detected number:1
     [ 8.444] lt9611uxd 0-0041: MIPI panel owns the DSI, not probing
     [ 8.465] lt9611uxc 0-002b: MIPI panel owns the DSI, not probing

7. Board state left behind (IMPORTANT for the lead)
   The flashed UKI carries the debug cmdline and out/ still holds it
   (linux-quectel-pi-h1.efi, flash/efi.img, flash/system-small.img, all 15:00).
   A normal image needs make-uki.sh + make-flash-image.sh again after the
   observation, with board.env already restored (done).
   systemctl is-system-running = degraded (drm.debug noise/Bluetooth timeouts
   under investigation); get-default = graphical.target, the cmdline override
   put this boot in multi-user.target.
   Not verified: whether the panel lights up with any other connector policy,
   and whether the hang is specific to the DSI atomic modeset path.
