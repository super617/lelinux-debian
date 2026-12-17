# Goodix GT911 touch on the Waveshare 8" panel, polling mode (contract)

Source of truth: vendor 1.7 kernel (6.6), git repo at
/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/sources/quectel-src/kernel/qcom-6.6
- drivers/input/touchscreen/goodix.{c,h} (+ goodix_fwupload.c): polling when
  client->irq == 0: timer (POLL_INTERVAL_MS 17) -> work -> goodix_process_events;
  shutdown callback stops timer/work (commit 17cbb7ccce).
- Vendor commits: d6d46a70cf, 17cbb7ccce, 28185a8b25/c77ff6bf91 (bring-up), c7c277023a.
  Get the vendor delta with `git log -p -- drivers/input/touchscreen/goodix*`.
- DTS: qcs6490-idp-pi.dts:800-811 `goodix-ts@14`, gt911, no interrupts,
  touchscreen-size-x 800 / -y 1280, inverted-x, swapped-x-y, max-touch-num 5.

Our kernel 7.2: CONFIG_TOUCHSCREEN_GOODIX is not set -> no in-tree conflict.

## Deliverables
1. boards/quectel-pi-h1/kmods/src/goodix/: start from the 7.2 in-tree sources
   (out/quectel-pi-h1/kernel/src/drivers/input/touchscreen/goodix.c, goodix.h,
   goodix_fwupload.c), port ONLY the vendor polling + shutdown changes onto them
   (7.2 API: timer_container_of, timer_delete_sync, etc.). Kbuild makes
   goodix_ts.ko (same object name as upstream). Keep a short README in the dir:
   origin (7.2 tag + vendor commit ids) and what was ported.
2. boards/quectel-pi-h1/kmods/goodix.conf, modelled on yt6801.conf
   (KMOD_AUTOLOAD=yes). Read skills/kmod-integrate + vendor-packaging first.
3. DTS: touch node on the same I2C controller as the panel (waveshare-panel@45),
   copied from the vendor node; no interrupts. Do not touch the wakeup-source hunks
   already in the working tree.
4. No version bumps (BOARD_KERNEL_REV etc. are bumped in the landing commit only).
5. log/2026-12-17-goodix-touch/README.txt: evidence + how to reproduce.

## Verification (objective)
- Before DTS: board is up with adb (`adb shell`, adbd is root; EDL via
  `adb shell reboot edl`, NOT `adb reboot edl`). i2cdetect/i2cget read-only to
  prove 0x14 answers. Fast loop: build the kmod (tools/build-kmods.sh), push
  goodix_ts.ko, insmod, `echo gt911 0x14 > /sys/bus/i2c/devices/i2c-N/new_device`;
  dmesg shows ID 911 and an input device appears in /proc/bus/input/devices.
- Event check needs a human finger: run `evtest`/`cat /dev/input/eventX | xxd`
  in the background with timeout and ask the lead (message) to have the user touch.
- Full path: ./build-firmware.sh, flash, after boot without manual steps:
  goodix_ts loaded by the deb, input device present, events on touch, and
  `reboot` completes (shutdown callback) without an I2C crash.
