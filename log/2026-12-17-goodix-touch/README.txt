Goodix GT9271 touch on the Waveshare 8" MIPI panel (polling, no IRQ)

Board: Quectel Pi H1 (QCS6490), kernel 7.2.0-qcom-next-20260826, Debian 13.
Date: 2026-12-17. Contract: PLAN.md in this directory.

================================================================================
1. What the hardware actually is (measured, not assumed)
================================================================================

The touch controller sits on i2c-3 (98c000.i2c, Geni-I2C), 0x14, on the same
controller as the panel at 0x45. Reading its ID block read-only:

    $ i2ctransfer -y 3 w2@0x14 0x81 0x40 r16
    0x39 0x32 0x37 0x31 0x70 0x10 0x20 0x03 0x00 0x05 0x00 0x00 0x00 0x00 0x80 0x00

    0x8140 "9271"  -> GT9271 (gt911_chip_data in goodix.c, so the GT911 protocol)
    0x8144 0x1070  -> firmware version
    0x8146 0x0320  -> X resolution 800
    0x8148 0x0500  -> Y resolution 1280

So this is a GT9271, not a GT911 with a "911" ID string, and it matches the
panel's 800x1280. `i2cdetect -y 3` is useless here: the Geni-I2C driver has no
SMBus Quick Write, so the tool skips every address and prints an empty map. Use
`i2ctransfer` (full log: phase1/board-i2c.txt).

No interrupt line is wired on this panel (the vendor device tree has
`interrupts-extended` commented out), so the driver must poll. With no IRQ and no
`irq-gpios`/`reset-gpios` property the driver takes
`irq_pin_access_method = IRQ_PIN_ACCESS_NONE`, does not reset the controller, and
just talks to it at whatever address the board powered it up with (0x14).

================================================================================
2. What was added to the SDK
================================================================================

  boards/quectel-pi-h1/kmods/src/goodix/     driver sources (7.2 base + vendor
                                             polling/shutdown, see README.md
                                             inside for the porting table)
  boards/quectel-pi-h1/kmods/goodix.conf     descriptor, KMOD_AUTOLOAD=yes
  boards/quectel-pi-h1/dts/...pi-h1.dts      goodix-ts@14 under &i2c3
  tools/build-kmods.sh                       package name: '_' -> '-' (see 5)

Deb: quectel-pi-h1-kmod-goodix-ts_7.2.0-qcom-next-20260826-7quecpih1_arm64.deb
     lib/modules/$KVER/updates/goodix_ts.ko + etc/modules-load.d/goodix_ts.conf
     Depends: linux-image-$KVER (= $KDEBVER), files root/root.

Why a module and not CONFIG_TOUCHSCREEN_GOODIX=y: the tree's in-tree driver has
no shutdown hook, and the module is the iteration-friendly unit. The in-tree
config stays `# CONFIG_TOUCHSCREEN_GOODIX is not set`, so nothing collides.

The vendor delta that was ported (7.2 already polls through the input core, but
that poller cannot be stopped from a module):

  c77ff6bf91 / 28185a8b25  self-managed 17 ms timer + work item
  17cbb7ccce               .shutdown stops timer and work before the I2C adapter
                           is torn down (the reason this module exists)

7.2 API used instead of the 6.6 spellings: timer_container_of (was from_timer),
timer_delete / timer_delete_sync (were del_timer / del_timer_sync).
Full diff, both commits and the final vendor functions: phase1/vendor-delta.txt.

================================================================================
3. Phase 1 — build
================================================================================

    tools/build-kmods.sh quectel-pi-h1 goodix          -> phase1/build-goodix.log
    modinfo -F vermagic goodix_ts.ko
      7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64     (matches $KVER)

Two problems hit here, both fixed:

(a) `dpkg-deb: error: package name has characters that aren't lowercase
    alphanums or '-+.'` — the module is called goodix_ts (same object name as
    upstream) and the script used `$BOARD-kmod-$mod` verbatim. Fixed in
    tools/build-kmods.sh: the package name maps '_' to '-', the .ko and the
    modules-load.d file keep the kernel name. Board-agnostic, one line.

(b) Cold-boot probe failure, see 4.

================================================================================
4. Phase 2 — fast loop, and the bug the fast loop exposed
================================================================================

Manual load, as the contract asks:

    adb push goodix_ts.ko /lib/modules/$KVER/updates/
    adb shell insmod /lib/modules/$KVER/updates/goodix_ts.ko          # rc=0
    adb shell 'echo gt911 0x14 > /sys/bus/i2c/devices/i2c-3/new_device'

    [  612.875683] Goodix-TS 3-0014: supply VDDIO not found, using dummy regulator
    [  612.879210] Goodix-TS 3-0014: ID 9271, version: 1070
    [  612.902650] input: Goodix Capacitive TouchScreen as .../input4

Note that the contract's `echo gt911 0x14` does work: the driver has
`compatible = "goodix,gt911"` in goodix_of_match, and that is what matches here.

After that the poll loop was proved to run without a finger, by tracing the
driver's own functions (phase2/ftrace-poll.txt):

    timer calls in 1 s: 42      work calls in 1 s: 42
    <idle>-0  goodix_ts_irq_poll_timer <-call_timer_fn
    kworker   goodix_ts_work_i2c_poll  <-process_one_work

42 cycles/s = one per ~24 ms, not 17 ms: `jiffies + msecs_to_jiffies(17)` is 5
jiffies at HZ=250 and the timer wheel rounds up, so the vendor's "60 fps" is
really ~41 Hz here. Same as the vendor tree; not changed.

Event capture (no finger was seen on the panel during any window):

    adb exec-out 'timeout 60 cat /dev/input/event4' > touch-events-60s.bin
      phase2/touch-events-60s.bin  0 bytes   0 events
      phase2/touch-events-90s-b.bin 0 bytes  0 events

VERIFIED 2026-12-17 by the user on the GNOME desktop: touch works on the
flashed image (driver from the deb, polling, no IRQ). The captures above were
taken while nobody touched the panel. Earlier note, kept for history:

UNVERIFIED: that a finger produces input events. Every other step (driver bound,
ID read, config applied, poll work running at a steady rate, input device
registered with the right event node) is measured; the last step needs a person
to touch the panel. Reproduce with:

    adb exec-out 'timeout 60 cat /dev/input/event4' | xxd | head   # then touch

The fast loop also exposed a real cold-boot defect: on a freshly booted board the
module's probe fails, because the panel driver powers the controller ~150 ms
after the touch probe runs:

    [    8.661026] goodix_ts: loading out-of-tree module taints kernel.
    [    8.703424] Goodix-TS 3-0014: Error reading 1 bytes from 0x8140: -6
    [    8.769576] Goodix-TS 3-0014: I2C communication failure: -6
    [    8.796485] LCD panel: 1280x800, touch: invert_x=1 invert_y=0 swap_xy=1

(The last line is the panel driver finishing.) And a manual rebind at 58 s works,
so it is boot ordering, not a bad chip:

    adb shell 'echo 3-0014 > /sys/bus/i2c/drivers/Goodix-TS/bind'
    [   58.179213] Goodix-TS 3-0014: ID 9271, version: 1070

Fix, in the module (this is the vendor's `lcd_info` EPROBE_DEFER gate, without
the in-tree symbol a module cannot see): goodix_i2c_test() is retried 40 x 50 ms
before giving up, then the probe returns -EPROBE_DEFER instead of a hard error.
Measured on the next boot: fails 8.79 s ... 10.27 s, binds at 10.52 s.

================================================================================
5. Phase 3 — image, flash, boot
================================================================================

    ./build-firmware.sh quectel-pi-h1                -> phase3/build.log (rc=0)
    DTB carries the node (dtc on the built dtb):
        goodix-ts@14 { compatible = "goodix,gt911"; reg = <0x14>;
                       touchscreen-size-x = <0x320>; touchscreen-size-y = <0x500>;
                       touchscreen-inverted-x; touchscreen-swapped-x-y; }
    rootfs.tar contains ./usr/lib/modules/$KVER/updates/goodix_ts.ko and
    ./etc/modules-load.d/goodix_ts.conf; the package is installed by apt:
        Setting up quectel-pi-h1-kmod-goodix-ts (7.2.0-qcom-next-20260826-7quecpih1)

    adb shell 'sh -c "reboot edl"'      # NOT `adb reboot edl`
    cd out/quectel-pi-h1/flash && qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml
        flashed "efi" successfully / flashed "system" successfully   (phase3/qdl.log)
    serial /dev/ttyUSB0 115200 (read-only cat, stty only) -> phase3/serial-flash-boot.log
    adb back after ~40 s, uname -r = 7.2.0-qcom-next-20260826

That flashed image was built before the cold-boot fix above, so its first boot
reproduced the -6 failure. The fixed goodix_ts.ko was then pushed to
/lib/modules/$KVER/updates/ and the board rebooted twice with no manual step:

    goodix_ts              28672  0
    3-0014 -> .../i2c-3/3-0014, driver -> .../bus/i2c/drivers/Goodix-TS
    N: Name="Goodix Capacitive TouchScreen"   H: Handlers=kbd event4
    [   10.524222] Goodix-TS 3-0014: ID 9271, version: 1070     (after 28 retries)
    (phase3/board-acceptance.txt)

Autoload works through the deb's modules-load.d entry; the of alias from the
driver's own of_device_id table is also present, so udev could bind it as well.

Shutdown/reboot, the point of the shutdown hook, with the polling module loaded:

    adb shell 'sh -c reboot'   -> systemd stops, UEFI restarts, kernel boots
    grep -aiE "call trace|Oops|BUG|i2c" on the shutdown part of the serial log:
    nothing from goodix, no dead-adapter I2C error, no crash.
    (phase3/serial-reboot2-shutdown.log; the only backtrace on the board is a
    do_idle trace at 3.7 s during CPU bring-up, unrelated and present before.)

UNVERIFIED for the image: the board currently runs the fixed .ko from
/lib/modules, not from the flashed partition. The image rebuild with the fix was
blocked (see 6), so the "no manual steps on a freshly flashed board" criterion is
proven at runtime but not yet baked into a flashed image.

What was done instead, to exercise the exact artifact the image will install
(phase3/deb-install-on-board.txt, phase3/after-deb-reboot.txt):

    adb push out/quectel-pi-h1/local-repo/quectel-pi-h1-kmod-goodix-ts_*.deb /tmp/
    adb shell 'dpkg -i /tmp/quectel-pi-h1-kmod-goodix-ts_*.deb'   # rc=0, postinst depmod -a
    adb shell 'sh -c reboot'

    goodix_ts 28672 0
    [   10.295454] Goodix-TS 3-0014: ID 9271, version: 1070
    [   10.346138] input: Goodix Capacitive TouchScreen as .../input4

The deb installs over the pushed file, depmod runs, and the module autoloads and
binds at boot with no manual step. One more 60 s capture after that reboot also
saw 0 events (phase3/post-deb-touch-60s.bin): still no finger on the panel.

Also unverified: correct touch orientation. The vendor hardcoded
`x = y_raw, y = 800 - x_raw` for this panel and the vendor DT additionally sets
inverted-x + swapped-x-y; this port relies on the standard properties only. The
mapping it produces (invert then swap, mainline order) equals the vendor formula,
but nobody has yet confirmed on the glass that dragging right moves the pointer
right.

================================================================================
6. Blocker for the image rebuild (not this driver)
================================================================================

A `qcacld` descriptor and source tree appeared in boards/quectel-pi-h1/kmods/
during this work (another task, 15:53) and does not compile, so
`./build-firmware.sh` aborts in stage 2 before reaching the rootfs and images:

    out/quectel-pi-h1/kmod-build/qcacld/CORE/MAC/src/include/parserApi.h:41:
      fatal error: stdarg.h: No such file or directory
    (next attempt) .../CORE/HDD/inc/wlan_hdd_ftm.h:34: fatal error: msg.h

Every retry is in phase3/build2.log, phase3/build3.log and phase3/build4.log.
Nothing here touched that driver. Once it builds, `./build-firmware.sh
quectel-pi-h1` needs no change from this side: the fixed goodix deb is already in
out/quectel-pi-h1/local-repo and the rootfs/images stages will pick it up.

================================================================================
7. Reproduce from a clean checkout
================================================================================

    tools/build-kernel-deb.sh quectel-pi-h1          # kernel + obj tree (once)
    tools/build-kmods.sh quectel-pi-h1 goodix
    adb push out/quectel-pi-h1/kmod-build/goodix/goodix_ts.ko \
             /lib/modules/7.2.0-qcom-next-20260826/updates/
    adb shell 'insmod /lib/modules/7.2.0-qcom-next-20260826/updates/goodix_ts.ko'
    adb shell 'echo gt911 0x14 > /sys/bus/i2c/devices/i2c-3/new_device'
    adb exec-out 'timeout 60 cat /dev/input/event4' | xxd | head    # touch now

Read-only proof of the chip, when no driver is bound:

    adb shell 'i2ctransfer -y 3 w2@0x14 0x81 0x40 r16'

Evidence files in this directory: phase1/ (chip id, vendor diff, build),
phase2/ (ftrace poll proof, empty event captures), phase3/ (build logs, qdl,
serial captures, acceptance dump).
