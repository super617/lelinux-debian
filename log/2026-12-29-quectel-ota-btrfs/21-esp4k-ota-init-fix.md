# 21 — ESP 4K FAT sectors and ota_run init failure handling (task #23, worker `fixesp`)

- Date: 2026-12-31 (UTC)
- Scope: fix the two defects from `20-board-verification.md` and rebuild the
  image once with `buildall`. No flash, no commit.
- Result: both fixes implemented, offline mock tests pass, buildall succeeds.

## Changes

| File | Change |
|---|---|
| `tools/make-flash-image.sh` | efi.img generator now runs `mkfs.vfat -F 32 -S 4096 -n efi "$EFI_IMG"` (keeps FAT32 and label `efi`). Comment added (2 lines max). Other ext4/btrfs logic untouched. |
| `boards/quectel-pi-h1/rootfs/usr/sbin/ota_run` | Split `mount_esp` into non-fatal `try_mount_esp` + fatal wrapper. `cmd_init` now validates/mounts the ESP and stages the ESP UKI (with md5 check) **before** creating `@system`/`@backup`. `sync_esp_uki_to_state_dir` accepts an optional pre-staged source. `init_mark_failed` now calls `init_cleanup_partial`, which removes staged UKI temp, `@system`, `@backup` only when `current_vol` is absent and root is top-level, then writes `ota-meta/init_failed` and exits nonzero. Stale `@system`/`@backup` are removed before rebuild; `--force` clears `init_failed` first. |
| `boards/quectel-pi-h1/board.env` | `VENDOR_VER=22` -> `VENDOR_VER=23` only. |

## Offline verification

### efi.img (FAT32, 4K logical sectors)

Tested with a 512MiB image built the same way (`truncate -s 524288K`,
`mkfs.vfat -F 32 -S 4096 -n efi`, `mcopy` of the UKI, `bootaa64.efi`,
`boot/loader/loader.conf`, `boot/loader/entries/boot.conf`):

```text
bytes_per_sector= 4096
spc= 1
rsvd= 32
fsck.vfat -vn: 11 files, 291/130784 clusters, rc=0
```

Vendor 1.7 `efi.bin` comparison: bytes_per_sector=4096, spc=16, rsvd=16,
`fsck.vfat -vn` clean. Our mkfs default picks spc=1/rsvd=32 for 512MiB; both are
valid FAT32 and fsck is clean.

### ota_run init mock (OTA_* env overrides, sh/dash/bash)

Ran a temp-dir harness with PATH shims for `mount`/`umount`/`btrfs` and a fake
ESP/top-level tree, 3 shells (sh, dash, bash), all 39 assertions pass:

- ESP mount fail (clean top-level): rc=1, `ota-meta/init_failed` written, no
  `current_vol`, no `@system`/`@backup`, no staged UKI temp.
- ESP mount fail with legacy stale `@system`/`@backup`: rc=1, marker written,
  both stale subvolumes removed.
- Marker present without `--force`: rc=0, marker kept, no `current_vol`, no
  reboot.
- `--force` with marker + stale subvols: rc=0, marker cleared, stale removed,
  `current_vol=@system`, `@system`/`@backup` recreated, UKI backup matches ESP
  UKI, reboot called, no temp left.
- Clean success path (snapshot): `current_vol=@system`, snapshot content, backup
  subvolume, UKI backup in `@backup`, reboot called, no `init_failed`.
- Fallback copy path (top-level snapshot fails): creates `@system`, copies
  content, backs up UKI, creates `@backup`, writes `current_vol`, reboots.
- Late failure (backup snapshot fails after `@system` and UKI backup): rc=1,
  `init_failed` written, no `current_vol`, `@system`/`@backup` cleaned, no staged
  UKI temp, no reboot.
- Idempotent second `init` with `current_vol` set: rc=0, no reboot.

Syntax checks: `sh -n`, `bash -n`, `dash -n` all OK for `ota_run`; `bash -n`
OK for `tools/make-flash-image.sh`.

## buildall result (one run)

Command: `. quectel_build/compile/build.sh; buildall`, log `/tmp/fixesp.log`,
exit code 0 (`done rc=0`).

Key log lines:

```text
[INFO] buildall: board=quectel-pi-h1 variant=gnome rootfs_fs=btrfs stamps_only=0
[+] incremental rootfs: .../out/quectel-pi-h1/rootfs.tar
Setting up quectel-pi-h1-vendor (23+7.2.0-qcom-next-20260826-26quecpih1) ...
update-initramfs: Generating /boot/initrd.img-7.2.0-qcom-next-20260826
[+] 7/7 UKI and flash images
[*] building system.img (12GiB, btrfs)
[*] checking btrfs image integrity
[+] building efi.img (512MiB FAT32 with the DTB-carrying UKI)
[+] all done
[INFO] buildall: done, artifacts in .../out/quectel-pi-h1/
```

## Built artifact evidence

### efi.img

```text
out/quectel-pi-h1/flash/efi.img: 512M
bytes_per_sector=4096, spc=1, rsvd=32
fsck.vfat -vn: 11 files, 8226/130784 clusters, rc=0
mdir: EFI/Linux/linux-qcm6490-idp.efi (33549312 bytes)
      EFI/BOOT/bootaa64.efi (103936 bytes)
      boot/loader/loader.conf (29 bytes)
      boot/loader/entries/boot.conf (95 bytes)
```

### rootfs.tar

```text
./usr/sbin/ota_run sha/size 16006; contains try_mount_esp, init_cleanup_partial,
  init_mark_failed -> init_cleanup_partial, ESP staging before subvolume creation,
  pre-staged UKI passed to sync_esp_uki_to_state_dir.
./etc/systemd/system/quectel-ota-init.service present (ConditionPathExists=!/ota-meta/init_failed,
  ExecStart=/usr/sbin/ota_run init).
./var/lib/dpkg/status: Package quectel-pi-h1-vendor Version 23+7.2.0-qcom-next-20260826-26quecpih1.
./etc/initramfs-tools/hooks/quectel-ota, ./etc/initramfs-tools/scripts/local-top/quectel-ota,
./etc/default/quectel-ota, ./usr/lib/quectel-ota/ota-initramfs present.
No btrfs.ko anywhere in rootfs.tar (btrfs is built-in); modules.builtin contains
kernel/fs/btrfs/btrfs.ko.
boot/initrd.img-7.2.0-qcom-next-20260826 (16M) contains
etc/default/quectel-ota, scripts/local-top/quectel-ota, usr/lib/quectel-ota/ota-initramfs;
no btrfs module file in initrd.
```

### flash / local repo

```text
flash/system-small.img: 12884901888 bytes (12 GiB)
blkid: LABEL="system" BLOCK_SIZE="4096" TYPE="btrfs"
flash/rawprogram0.xml: efi (start_sector=6, 131072 sectors, 524288 KiB,
  SECTOR_SIZE_IN_BYTES=4096) and system (start_sector=138758, 3145728 sectors,
  12582912 KiB, SECTOR_SIZE_IN_BYTES=4096); unchanged structure and consistent
  with board rawprogram0.xml.
local-repo quectel-pi-h1-vendor_23+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb present.
```

## Not verified

- Not reflashed and not booted on the board (per task scope), so UEFI firmware
  loading the 4096-byte-sector FAT32 ESP on real hardware is **unverified**
  (kernel mount of 4K-sector FAT was proven earlier in
  `serial-04-fat4k-test.log`; the new image's ESP was only verified offline via
  fsck/mtools).
- On-board `quectel-ota-init.service` success path and the `ota_run init
  --force` recovery path were exercised only by the host mock, not on btrfs/UFS
  hardware.
- `buildall` incremental rootfs was used; kernel module files were reused, not
  recompiled from scratch.

## Revert

- `tools/make-flash-image.sh`: revert the one-line `mkfs.vfat ... -S 4096` and
  its comment.
- `boards/quectel-pi-h1/board.env`: change `VENDOR_VER=23` back to `22`.
- `ota_run` is untracked; revert by dropping `try_mount_esp`,
  `init_cleanup_partial`, the staged-UKI argument in
  `sync_esp_uki_to_state_dir`, and restoring the old `cmd_init` order.
