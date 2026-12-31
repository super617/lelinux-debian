# 08 — Raise system image size 8 GiB → 12 GiB (fixfs2 rework)

- Date: 2026-12-31 10:15 CST
- Scope: task #10. Edit `boards/quectel-pi-h1/board.env` and
  `boards/quectel-pi-h1/flash/rawprogram0.xml` only.
- No commit, no debos build, no flash. Original `out/quectel-pi-h1/` untouched.

## Change

1. `boards/quectel-pi-h1/board.env`:
   `SYSTEM_GIB=8` → `SYSTEM_GIB=12` (line 67).
2. `boards/quectel-pi-h1/flash/rawprogram0.xml`, system line only:
   - `size_in_KB="8388608.0"` → `size_in_KB="12582912.0"` (12 × 1024 × 1024 KiB)
   - `num_partition_sectors="2097152"` → `num_partition_sectors="3145728"`
     (12 × 1024^3 / 4096)
   - `start_sector="138758"` and all other attributes unchanged; efi line
     unchanged byte-for-byte (`start_sector="6"`, 512 MiB).

`git diff` of the two files (excluding pre-existing unrelated uncommitted work
in the tree) shows exactly these two edits:

```diff
--- a/boards/quectel-pi-h1/board.env
+++ b/boards/quectel-pi-h1/board.env
-SYSTEM_GIB=8
+SYSTEM_GIB=12
--- a/boards/quectel-pi-h1/flash/rawprogram0.xml
+++ b/boards/quectel-pi-h1/flash/rawprogram0.xml
-  <program start_sector="138758" size_in_KB="8388608.0" ... num_partition_sectors="2097152" ...
+  <program start_sector="138758" size_in_KB="12582912.0" ... num_partition_sectors="3145728" ...
```

## Other references found (grep, read-only)

Searched `tools/ boards/ debian/ quectel_build/ skills/` for `SYSTEM_GIB`,
`8388608`, `2097152`:

- `tools/make-flash-image.sh`: reads `SYSTEM_GIB` from `board.env`, generic — no
  change needed.
- `skills/add-board/SKILL.md:61`: default column still says `SYSTEM_GIB | 8`.
- `skills/build/SKILL.md:175`: usage example `SYSTEM_GIB=10`.
- `quectel_build/QSM565DWFPARL1A01_BP01.001_Linux6.6.38_V01/rawprogram0.xml`:
  vendored vendor copy, unrelated to this SDK board.
- `tools/linux-ramdump-parser-v2/*.py` matches are bitmask constants, unrelated.
- Historical `log/` docs not touched.

The two skill docs are examples/defaults, not board facts; left unchanged in
this task (can be synced separately if desired).

## Verification

Host `btrfs-progs v5.16.2`, `e2fsprogs`, `fakeroot`, `mkfs.vfat`. Real
`out/quectel-pi-h1/rootfs.tar` and `linux-quectel-pi-h1.efi` copied into
`/tmp/fixfs2-btrfs/` and `/tmp/fixfs2-ext4/`; each run used `OUT=/tmp/fixfs2-*`.

### btrfs

Command:

```bash
ROOTFS_FS=btrfs OUT=/tmp/fixfs2-btrfs tools/make-flash-image.sh quectel-pi-h1
```

Result: rc=0, elapsed 58 s. Measured:

- `mkfs.btrfs --rootdir ... --shrink` minimum 9.64 GiB (fits in 12 GiB).
- `stat -c %s /tmp/fixfs2-btrfs/flash/system-small.img` =
  **12884901888** (12 GiB).
- `blkid -s TYPE -o value` = `btrfs`; `blkid -s LABEL -o value` = `system`.
- `btrfs check --readonly` rc=0 (no error).
- `/tmp/fixfs2-btrfs/flash/rootfs/etc/fstab` root line:
  `/dev/disk/by-partlabel/system  /  btrfs  rw,noatime  0 0`
- `diff -u boards/quectel-pi-h1/flash/rawprogram0.xml /tmp/fixfs2-btrfs/flash/rawprogram0.xml`
  → identical.
- Warning only: `prog_firehose_Qcm6490_ddr.elf not found` (vendor binary not
  copied into temp OUT; expected).

### ext4

Command:

```bash
ROOTFS_FS=ext4 OUT=/tmp/fixfs2-ext4 tools/make-flash-image.sh quectel-pi-h1
```

Result: rc=0, elapsed 99 s. Measured:

- `stat -c %s /tmp/fixfs2-ext4/flash/system-small.img` =
  **12884901888** (12 GiB).
- `blkid -s TYPE -o value` = `ext4`; `blkid -s LABEL -o value` = `system`.
- `/etc/passwd` `User: 0 Group: 0`; `/usr/bin/sudo` `Mode: 04755`
  (fakeroot ownership preserved).
- `/tmp/fixfs2-ext4/flash/rootfs/etc/fstab` root line matches the pre-change
  literal byte-for-byte (`... ext4    rw,errors=remount-ro ... 0      1`).
- `diff -u` of generated `rawprogram0.xml` vs board file → identical.

### Other checks

- `bash -n tools/make-flash-image.sh` → ok.
- Original `out/quectel-pi-h1/` files md5 + mtime unchanged after both runs:
  - `rootfs.tar` `57f81c4a5eaad9a1187915650b5237d5`, size 6704332800, mtime 1798673410
  - `linux-quectel-pi-h1.efi` `251c1c70c4c953950b5b4c3925de79d7`, size 33043968, mtime 1798673415
  - `flash/system-small.img` `f05e132a6579a09281bfaff5b1a88e14`
  - `flash/rawprogram0.xml` `edf3e32a7f9eaa0780b7efbdb6e39cdf`, size 627, mtime 1798673445
  - `flash/efi.img` `3dd08992fdc2f7e66fd034069b2ded28`, size 536870912, mtime 1798673445

## Rollback

```bash
git checkout -- boards/quectel-pi-h1/board.env boards/quectel-pi-h1/flash/rawprogram0.xml
```

(Note: `board.env` has unrelated uncommitted changes from earlier tasks in the
same file — `VENDOR_VER=21`; do not blindly checkout the whole file unless those
should be discarded too. Minimally revert just the two lines:
`SYSTEM_GIB=12`→`8` and `12582912.0`/`3145728`→`8388608.0`/`2097152`.)

## Unverified / next steps

- Full debos build (`./build-firmware.sh quectel-pi-h1`) with the new 12 GiB
  size not run here.
- On-board flash (`qdl -s ufs`), boot, and first-boot grow-rootfs service not
  tested. Board partition is already ~114 GiB, so a 12 GiB initial image fits;
  GPT/start_sector untouched.
- Firehose programmer warning expected because temp OUT did not include the
  vendor `prog_firehose_Qcm6490_ddr.elf`.
- `skills/add-board/SKILL.md` default `8` and `skills/build/SKILL.md` example
  `10` still show old values (docs only).
