2026-12-30 LED boot defaults via vendor deb (subtask B)

Goal
----
Reproduce the QLI 1.7 boot LED defaults on the Debian SDK:
  red=none/brightness=0, green=heartbeat/brightness=100, blue=none/brightness=0
Reference:
  /home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/layers/meta-quectel/recipes-quectel/quecpi-config/files/qpi-config.ini
  /home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/layers/meta-quectel/recipes-quectel/atcid/files/atci/scripts/pi-cleanup.sh
The DTS side aligns /sys/class/leds names to red/green/blue in a separate
subtask; this change is userspace only.

Files added / changed
---------------------
  boards/quectel-pi-h1/rootfs/usr/sbin/quectel-led-init.sh        (0755)
  boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-led.service (0644)
  boards/quectel-pi-h1/rootfs/etc/systemd/system/multi-user.target.wants/quectel-led.service
      -> ../quectel-led.service (relative symlink, same convention as existing units)
  boards/quectel-pi-h1/board.env: VENDOR_VER=19 -> 20 (one line)

Verification (commands and actual results)
------------------------------------------
1) sh -n / bash -n boards/quectel-pi-h1/rootfs/usr/sbin/quectel-led-init.sh
   -> syntax-ok
2) Fake sysfs run with LEDS_DIR=<tmpdir> containing red/green/blue:
   red trigger=none brightness=0
   green trigger=heartbeat brightness=100
   blue trigger=none brightness=0
   rc=0
3) LEDS_DIR=/nonexistent sh ... -> logs skip for all three, missing-dir rc=0
4) tools/build-vendor-debs.sh quectel-pi-h1 -> build-rc=0
5) dpkg-deb -I out/quectel-pi-h1/local-repo/quectel-pi-h1-vendor_20+7.2.0-qcom-next-20260826-25quecpih1_arm64.deb
   Package: quectel-pi-h1-vendor
   Version: 20+7.2.0-qcom-next-20260826-25quecpih1
   Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-25quecpih1)
6) dpkg-deb -c "$DEB" | grep quectel-led
   -rw-r--r-- root/root       201 ./etc/systemd/system/quectel-led.service
   -rwxr-xr-x root/root       869 ./usr/sbin/quectel-led-init.sh
   lrwxrwxrwx root/root         0 ./etc/systemd/system/multi-user.target.wants/quectel-led.service -> ../quectel-led.service
7) dpkg-deb -c "$DEB" | grep -v 'root/root' -> no output
8) ls out/.../local-repo/quectel-pi-h1-vendor_*_arm64.deb -> only the 20+ deb
9) Packages index: 9 Package entries, 9 debs in local-repo
10) systemd-analyze verify on host: host lacks /usr/sbin/quectel-led-init.sh,
    reports "Command /usr/sbin/quectel-led-init.sh is not executable".
    Deferred to on-board check (see unverified).

Unverified
----------
- No flash and no reboot: the on-board LED states, systemd unit activation and
  journal output are not verified. On the board check:
    systemctl status quectel-led
    cat /sys/class/leds/{red,green,blue}/{trigger,brightness}
    journalctl -b -t quectel-led
- End-to-end defaults require the separate DTS subtask renaming the LED class
  devices to red/green/blue. Until then the script logs "skip <color> ..." and
  exits 0 by design.
