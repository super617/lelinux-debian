---
name: btrfs-snapctl
description: >-
  btrfs rootfs snapshots and switching on this SDK's Debian image: on-demand
  `snapctl init` into `@system`/`@backup` subvolumes, boot-subvolume selection,
  rollback, backup/restore, boot-confirm and initramfs fallback. Covers `snapctl`
  commands, `snap-meta/{current_vol,boot_attempts,boot_fail_vol,init_failed}`,
  restore_flag, the 4K-sector ESP, and why first boot stays on the btrfs
  top-level. Use when asked about btrfs rootfs / snapctl / snapshot / rollback /
  on-demand init / btrfs 子卷切换 / 回滚, or "root is still top-level". Not for
  flashing (see flash) or packaging debs (see vendor-packaging).
---

# btrfs-snapctl: btrfs root subvolumes, switching and rollback

How the Debian image boots from a btrfs `system` partition, switches root
subvolumes on demand, and falls back when a subvolume does not boot. Verified on
Quectel Pi H1 (QCS6490). The files live under
`boards/quectel-pi-h1/rootfs-btrfs/` (`BTRFS_ROOTFS_DIR`) and ship as the
independent package `quectel-pi-h1-snapctl` (`$BTRFS_PKG`, version
`${BTRFS_VER}+${KDEBVER}`): `/usr/sbin/snapctl`, the initramfs selector
`/usr/lib/snapctl/initramfs-selector`, `/etc/default/snapctl`,
`quectel-pi-h1-snap-boot.service` and the initramfs hooks. The package is built
by `tools/build-vendor-debs.sh` only when `ROOTFS_FS=btrfs`, `Depends:
linux-image-$KVER (= $KDEBVER), btrfs-progs`, and `Replaces`/`Breaks` the older
vendor deb that used to carry these files. It is installed only on btrfs rootfs
builds; an `ext4` rootfs build contains none of these scripts, services,
initramfs hooks or `btrfs-progs`. Removing the package removes snapctl, its
initramfs hooks and the service (not tested on hardware here):

```bash
apt-get remove quectel-pi-h1-snapctl
update-initramfs -u -k all     # drop the removed hook from the initramfs
```

---

## 1. Default state (first boot)

- One btrfs partition (`/dev/disk/by-partlabel/system`, label `system`), no
  separate rootfs slots.
- With no `snap-meta/current_vol` the initramfs selector logs
  `snapctl: no current_vol on top-level (first boot); leaving stock mount
  untouched` and boots the btrfs top-level (subvolid=5).
- There is **no first-boot auto-conversion service**. `quectel-pi-h1-snap-boot.service`
  runs `snapctl boot-confirm`, which is a no-op on top-level:
  `snapctl: root is btrfs top-level; no-op (run 'snapctl init' on demand)`.
- Conversion is opt-in: an application or integrator runs `snapctl init`.

## 2. State model

- Top-level metadata directory `snap-meta/` (visible only on the top-level
  mount at `/mnt/snap-top`, removed from inside `@system`):
  - `current_vol`: subvolume to boot, e.g. `@system` or `@vtest`
  - `boot_attempts`: counter of unconfirmed boots of `current_vol`
  - `boot_fail_vol`: subvolume that exhausted boot attempts
  - `init_failed`: last failed `snapctl init` message
- Subvolumes on top-level: `@system` (init target), `@backup` (snapshot of
  `@system`), plus any `@vN` snapshots that coexist (created manually via a
  top-level mount).
- Each subvolume carries its own UKI backup at
  `/var/lib/snapctl/current.efi` with `current.efi.md5`; `snapctl init` and
  `boot-confirm` copy it from the ESP UKI
  (`/boot/efi/EFI/Linux/linux-qcm6490-idp.efi`).

## 3. Commands (`snapctl <command>`)

| Command | Effect |
|---|---|
| `current` | Print subvolume of the running root from `/proc/mounts` (`/` on top-level, `/<vol>` else) |
| `list` | List subvolumes on the top-level (`current`/`backup` markers) and `snap-meta` values |
| `init [--force]` | Create `@system` and `@backup`, copy ESP UKI into `@system`, write `current_vol=@system`, reboot |
| `backup` | Refresh `@backup` from `current_vol`, clearing `restore_flag` |
| `restore` | Rebuild `current_vol` from `@backup` and write `@backup`'s UKI to the ESP |
| `rollback <vol>` | Set `current_vol=<vol>` and write its UKI backup to the ESP; does not reboot |
| `delete <vol>` | Delete a subvolume; refuses current, `@system`, `@backup` |
| `boot-confirm` | Top-level: no-op. Subvolume: clear counters/`restore_flag`, refresh UKI backup. On `@backup`: restore and reboot |
| `upgrade` | Not implemented (Stage 3); exits 1 |

`snapctl init` validates the ESP UKI before creating anything, removes stale
`@system`/`@backup`, and on failure writes `snap-meta/init_failed` after
cleaning partial subvolumes. `SNAPCTL_NO_REBOOT=1` skips the reboot.

## 4. Boot selection and fallback (initramfs selector)

1. Mount the top-level; read `snap-meta/current_vol`. Missing or invalid name ->
   no `/conf/param.conf`, stock top-level mount.
2. Select fallback when the target subvolume has a `restore_flag` file, when
   `snap-meta/boot_fail_vol == current_vol`, or when
   `boot_attempts + 1 >= BOOT_FAIL_THRESHOLD` (default 3). On threshold, write
   `boot_fail_vol=<current_vol>`, reset `boot_attempts`, and fall back.
3. Fallback chain: `@backup` (unless it is the excluded current target), then
   `@system` (unless excluded), else leave the stock top-level mount.
4. Otherwise increment `boot_attempts` and select `current_vol`.
5. Write `ROOTFLAGS="-o subvol=<target>"` and `ROOTFSTYPE=btrfs` to
   `/conf/param.conf`, logging `snapctl: selected subvolume <target>`.

On a successful boot `snapctl boot-confirm` clears `boot_attempts`,
`boot_fail_vol` and `restore_flag` and logs `boot confirmed for <vol>`. Booting
`@backup` triggers `restore` of the previous target and a reboot instead.

## 5. Constraints and pitfalls

- **ESP is 4K-sector FAT**: `mkfs.vfat -F 32 -S 4096`, matching UFS 4096-byte
  logical sectors. A 512-byte-sector ESP will not work on this board.
- `rollback <vol>` requires `<vol>` to exist, to contain
  `/var/lib/snapctl/current.efi`, and to not be `@backup`; it does not reboot —
  run `reboot` yourself.
- `restore` warns and leaves the ESP UKI unchanged if `@backup` has no UKI
  backup.
- There is no automatic history/version management and no `snapshot` command;
  create `@vN` subvolumes manually from a top-level mount. Only one backup slot
  (`@backup`) exists.
- Keep `ESP_UKI_NAME` in `/etc/default/snapctl` in sync with `board.env`.
- Bump `BTRFS_VER` in `board.env` whenever `rootfs-btrfs/` changes so the
  rebuilt package replaces the old one in the local repo.

## 6. Verified on hardware and open limits

Verified on Quectel Pi H1 on 2027-01-01 with the task #27 image (`VENDOR_VER=24`;
the files were later moved to the separate `quectel-pi-h1-snapctl` package, not
re-verified on hardware after that split), evidence in
`log/2026-12-29-quectel-ota-btrfs/25-snapctl-board-verify.md` and `board-run3/`:

- first boot stayed on the top-level, no `snap-meta`, no auto reboot;
- `snapctl init` created `@system`/`@backup`, rebooted into `@system`,
  `boot-confirm` logged `boot confirmed for @system`;
- `snapctl backup`, `@vtest` snapshot + `rollback @vtest` (manual reboot),
  `rollback @system`, and `delete @vtest` passed; `rollback` did not reboot.

Not verified on the final image: the threshold/`restore_flag`/`boot_fail_vol`
fallback paths (only exercised in earlier offline mock and board-run2 runs),
and `SNAPCTL_NO_REBOOT=1` on hardware. Stage 3 `snapctl upgrade` is unimplemented.
