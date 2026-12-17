BT (and eth/wlan) factory MAC from the persist partition
=========================================================
Date: 2026-12-17  Task: #30  Scope: log/2026-12-17-bt-mac/PLAN.md
Status: files written, local tests pass; BOARD TESTS NOT RUN (lead must say GO).
Nothing is committed. No version bump. Nothing written to /var/persist.

1. Read-only findings (adb 44afa12f)
------------------------------------
Persist is already mounted rw by the distro fstab (systemd-fstab-generator,
var-persist.mount, defaults,nofail); no mount unit of ours is needed:
  $ grep persist /proc/mounts
  /dev/sda2 /var/persist ext4 rw,relatime 0 0
  $ ls -l /dev/disk/by-partlabel/persist -> ../../sda2

/var/persist/NV_data (624 B), od -A x -t x1z:
  000000  51 75 65 63 2d 48 65 61 64 2d 6e 76 31 2d 76 31   Quec-Head-nv1-v1
  000060  50 31 59 32 36 49 32 32 37 30 30 30 32 37 36 30   P1Y26I2270002760P (serial)
  0000e0  44 43 32 45 39 37 41 46 34 44 37 35            DC2E97AF4D75
  0000f0  34 38 34 43 41 46 39 37 32 45 44 43           484CAF972EDC
  000200  51 75 65 63 2d 54 61 69 6c 2d 6e 76 31 2d 76 31   Quec-Tail-nv1-v1
Both MAC fields are 12 ASCII hex chars, NUL padded to a 16-byte boundary.

Field mapping PROVEN from the partition itself:
  /var/persist/wlan_mac.bin (factory, 16:53 same as NV_data; od -c):
    Intf0MacAddress=DC2E97AF4D75\nEND\n
  => 0x0E0 = WLAN = dc:2e:97:af:4d:75 (text, big-endian)
  /var/persist/mac_addr (18 B, 16:54): DC:2E:97:AF:4E:A2
  => eth0 = dc:2e:97:af:4e:a2
  0x0F0 read LSB-first = dc:2e:97:af:4c:48; the three are one OUI
  DC:2E:97, stride 0x12D (4C:48 -> 4D:75 -> 4E:A2) => 0x0F0 = BT, stored
  least-significant byte first.
  Vendor 1.7 check_mac_addr treats 0x0F0 as big-endian text and writes the
  reversed bytes into .bt_nv.bin, i.e. it would program 48:4C:AF:97:2E:DC
  (a foreign OUI). That is a vendor bug; do not copy it. wlan0 up right now
  reads 00:03:7f:50:00:01 because qcacld looks for /lib/firmware/wlan/
  wlan_mac.bin which is absent (wbt's Wi-Fi scope, not touched here).

Controller (in-tree hci_qca, ROME/QCA1023, SOC 0x23, ROM 0x302, patch 0x111):
  $ btmgmt info
    hci0: Primary controller
    addr 00:00:00:00:5A:AD ...
    supported options: ... public-address ...
    missing options: (empty)
  => HCI_QUIRK_INVALID_BDADDR is NOT set, so the controller is "configured",
     there is no bluetoothd unconfigured handshake. hdev->set_bdaddr is set
     (qca_set_bdaddr_rome), so MGMT Set Public Address is accepted while the
     controller is down (net/bluetooth/mgmt.c:8239 rejects when powered) and
     programmed at the next power-on (hci_sync.c:5247).
  bluez 5.82 has no PublicAddress config option (strings on bluetoothd) =>
     btmgmt is the only interface.
  udev: hci0 has SUBSYSTEM=bluetooth TAGS=:systemd:, DEVPATH .../bluetooth/hci0,
     sys-subsystem-bluetooth-devices-hci0.device exists.
  boot order: hci0 ready at 19:44:02.9, bluetooth.service started 19:46:24 =>
     Before=bluetooth.service orders the apply unit first; the late/replug
     case is covered by the applier's power-cycle path.
  eth0: /sys/class/net/eth0/device/driver -> .../drivers/yt6801 (PCI),
     ID_NET_DRIVER=yt6801, up with dc:2e:97:af:4e:a2; NetworkManager active.

2. Files (all under boards/quectel-pi-h1/rootfs/ => quectel-pi-h1-vendor deb)
------------------------------------------------------------------------------
NEW usr/libexec/quectel-nv-mac   (0755) parser, prints one field, no side effects
    usage: quectel-nv-mac <bt|wlan|eth> [file]; NV_DATA / MAC_FILE env overrides.
    bt|wlan: validates both 16-byte Quec magics (0x000, 0x200) then reads the
    12-byte field (bt 0xF0 LSB-first, wlan 0xE0 text). eth: /var/persist/mac_addr.
    Validates 12 hex, non-zero, unicast; prints aa:bb:cc:dd:ee:ff lowercase.
    Exit 1 invalid/missing/unreadable (reason on stderr), 2 unknown field/usage.
    No default MAC anywhere (vendor's shared 005533225511 is dropped).
NEW usr/libexec/quectel-bt-mac   (0755) applier for one controller (hciN)
    Every btmgmt call is `timeout -k 2 ${BTMGMT_TIMEOUT:-5} ... </dev/null` so
    mgmt can never hang the unit (see incident in section 3a).
    skip (log, exit 0) if parser fails; poll info up to 3 x 0.5 s (empty =>
    exit 1); exit 0 if btmgmt already reports mac; else power off, bounded
    retry public-addr (5 x 0.2 s), power on, bounded poll addr (10 x 0.3 s);
    timeout exit 124/137 aborts at once; logger; exit 0 set/skip, 1 not set.
NEW usr/libexec/quectel-net-mac  (0755) applier for one net iface (eth|wlan iface)
    skip (log, exit 0) if parser fails or iface absent; exit 0 if
    /sys/class/net/<iface>/address already matches; else `timeout 5 ip link
    set dev <iface> address <mac> </dev/null` (runs from a udev RUN rule, must
    not block udev) and re-read /sys to verify; exit 1 + logger on fail.
NEW etc/udev/rules.d/90-quectel-bt-mac.rules
    SUBSYSTEM=="bluetooth", KERNEL=="hci[0-9]*", TAG+="systemd",
    ENV{SYSTEMD_WANTS}+="quectel-bt-mac@%k.service"
NEW etc/udev/rules.d/90-quectel-eth-mac.rules
    ACTION=="add", SUBSYSTEM=="net", DRIVERS=="yt6801",
    RUN+="/usr/libexec/quectel-net-mac eth $env{INTERFACE}"
NEW etc/systemd/system/quectel-bt-mac@.service (no [Install]: udev pulls it)
    ConditionPathExists=/var/persist/NV_data; Wants=After=var-persist.mount;
    BindsTo=After=sys-subsystem-bluetooth-devices-%i.device; no ordering
    against bluetooth.service at all (must never block it); StandardInput=null;
    TimeoutStartSec=60; ExecStart=/usr/libexec/quectel-bt-mac %i.
    Why no ordering: the measured controller is configured (section 1, missing
    options empty), so bluetoothd does not wait for us; hci0 appears ~2 min
    before bluetooth.service in the measured boot, so the unit normally runs
    with the controller down and no power cycle; if bluetoothd got there first
    the applier's power off/set/on path is race-safe.
DEL etc/systemd/system/quectel-pi-h1-restore-mac.service and its
    multi-user.target.wants symlink: superseded by the eth udev rule + parser
    (the old unit read /var/persist/mac_addr inline and ran at multi-user).
    Rollback: git checkout -- boards/quectel-pi-h1/rootfs/etc/systemd/system
    (removes the new udev/unit files: git clean -f boards/quectel-pi-h1/rootfs).

3a. Incident 2026-12-17 (wbt's full build): first version of the unit had
    Before=bluetooth.service and called btmgmt directly. On the board
    `btmgmt --index 0 --timeout 15 info` blocked for minutes while the
    controller was in setup, so bluetooth.service never started. Fix:
    Before= removed (the unit now orders nothing against bluetoothd), every
    btmgmt call wrapped in coreutils timeout with stdin from /dev/null,
    TimeoutStartSec=60 on the unit, and the retry loops cut to a few bounded
    attempts. Same hardening on the eth udev RUN path (timeout 5 ip).

3. Local verification (host, dash)
----------------------------------
Parser on copies of NV_data / mac_addr:
  bt   -> dc:2e:97:af:4c:48      wlan -> dc:2e:97:af:4d:75   eth -> dc:2e:97:af:4e:a2
  missing file rc=1, unknown field rc=2, bad magic rc=1, zero field rc=1
  (earlier prototype bug: dash has no ${var:off:len}; parser uses dd+sed)
Applier against a fake btmgmt (state file: addr/powered/public):
  fresh (powered, 00:00:00:00:5A:AD): events power-off, public dc:2e:97:af:4c:48,
    power-on; state addr=dc:2e:97:af:4c:48; rc=0
  rerun: 0 events, rc=0 (idempotent)
  parser fails: logs skip, rc=0
  public-addr always rejected: 1 power-off + 5 public attempts, rc=1
  fake btmgmt that never answers (FAKE_HANG=1, BTMGMT_TIMEOUT=1): rc=1 after
    4 s wall (3 x 1 s timeout + 3 x 0.5 s poll), i.e. bounded
dash -n passes on all three scripts; systemd-analyze verify accepts the unit
  (only "Command /usr/libexec/quectel-bt-mac is not executable" on the host,
  expected, it lives in the rootfs). udevadm verify unavailable on this host.

4. Pending: board tests (NOT RUN - need GO, wbt owns the board)
--------------------------------------------------------------
  tools/build-vendor-debs.sh quectel-pi-h1
  dpkg-deb -c out/quectel-pi-h1/local-repo/quectel-pi-h1-vendor_*_arm64.deb |
    grep -E 'libexec|udev|bt-mac'
  adb push <deb> /tmp/ && adb shell 'dpkg -i /tmp/quectel-pi-h1-vendor_*_arm64.deb;
    udevadm control --reload; systemctl daemon-reload'
  adb reboot; adb wait-for-device
  adb shell 'bluetoothctl show | grep -iE "controller|powered"; btmgmt info | head -3;
    systemctl status quectel-bt-mac@hci0.service --no-pager;
    journalctl -b -u quectel-bt-mac@hci0.service --no-pager'
  adb shell 'cat /sys/class/net/eth0/address'
  adb shell 'systemctl status bluetooth.service --no-pager | head -5'
  adb shell 'systemctl restart bluetooth; sleep 3; bluetoothctl show | grep -i controller'
  adb shell 'btmgmt --index 0 power off; btmgmt --index 0 power on; sleep 3;
    bluetoothctl show | grep -i controller'
  adb reboot; adb wait-for-device; adb shell 'bluetoothctl show | grep -i controller'
  adb shell 'NV_DATA=/nonexistent /usr/libexec/quectel-bt-mac hci0; echo rc=$?;
    /usr/libexec/quectel-nv-mac bt /dev/zero; echo rc=$?'
Expected: bluetoothctl controller address dc:2e:97:af:4c:48 after every boot and
power cycle; eth0 dc:2e:97:af:4e:a2; NV_data missing => unit skipped, address
left alone (00:00:00:00:5A:AD), one journal line.
Not verified yet: the eth udev RUN path vs NetworkManager, `btmgmt power off`
while bluetoothd is running (restart/replug race), and the 5 s poll bounds.

5. Reproduce evidence
---------------------
  adb shell 'od -A x -t x1z /var/persist/NV_data; od -A x -t x1z /var/persist/wlan_mac.bin;
    cat /var/persist/mac_addr; btmgmt info | head -5;
    udevadm info -q property /sys/class/bluetooth/hci0 | head -5'
  adb shell 'readlink /sys/class/net/eth0/device/driver'

7. Final (lead, supersedes the btmgmt design above)
---------------------------------------------------
btmgmt (bluez 5.82) needs a tty: in a unit it prints nothing and hangs even for
`info` (timeout 5 -> rc 124), which caused the exit-75 restart storm. The final
quectel-bt-mac uses `bluetoothctl --timeout 2 mgmt.<cmd>`, which needs no tty:
mgmt.info -> (power off) -> mgmt.public-addr -> (power on) -> recheck; exit 75
lets the unit retry (bounded: StartLimitBurst=20/120 s, RestartSec=3) while the
mgmt index is not up yet or power-on has not applied the address.
Measured after adb push of the files + reboot (2 boots):
  [12.047] quectel-net-mac: eth0 address set to dc:2e:97:af:4e:a2
  [12.566] NetworkManager: (eth0): new Ethernet device       (after the MAC)
  [18.349] quectel-bt-mac: ... retrying ; [31.778] hci0 address set to dc:2e:97:af:4c:48
  bluetoothctl show: Controller DC:2E:97:AF:4C:48 (public), Powered: yes
  same after `systemctl restart bluetooth` and bluetoothctl power off/on
  NV_DATA=/nonexistent -> "skipping hci0: no valid factory BT address", rc 0
Not verified: wlan MAC (qcacld wants wlan/wlan_mac.bin; separate task), and a
full build + flash with these files (they were pushed by adb).
