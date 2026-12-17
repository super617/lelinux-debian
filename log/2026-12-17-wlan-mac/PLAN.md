# Wi-Fi factory MAC through wlan/wlan_mac.bin (contract)

User decision: qcacld must get its MAC from wlan/wlan_mac.bin (its native path).

## Facts (measured)
- qcacld requests firmware "wlan/wlan_mac.bin" at load:
  "ar6k_wlan mmc1:0001:1: Direct firmware load for wlan/wlan_mac.bin failed with error -2"
- Factory file already exists, in the exact format the vendor shipped to
  /lib/firmware/wlan/wlan_mac.bin: /var/persist/wlan_mac.bin =
  "Intf0MacAddress=DC2E97AF4D75\nEND\n" (persist = /dev/disk/by-partlabel/persist,
  mounted at /var/persist by fstab). Expected wlan0 = dc:2e:97:af:4d:75.
- wlan.ko is loaded by udev on the SDIO modalias at ~10.6 s (KMOD_AUTOLOAD=no).

## Design (preferred; verify each point)
1. Ship a static symlink in the vendor deb:
   boards/quectel-pi-h1/rootfs/usr/lib/firmware/wlan/wlan_mac.bin -> /var/persist/wlan_mac.bin
   No generated file, no runtime write, no kernel cmdline change. Check that
   build-vendor-debs.sh / dpkg keep a dangling-at-build-time absolute symlink, and
   that the kernel firmware loader follows it (it opens the path normally).
2. Ordering: wlan.ko must load after var-persist.mount, or the first lookup fails
   and the driver falls back to 00:03:7f:50:00:01. Measure on the board whether
   persist is mounted before ~10.6 s (journal -o short-monotonic). If not
   guaranteed, make the load explicit and event-driven: udev on the SDIO device
   pulls in a unit (After=var-persist.mount) that runs `modprobe wlan`, and the
   modalias autoload is suppressed for wlan only. No sleeps.
3. Missing/invalid factory file: driver keeps its default; document it.
Acceptance: two cold boots -> `cat /sys/class/net/wlan0/address` == dc:2e:97:af:4d:75,
dmesg has no wlan_mac.bin load error, iw scan still works, boot not delayed;
`dpkg-deb -c` of the vendor deb shows the symlink root/root.

Rules: English, comments <=2 lines, edit tool for tracked files, no board names in
shared code, no version bumps, no commit, never write to /var/persist.
Board is shared: wait for the lead's GO before installing/rebooting.
Evidence + README.txt in this directory.
