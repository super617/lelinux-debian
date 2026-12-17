# BT (and later Wi-Fi/eth) factory MAC from the persist partition (contract)

## Vendor 1.7 behaviour (do NOT copy its style)
check_mac_addr (layers/meta-quectel/recipes-quectel/wifi-bt-drv/files/WiFi/scripts/):
greps /var/persist/NV_data for "Quec-Head-nv1-v1 ... Quec-Tail-nv1-v1", takes the
12 hex chars before the tail as BT MAC, falls back to a SHARED default 005533225511,
writes /etc/bluetooth/.bt_nv.bin for the patched qcom-hciattach, and in the same
script kills hciattach, toggles rfkill, insmods wlan.ko, sleeps. /var/persist =
/dev/disk/by-partlabel/persist (meta-qcom-hwe var-persist.mount).
Problems: one script doing everything, sleeps, a shared default MAC on every
board, a file nobody reads on our stack.

## Our stack
hci_qca (ROME path, SOC 0x23) in-tree; BD addr currently 00:00:00:00:5A:AD.

## Scope extension (user approved the overall design)
After BT passes, same parser for:
- eth (yt6801): udev rule ACTION=="add", SUBSYSTEM=="net", DRIVERS=="yt6801" ->
  `ip link set dev $name address <mac>` before NetworkManager takes the link.
- wlan (qcacld): only after Wi-Fi enumerates (teammate wbt). Prefer the same udev
  `ip link set` path; if qcacld refuses, provide wlan/wlan_mac.bin from /run via
  a firmware search path, never by writing into /usr/lib/firmware at runtime.
For every field: invalid/missing -> leave the address alone and log.

## Goals: elegant + reliable
1. Find out first (read-only, on the board):
   - Does partlabel `persist` exist, its fs type; does NV_data exist; record layout
     (hexdump around Quec-Head/Tail), which fields are BT / WLAN / ETH MACs.
   - Does hci_qca expose the controller as UNCONFIGURED (invalid-bdaddr quirk ->
     `btmgmt info` shows "unconfigured"/missing options public-address)? That
     decides the mechanism: with the quirk, bluetoothd holds the controller until
     a public address is set via mgmt (Set Public Address), which is race-free.
2. Design (propose to the lead BEFORE implementing), preferred shape:
   - Read persist without mounting it rw: a systemd mount unit `ro,nodev,nosuid,noexec`
     (or read the file with debugfs/a read-only loop if not mountable), shipped in
     the vendor deb (boards/<board>/rootfs/), never written by us.
   - One small, tested parser (`quectel-nv-mac`) that prints the MAC for a field,
     validates it (12 hex, not 0, not multicast/broadcast), exit 1 otherwise. No
     shared default: if invalid, leave the address alone and log it.
   - Event-driven apply, no sleeps: a systemd template unit triggered by the hci
     device (udev TAG+=systemd, SYSTEMD_WANTS / BindsTo=sys-subsystem-bluetooth-
     devices-%i.device), ordered before or racing-safe with bluetooth.service,
     running `btmgmt --index %i public-addr <mac>`; idempotent (skip if already set).
   - Reusable for Wi-Fi/eth later (same parser, different field), but only BT now.
3. Implement after the lead approves; ship via vendor deb (skills/vendor-packaging);
   test on the board only after the lead says GO (teammate wbt is rebooting/flashing
   for Wi-Fi experiments): install the vendor deb, reboot twice, verify
   `bluetoothctl show` address == NV_data MAC, survives `systemctl restart bluetooth`
   and `btmgmt power off/on`, and behaves sanely with NV_data missing (unit skips).

Rules: English, comments <=2 lines, edit tool for tracked files, no board names in
shared code, no version bumps, no commit, never write to the persist partition.
Evidence + README.txt in log/2026-12-17-bt-mac/.
