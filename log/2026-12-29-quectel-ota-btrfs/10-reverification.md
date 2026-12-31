# 10 — Independent re-verification of final implementation (verify2)

- Date: 2026-12-31
- Role: independent verifier (`verify2`); read-only except this file.
- Scope: re-verify the final `ROOTFS_FS` implementation including the 12 GiB
  `SYSTEM_GIB` size fix. No source edited, no commit, no debos, no flash.
- Result: **A/B/C/D/E all PASS** for the measured items. Full debos, on-board
  boot/grow, btrfs fakeroot ownership, `-n 4096` and qdl flashing remain
  unverified (listed at the end).

---

## A. Static checks — PASS

Commands:

```bash
for f in tools/lib.sh build-firmware.sh tools/make-flash-image.sh \
         tools/update-rootfs.sh quectel_build/compile/build.sh; do
  bash -n "$f"; echo "$f rc=$?"
done
sh -n boards/quectel-pi-h1/rootfs/usr/sbin/quectel-pi-h1-grow-rootfs
git diff -U0 -- tools/lib.sh build-firmware.sh tools/make-flash-image.sh \
  tools/update-rootfs.sh debian/recipes/rootfs.yaml quectel_build/compile/build.sh \
  | grep '^+' | grep -inE 'quectel-pi-h1|quectel_pi'
git diff -- boards/quectel-pi-h1/flash/rawprogram0.xml
git show HEAD:tools/make-flash-image.sh | grep 'ext4    rw,errors=remount-ro'
grep 'ext4    rw,errors=remount-ro' tools/make-flash-image.sh
git show HEAD:tools/make-flash-image.sh | sed -n '/^mke2fs -q -F -t ext4/,+1p'
sed -n '/^  mke2fs -q -F -t ext4/,+1p' tools/make-flash-image.sh | sed 's/^  //'
md5sum out/quectel-pi-h1/rootfs.tar out/quectel-pi-h1/linux-quectel-pi-h1.efi \
  out/quectel-pi-h1/flash/system-small.img out/quectel-pi-h1/flash/efi.img \
  out/quectel-pi-h1/flash/rawprogram0.xml
```

Measured:

- `bash -n`: all five scripts `rc=0`; grow script `sh -n` `rc=0`.
- Added lines in shared files contain no board name (`NONE`). The only board
  names in `quectel_build/compile/build.sh` are the pre-existing project->board
  mapping/help text.
- ext4 fstab root line: byte-identical to HEAD
  (`EXT4_FSTAB_LINE_IDENTICAL=YES`):
  `/dev/disk/by-partlabel/system               /         ext4    rw,errors=remount-ro                                                 0      1`
- ext4 image command: byte-identical to HEAD
  (`MKE2FS_IDENTICAL=YES`):
  `mke2fs -q -F -t ext4 -b 4096 -L system -d "$R" \`
  `       -E lazy_itable_init=1,lazy_journal_init=1 "$IMG"`
  The diff only wraps the existing branch in `if/else`; the generic
  `IMG_OK=0` / EXIT trap was added for failed-image cleanup.
- `rawprogram0.xml`: diff touches only the `system` line; `efi` line unchanged.
  - `system size_in_KB="12582912.0"` = `12*1024*1024` KiB (PASS).
  - `system num_partition_sectors="3145728"` = `12*1024^3/4096` (PASS).
  - `start_sector="138758"` and all other attributes unchanged.
  - `board.env`: `SYSTEM_GIB=12`.
- Original `out/quectel-pi-h1/` md5 before and after all tests identical:
  - `rootfs.tar` `57f81c4a5eaad9a1187915650b5237d5` (size 6704332800)
  - `linux-quectel-pi-h1.efi` `251c1c70c4c953950b5b4c3925de79d7` (size 33043968)
  - `flash/system-small.img` `f05e132a6579a09281bfaff5b1a88e14` (size 8589934592, mtime 07:30:45)
  - `flash/efi.img` `3dd08992fdc2f7e66fd034069b2ded28` (size 536870912)
  - `flash/rawprogram0.xml` `edf3e32a7f9eaa0780b7efbdb6e39cdf` (size 627, mtime 07:30:45)

Verdict: **PASS**.

---

## B. Configuration priority matrix re-test — PASS

Method (repo files not modified): for each case a temporary SDK view was made
under `/tmp/verify2-cfg-Fm16Ct/<case>/` containing a copy of `tools/lib.sh` and
symlinks to the repo `versions.env`, `boards`, `le2.1`; a per-case `config.env`
was placed there. Each test ran `sdk_init quectel-pi-h1` in a subshell and
printed `$ROOTFS_FS`. Default cases used `env -u ROOTFS_FS`.

| # | Case | Env / config.env | Result | Verdict |
|---|---|---|---|---|
| B1 | repo default config.env | no env override | `ROOTFS_FS=btrfs`, rc=0 | PASS |
| B2 | config.env override | `ROOTFS_FS="${ROOTFS_FS:-ext4}"` | `ROOTFS_FS=ext4`, rc=0 | PASS |
| B3 | env overrides config.env | repo config.env (btrfs) + `ROOTFS_FS=ext4` | `ROOTFS_FS=ext4`, rc=0 | PASS |
| B4 | illegal value | `ROOTFS_FS=xfs` | `[x] ROOTFS_FS must be ext4 or btrfs (got 'xfs')`, rc=1 | PASS |
| B5 | missing config.env | isolated SDK copy without config.env | `ROOTFS_FS=btrfs`, rc=0 | PASS |

Repo `config.env` md5 before/after: `c7badc7768412feb9453850ba5b988e6`
(unchanged).

Verdict: **PASS**.

---

## C. Official entry `quectel_build/compile/build.sh` — PASS

Commands:

```bash
bash -c 'source quectel_build/compile/build.sh; buildenv'
env -u ROOTFS_FS bash -c 'source quectel_build/compile/build.sh; STAMPS_ONLY=1 buildall'
ROOTFS_FS=ext4 STAMPS_ONLY=1 bash -c 'source quectel_build/compile/build.sh; STAMPS_ONLY=1 buildall'
ROOTFS_FS=xfs STAMPS_ONLY=1 bash -c 'source quectel_build/compile/build.sh; STAMPS_ONLY=1 buildall'
```

Measured:

- `buildenv`: rc=0, prints `rootfs fs     = btrfs` (no side effect;
  `quectel_build/config/buildconfig.sh` mtime stayed `09:50:30`).
- Default `STAMPS_ONLY=1 buildall`: rc=0; prints
  `buildall: board=quectel-pi-h1 variant=gnome rootfs_fs=btrfs stamps_only=1`,
  and inner `build-firmware.sh` prints `rootfs fs= btrfs`.
  - `rootfs-pkgs` `a00d8df27d963fbdf0c08a8384917c50499c62fac1ea458efcd03cc1692eddcc`
  - `images` `d02a8279efeb7bff158fe69d111cf4525baa2f7915f8e9198f7a05e788fad213`
  - computed `rootfs stamp` `c456cb3bfaeaedccce37f4c29b5582de2bec0310ae8c836a5e815cb6ea39efef`
- `ROOTFS_FS=ext4 STAMPS_ONLY=1 buildall`: rc=0; prints
  `rootfs_fs=ext4` and inner `rootfs fs= ext4`.
  - `rootfs-pkgs` `efb137ba49e6e5964d1b954682e57905d83c0791c017c9139d20306266949246`
  - `images` `3b2beeab6a7ba946f0f50a1e4127dde886da6037fc057d82fe3f10bb619dac22`
  - computed `rootfs stamp` `a431ea48924bc0fcd2d410e1606d158866d9aea5a24a4517c20b893e523caf4a`
- Both hashes differ between ext4 and btrfs. `rootfs_fs` is present in
  `rootfs_stamp_hash` (`build-firmware.sh:125`), `images_hash` (`:165`) and
  passed to debos as `-t "rootfsfs:$ROOTFS_FS"` (`:349`).
  Note: the `images` hash differs from report 06 because
  `tools/make-flash-image.sh` and `board.env` changed afterwards (size fix +
  12 GiB), which is an expected input change.
- `ROOTFS_FS=xfs STAMPS_ONLY=1 buildall`: rc=1 with
  `[ERROR] buildall: ROOTFS_FS must be ext4 or btrfs (got 'xfs')`.

Verdict: **PASS**.

---

## D. Real rootfs image generation re-verification (2 images) — PASS

Setup: temp OUT dirs `/tmp/verify2-out-btrfs` and `/tmp/verify2-out-ext4`;
each copied `out/quectel-pi-h1/rootfs.tar`, `out/quectel-pi-h1/linux-quectel-pi-h1.efi`
and the firehose programmer into the temp flash dir. No debos; original
`out/quectel-pi-h1/` untouched (hashes above).

### D1. btrfs

```bash
ROOTFS_FS=btrfs OUT=/tmp/verify2-out-btrfs tools/make-flash-image.sh quectel-pi-h1
```

- rc=0; `mkfs.btrfs --rootdir --shrink` minimum **9.64 GiB** (Data single
  8.62 GiB, Metadata DUP 512 MiB, System DUP 8 MiB), fits in 12 GiB.
- `stat -c %s /tmp/verify2-out-btrfs/flash/system-small.img` =
  **12884901888** (12 GiB).
- `blkid`: `TYPE=btrfs`, `LABEL=system`.
- `btrfs check --readonly` rc=0 (7/7 checks, quota skipped because not enabled).
- temp rootfs `/etc/fstab` root line:
  `/dev/disk/by-partlabel/system               /         btrfs   rw,noatime                                                           0      0`
- `diff -u boards/quectel-pi-h1/flash/rawprogram0.xml /tmp/verify2-out-btrfs/flash/rawprogram0.xml`
  → identical (`RAWPROGRAM_IDENTICAL=YES`).

Verdict: **PASS**.

### D2. ext4

```bash
ROOTFS_FS=ext4 OUT=/tmp/verify2-out-ext4 tools/make-flash-image.sh quectel-pi-h1
```

- rc=0.
- `stat -c %s /tmp/verify2-out-ext4/flash/system-small.img` =
  **12884901888** (12 GiB).
- `blkid`: `TYPE=ext4`, `LABEL=system`.
- temp rootfs `/etc/fstab` root line:
  `/dev/disk/by-partlabel/system               /         ext4    rw,errors=remount-ro                                                 0      1`
- `diff -u boards/quectel-pi-h1/flash/rawprogram0.xml /tmp/verify2-out-ext4/flash/rawprogram0.xml`
  → identical (`RAWPROGRAM_IDENTICAL=YES`).
- Script's `debugfs` output showed `/usr/bin/sudo` `Mode: 04755`,
  `User: 0 Group: 0` (incidental ext4 ownership check).

Verdict: **PASS**.

---

## E. Recipe / grow / entry static checks — PASS (static)

- `debian/recipes/rootfs.yaml`:
  - `$rootfsfs` defaults to `btrfs`, with `fail` validation for values other
    than `ext4`/`btrfs` (lines 17–20).
  - `btrfs-progs` is installed only under
    `{{- if eq $rootfsfs "btrfs" }}` (lines 421–424).
  - A conditional `run` action writes `btrfs` into
    `/etc/initramfs-tools/modules` only for btrfs, placed immediately before
    the existing `Generate the initramfs for all installed kernels` action
    (lines 883–893, update-initramfs at 903).
  - Static only; debos Go-template rendering not executed.
- Grow script:
  - mode `755` (`-rwxr-xr-x`) on disk;
  - unit line `ExecStart=-/usr/sbin/quectel-pi-h1-grow-rootfs` points to the
    new script; `ExecStartPost=/usr/bin/touch /var/lib/.rootfs-grown` retained;
  - enabled symlink retained:
    `multi-user.target.wants/quectel-pi-h1-grow-rootfs.service -> ../quectel-pi-h1-grow-rootfs.service`;
  - PATH-shim branch test: `ext4` rc=0 calls
    `resize2fs /dev/disk/by-partlabel/system`; `btrfs` rc=0 calls
    `btrfs filesystem resize max /`; `xfs` rc=1 with
    `unsupported root fs 'xfs'`.
- `quectel_build/compile/build.sh`:
  - `buildenv` rc=0 prints `rootfs fs     = btrfs`;
  - `buildall` validates and exports `ROOTFS_FS` (tested in C).

Verdict: **PASS** (static; runtime effects listed below as unverified).

---

## Unverified items (explicit)

1. **Full debos build**: Go-template rendering, actual `btrfs-progs` install,
   writing `/etc/initramfs-tools/modules`, and initramfs generation containing
   btrfs support.
2. **On-board boot / first-boot grow**: initramfs mount, fstab behavior,
   `quectel-pi-h1-grow-rootfs.service`, `/var/lib/.rootfs-grown`, UFS stability.
3. **fakeroot btrfs ownership/setuid**: `mkfs.btrfs --rootdir` output ownership
   and setuid bits were not inspected (only ext4 `debugfs` showed root:root
   4755).
4. **`-n 4096` nodesize option**: not implemented/tested; current btrfs image
   uses default nodesize 16384.
5. **qdl real flash**: no `qdl` run; GPT/partition behavior on hardware not
   tested.
6. Additional unexecuted paths: `tools/update-rootfs.sh` btrfs guard and
   container forwarding, and `make-flash-image.sh` partial-image cleanup on a
   mid-build mkfs failure.

---

## Summary to lead

All requested A–E checks **PASS** on the measured items. Static syntax is clean,
ext4 fstab/mke2fs lines are byte-identical to HEAD, shared files add no board
names, `rawprogram0.xml` only changes the system line to 12 GiB values matching
`SYSTEM_GIB=12`, and original `out/quectel-pi-h1/` is untouched. The config
precedence matrix (default btrfs, config.env ext4, env override, illegal value
rc=1, missing config.env btrfs) passes. Official entry `build.sh` shows
`rootfs fs=btrfs` in `buildenv`, default `STAMPS_ONLY=1 buildall` exports
`rootfs_fs=btrfs`, and ext4/btrfs `rootfs-pkgs`/`images`/rootfs-stamp hashes
differ. Both real rootfs images built in temp OUT are exactly
`12,884,901,888` bytes: btrfs (`TYPE=btrfs`, `LABEL=system`, `btrfs check
--readonly` rc=0, `btrfs rw,noatime 0 0`) and ext4 (`TYPE=ext4`, `LABEL=system`,
`ext4 rw,errors=remount-ro 0 1`), both with generated `rawprogram0.xml` identical
to the board file. Recipe conditionals, grow script permissions/unit/symlink,
and branch behavior pass static checks. Still unverified: full debos, on-board
boot/first-boot grow, fakeroot btrfs ownership/setuid, `-n 4096`, and qdl real
flashing.
