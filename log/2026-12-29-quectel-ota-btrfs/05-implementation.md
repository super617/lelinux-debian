# 05 — Implementation: file config mechanism + optional `ROOTFS_FS` (default btrfs)

- Date: 2026-12-31
- Scope: implements `log/2026-12-29-quectel-ota-btrfs/04-fs-selectable-design.md`
  with the user's override: default filesystem is **btrfs**, configured through a
  version-controlled repo-root `config.env`; official entry
  `quectel_build/compile/build.sh` must also default to btrfs.
- State: source edits and static/local verification only. **No debos full build,
  no flash, no commit.** Unverified items are listed explicitly below.

## 1. Files changed

| File | Change | Rollback |
|---|---|---|
| `config.env` (new) | `ROOTFS_FS="${ROOTFS_FS:-btrfs}"`; precedence env > file > built-in default (comments English, 2 lines) | delete file |
| `tools/lib.sh` | `sdk_init` sources `config.env` (if present) after `versions.env` and before `board.env`; resolves `ROOTFS_FS="${ROOTFS_FS:-btrfs}"`; `die`s on anything other than `ext4`/`btrfs`; exports it; header doc updated | `git checkout -- tools/lib.sh` |
| `build-firmware.sh` | banner prints `rootfs fs`; `rootfs_stamp_hash()` includes `rootfs_fs`; `images_hash()` includes `rootfs_fs`; debos gets `-t "rootfsfs:$ROOTFS_FS"`; stale reason text updated | `git checkout -- build-firmware.sh` |
| `debian/recipes/rootfs.yaml` | top-level `$rootfsfs` default `btrfs` + `fail` validation; conditional `btrfs-progs` package; conditional run action writing `btrfs` to `/etc/initramfs-tools/modules` immediately before the existing `update-initramfs -c -k all` action | `git checkout -- debian/recipes/rootfs.yaml` |
| `tools/make-flash-image.sh` | host tool prechecks for btrfs; passes `ROOTFS_FS` as `$5` into fakeroot shell; fstab root line branches (ext4 literal unchanged; btrfs `btrfs rw,noatime 0 0`); image generation branches (`mke2fs -d` unchanged vs `truncate` + `mkfs.btrfs -f -L system --rootdir`); btrfs image verified with `blkid` type/label and `btrfs check --readonly`; EXIT trap removes a failed image build | `git checkout -- tools/make-flash-image.sh` |
| `tools/update-rootfs.sh` | forwards `ROOTFS_FS` into the debos container (`docker run -e ROOTFS_FS`); when `ROOTFS_FS=btrfs`, fails fast if the tar lacks installed `btrfs-progs` or the btrfs line in `/etc/initramfs-tools/modules` (message says use `FORCE_ROOTFS=1`) | `git checkout -- tools/update-rootfs.sh` |
| `boards/quectel-pi-h1/rootfs/usr/sbin/quectel-pi-h1-grow-rootfs` (new, 0755) | runtime branch on root fstype: `ext4` -> `resize2fs /dev/disk/by-partlabel/system`, `btrfs` -> `btrfs filesystem resize max /`, else error exit 1 | delete file |
| `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service` | `ExecStart=-/usr/sbin/quectel-pi-h1-grow-rootfs` (marker `ConditionPathExists=!/var/lib/.rootfs-grown`, `ExecStartPost` touch, enabled symlink unchanged) | `git checkout -- <unit>` |
| `boards/quectel-pi-h1/board.env` | `VENDOR_VER` 20 -> 21 (working tree already carried 20 from an earlier uncommitted change; HEAD has 19). Do not reset to 19 when rolling back only this task | set back to 20 |
| `quectel_build/compile/build.sh` | `_q_rootfs_fs()` resolves env > `config.env` > `btrfs` in a subshell; `buildenv` prints `rootfs fs`; `buildall` validates/prints `rootfs_fs=$ROOTFS_FS` and exports it before calling `./build-firmware.sh`; generated `buildconfig.sh` still writes only `QUECTEL_*`, so it never overrides `ROOTFS_FS` | `git checkout -- quectel_build/compile/build.sh` |

No change made to `versions.env`, `tools/make-uki.sh`, `boards/quectel-pi-h1/flash/*`,
`tools/build-vendor-debs.sh`, or any unrelated dirty file in the working tree.

## 2. Design notes

- **config.env precedence:** `config.env` uses `ROOTFS_FS="${ROOTFS_FS:-btrfs}"`, so an
  exported environment variable wins. `sdk_init` appends the same `${ROOTFS_FS:-btrfs}`
  fallback so a missing `config.env` still defaults to btrfs. `board.env` does not
  define `ROOTFS_FS` (avoids a board-level value overriding the global config).
- **Recipe initramfs module:** implemented as a separate conditional `run` action just
  before the existing "Generate the initramfs" action, not inside it, so the
  `update-initramfs` diversion/removal sequence and generation timing are unchanged.
  Same content as design 04 §4.5 (`/etc/initramfs-tools/modules` gets `btrfs`).
- **ext4 compatibility:** the ext4 fstab root line is byte-identical to the previous
  line (verified against `git show HEAD:tools/make-flash-image.sh`), the ext4 image
  branch keeps the exact `mke2fs ... -d "$R" -E ...` command, and the grow script
  executes the same `resize2fs /dev/disk/by-partlabel/system`.
- **btrfs image generation:** uses `mkfs.btrfs -f -L system --rootdir "$R" "$IMG"`
  after truncating `$IMG` to `${SYSTEM_GIB}G`; host btrfs-progs is v5.16.2 and has
  `-r/--rootdir`, no `--subvol` (flat top-level root as designed).
- **build.sh entry path:** `buildall` resolves and exports `ROOTFS_FS` before spawning
  `./build-firmware.sh` in a subshell, so both env-only and `config.env` settings reach
  the pipeline; `buildconfig` never writes `ROOTFS_FS`.
- **update-rootfs guard:** protects against an incremental update on a rootfs.tar that
  was built for the other filesystem, because the incremental path cannot install new
  Debian base packages (`btrfs-progs`) and does not add the initramfs module line.

## 3. Verification executed (local/static; no debos, no flash)

1. **Shell syntax:** `bash -n` passed for `tools/lib.sh`, `build-firmware.sh`,
   `tools/make-flash-image.sh`, `tools/update-rootfs.sh`,
   `quectel_build/compile/build.sh`; `sh -n` passed for the grow script.
2. **Configuration matrix via `sdk_init` (real board):**
   - default (no env): `ROOTFS_FS=btrfs`;
   - `ROOTFS_FS=ext4` env: `ROOTFS_FS=ext4` (overrides `config.env` btrfs);
   - `ROOTFS_FS=xfs`: `[x] ROOTFS_FS must be ext4 or btrfs (got 'xfs')`, exit `rc=1`
     (fail-fast).
3. **Config.env absence/override sandbox** (temp SDK with symlinked `boards`/`le2.1`,
   no `config.env`): resolved `btrfs` from built-in fallback. With a temp `config.env`
   containing `${ROOTFS_FS:-ext4}`: resolved `ext4`; with `ROOTFS_FS=btrfs` env on top:
   resolved `btrfs`.
4. **Official entry `quectel_build/compile/build.sh`:**
   - `source quectel_build/compile/build.sh; buildconfig QSM565DWF v1.0 DEBIAN STD`
     -> `rc=0`; `buildenv` printed `rootfs fs = btrfs`.
   - `STAMPS_ONLY=1 buildall` -> `rc=0`; log line
     `buildall: board=quectel-pi-h1 variant=gnome rootfs_fs=btrfs stamps_only=1`;
     inner `build-firmware.sh` printed `rootfs fs= btrfs`, `rootfs-pkgs` hash
     `a00d8df2...` (stale) and `images` hash `582bdb80...` (stale), stage 5 reason
     `recipe/variant/apt mode/rootfs fs changed since the last full build`.
   - `ROOTFS_FS=ext4 STAMPS_ONLY=1 buildall` -> `rc=0`, `rootfs_fs=ext4`, different
     hashes (`efb137ba...`, `b6365b9d...`), confirming env override flows through the
     official entry and both stamps include the fs.
   - `ROOTFS_FS=xfs STAMPS_ONLY=1 buildall` -> `rc=1`, error
     `buildall: ROOTFS_FS must be ext4 or btrfs (got 'xfs')`.
   - Note: `quectel_build/config/buildconfig.sh` is generated runtime state and is
     gitignored; no tracked file besides `build.sh` changed.
5. **`make-flash-image.sh` synthetic end-to-end test** (temp OUT/WORK, tiny synthetic
   rootfs.tar + dummy UKI; not the real image):
   - `ROOTFS_FS=btrfs`: `rc=0`; fstab root line
     `/dev/disk/by-partlabel/system / btrfs rw,noatime 0 0`;
     `blkid -s TYPE` = `btrfs`, `blkid -s LABEL` = `system`; `btrfs check --readonly`
     passed; system-small.img size 8.0G.
   - `ROOTFS_FS=ext4`: `rc=0`; fstab root line byte-identical to the HEAD line
     (`ext4 rw,errors=remount-ro 0 1`); `blkid -s TYPE` = `ext4`, LABEL `system`.
   - Missing `mkfs.btrfs` on PATH with btrfs: `rc=1`, clear message
     `ROOTFS_FS=btrfs needs mkfs.btrfs (install btrfs-progs)` before any fakeroot work.
6. **Vendor deb built into a temp `OUT`:**
   `quectel-pi-h1-vendor_21+7.2.0-qcom-next-20260826-25quecpih1_arm64.deb` contains
   `./usr/sbin/quectel-pi-h1-grow-rootfs` as `-rwxr-xr-x root/root` and the
   `multi-user.target.wants/quectel-pi-h1-grow-rootfs.service` relative symlink
   (`-> ../quectel-pi-h1-grow-rootfs.service`); `dpkg-deb -c | grep -v ' root/root '`
   produced no output. The unit entry is `-rw-r--r-- root/root`.
7. **Grow script branch test with PATH shims** (fake `findmnt`/`resize2fs`/`btrfs`):
   - `ext4` -> calls `resize2fs /dev/disk/by-partlabel/system`, rc 0;
   - `btrfs` -> calls `btrfs filesystem resize max /`, rc 0;
   - `xfs` -> rc 1 with `unsupported root fs 'xfs'`.
8. **Static greps:**
   - `rootfs_fs` appears in `rootfs_stamp_hash` and `images_hash` and `-t rootfsfs:` is
     passed to debos (`build-firmware.sh` lines 125, 165, 349).
   - Recipe has conditional `btrfs-progs` (line 423) and conditional
     `/etc/initramfs-tools/modules` write (lines 890-891); recipe template blocks checked
     with `cat -A` for correct indentation and one-command-per-line shell content.
   - Added lines in shared files (`tools/*`, `build-firmware.sh`, `debian/recipes/rootfs.yaml`)
     contain no board name.

## 4. Not verified (must be checked by a real build / hardware run)

- **Full debos rootfs build not run:** Go-template rendering of the recipe, conditional
  `btrfs-progs` install, writing `/etc/initramfs-tools/modules`, and generation of an
  initramfs that includes `btrfs.ko`/tools are **unverified**. Verify with
  `FORCE_ROOTFS=1 ROOTFS_FS=btrfs OUT=out/quectel-pi-h1-btrfs ./build-firmware.sh quectel-pi-h1`
  and `lsinitramfs` on the produced initrd.
- **Incremental update path not run:** `tools/update-rootfs.sh` btrfs guard and
  `ROOTFS_FS` container forwarding were syntax/static checked only; no docker/root run.
- **fakeroot + `mkfs.btrfs --rootdir` ownership/setuid preservation on the real rootfs**
  is unverified (synthetic test had only root-owned/dummy files); verify on board with
  `stat -c '%U:%G %a' /usr/bin/sudo` (`root:root 4755`).
- **8 GiB btrfs image capacity with the real gnome rootfs** is unverified.
- **On-board boot/mount/fstab/grow behavior** (initramfs loading btrfs, `findmnt /`,
  grow service, `/var/lib/.rootfs-grown`, UFS stability) is unverified.
- **Error cleanup trap in `make-flash-image.sh`** (removing a partial image if
  `mkfs.btrfs` fails mid-build) was not exercised; only the host precheck fail-fast was
  tested.
- **Docs sync:** `skills/build/SKILL.md` was not edited (out of the assigned file set);
  adding the `ROOTFS_FS` knob and host `btrfs-progs` dependency there is a follow-up.
