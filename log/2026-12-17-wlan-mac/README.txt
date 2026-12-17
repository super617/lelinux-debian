# 2026-12-17 wlan factory MAC via wlan/wlan_mac.bin

Status: lead GO received at 2026-12-17T13:46Z. Vendor deb built, installed on
board 44afa12f, and two cold boots executed: PASS. See Results below.

## Measured timing (current boot, read-only journal)

Evidence: `journal-timing.txt` (`journalctl -b -o short-monotonic`).

   10.209796  Found device /dev/disk/by-partlabel/persist (C2G072 persist)
   10.889215  wlan: loading driver v4.5.25.62          <-- udev modalias autoload
   11.023864  ar6k_wlan: failed to load bdwlan0000 -> falls back bdwlan30
   11.145864  Starting systemd-fsck@...persist.service
   11.211151  persist fsck clean
   11.246832  Finished systemd-fsck@...persist.service
   11.556908  ar6k_wlan: Direct firmware load for wlan/wlan_mac.bin failed -2
   12.129165  Created slice system-quectel-net-mac.slice
   12.164066  Mounting var-persist.mount - /var/persist...
   12.260652  Mounted var-persist.mount - /var/persist.
   12.853438  Starting quectel-net-mac@eth0.service

The wlan driver starts 1.36 s before var-persist is mounted, and its
wlan_mac.bin request at 11.556 fails 0.70 s before the mount completes at
12.260. Ordering is therefore not guaranteed by the current modalias autoload;
the PLAN's explicit event-driven loader is required in addition to the
symlink.

On the board (read-only check, `board-state.txt`):
- `/var/persist/wlan_mac.bin` = `Intf0MacAddress=DC2E97AF4D75\nEND\n`
- `/var/persist` = /dev/sda2 ext4
- `/lib/firmware/wlan/` has only qcom_cfg.ini; no wlan_mac.bin yet
- `/sys/class/net/wlan0/address` = 00:03:7f:50:00:01 (driver fallback)
- SDIO modalias = `sdio:c00v0271d0701`; wlan.ko alias list includes
  `sdio:c*v0271d0701*`; wlan.ko path is
  `/lib/modules/7.2.0-qcom-next-20260826/updates/wlan.ko`

## Host-side changes prepared

1. `boards/quectel-pi-h1/rootfs/usr/lib/firmware/wlan/wlan_mac.bin`
   absolute symlink -> `/var/persist/wlan_mac.bin` (new, untracked).

2. `boards/quectel-pi-h1/rootfs/etc/udev/rules.d/70-quectel-wlan-load.rules`
   (new; numbered before `80-drivers.rules` so clearing MODALIAS suppresses the
   builtin kmod autoload for this one SDIO device, then requests the service):
   ```
   # Suppress modalias autoload for the QCA9377 SDIO device; load it after persist.
   SUBSYSTEM=="sdio", ENV{MODALIAS}=="sdio:c00v0271d0701", ENV{MODALIAS}="", TAG+="systemd", ENV{SYSTEMD_WANTS}+="quectel-wlan-load.service"
   ```

3. `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-wlan-load.service`
   (new; Wants/After var-persist.mount, no Requires, so a failed/missing
   persist mount still lets the driver load with its default MAC):
   ```
   [Unit]
   Description=Load the wlan driver after persist for the factory MAC
   Wants=var-persist.mount
   After=var-persist.mount

   [Service]
   Type=oneshot
   RemainAfterExit=yes
   StandardInput=null
   ExecStart=/sbin/modprobe wlan
   ```

4. `boards/quectel-pi-h1/kmods/qcacld.conf`: comment only, 2 lines updated to
   say udev loads wlan after /var/persist (no functional change).

No version bump and no recipe changes. These files are under the board rootfs
tree so `tools/build-vendor-debs.sh` packages them into the existing vendor deb.

## Packaging check (host, scratch stage only)

`packaging-test.txt`: `cp -a boards/.../rootfs/.` + `chmod -R go-w` +
`dpkg-deb --build --root-owner-group` keeps the dangling absolute symlink and
records it as `lrwxrwxrwx root/root ... -> /var/persist/wlan_mac.bin`.

## Missing/invalid factory file fallback

Source check in `CORE/HDD/src/wlan_hdd_main.c:16858` and
`CORE/HDD/src/wlan_hdd_cfg.c:6650`: if `wlan/wlan_mac.bin` request/parse
fails, `hdd_update_mac_config` returns failure and the driver keeps the
target/ini MAC, logging `Can't update MAC from wlan/wlan_mac.bin`.

## Results after GO (board 44afa12f)

Build: `tools/build-vendor-debs.sh quectel-pi-h1` rc=0 ->
`out/quectel-pi-h1/local-repo/quectel-pi-h1-vendor_4+7.2.0-qcom-next-20260826-10quecpih1_arm64.deb`.
`dpkg-deb -c` shows `lrwxrwxrwx root/root ./usr/lib/firmware/wlan/wlan_mac.bin -> /var/persist/wlan_mac.bin`
and both new unit/rules files root/root (`vendor-build.log`).

Install: `adb push` deb + `dpkg -i`. The files unpacked to `/etc/udev/rules.d/70-quectel-wlan-load.rules`,
`/etc/systemd/system/quectel-wlan-load.service`, `/lib/firmware/wlan/wlan_mac.bin ->
/var/persist/wlan_mac.bin`. `udevadm verify` on board (systemd 257): 1 checked, 0 fail.
Note: board dpkg state is `iU` (pre-existing before this test too) because the
board kernel deb is `9quecpih1` while tree/BOARD_KERNEL_REV is `10quecpih1`; the
unpacked files are present and active. Do not attribute that mismatch to this change.

Boot 1 (boot_id eb9a04d0-ddb5-4938-927d-68b8b1cd20ad):
- `/sys/class/net/wlan0/address` = `dc:2e:97:af:4d:75`
- `iw dev wlan0 scan`: 57 BSS
- `wlan/wlan_mac.bin` failure count dmesg=0, journal=0
- ordering: persist fsck/finish + mount 11.554, service start 12.216, wlan
  loading 12.504, driver loaded 13.285, service finished 13.320
- startup finished 26.269s (previous boot 73.650s; no boot delay observed)
- only failed unit: tee-supplicant.service (unrelated)

Boot 2 (boot_id 6e228ad6-821b-477f-968f-c36cda7eb413):
- `/sys/class/net/wlan0/address` = `dc:2e:97:af:4d:75`
- `iw dev wlan0 scan`: 58 BSS
- `wlan/wlan_mac.bin` failure count dmesg=0, journal=0
- ordering: persist mounted 11.509, service start 11.777, wlan loading 12.070,
  driver loaded 12.868, service finished 12.871
- startup finished 24.435s
- only failed unit: tee-supplicant.service (unrelated)

Evidence files: `boot1-check.txt`, `boot1-journal.txt`, `boot1-dmesg.txt`,
`boot2-check.txt`, `boot2-journal.txt`, `boot2-dmesg.txt`, `vendor-build.log`.

## Acceptance checklist (all measured on target)

- [x] build vendor deb and verify `dpkg-deb -c` shows symlink root/root
- [x] install on board, load wlan via new unit, verify address dc:2e:97:af:4d:75
- [x] two cold boots: address matches factory MAC, no wlan_mac.bin error in
      dmesg, iw scan works, boot not delayed
- [x] confirm udev rule suppresses modalias autoload (no wlan load before
      service; udev db shows SYSTEMD_WANTS=quectel-wlan-load.service; udevadm
      verify on board passed; host 249 lacked verify verb)
