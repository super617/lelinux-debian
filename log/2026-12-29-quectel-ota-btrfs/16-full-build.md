# 16 — Full build attempt (official entry): FAIL at stage 3/7 vendor deb

- Date: 2026-12-31
- Role: teammate `fullbuild` (task #18), build + artifact verification only.
  No source edits, no commit, no flash, no retry after failure.
- Verdict: **FAIL** — build stopped at stage 3/7 (`build-vendor-debs.sh`) because
  the prebuilt `camx-camera` deb pins the old kernel revision `25quecpih1`
  while the kernel is now `26quecpih1`.
- Stop rule applied: failed build → keep key log segment, report, do not change
  code, do not retry.

## 1. btrfs built-in dependency check (PASS, read-only)

Sources: `out/quectel-pi-h1/kernel/obj/.config` and
`out/quectel-pi-h1/kernel/src/fs/btrfs/Kconfig` (`config BTRFS_FS` select list).

Command:

```sh
C=out/quectel-pi-h1/kernel/obj/.config
for k in BTRFS_FS BTRFS_FS_POSIX_ACL PAGE_SIZE_LESS_THAN_256KB \
  BLK_CGROUP_PUNT_BIO CRC32 CRYPTO_LIB_BLAKE2B CRYPTO_LIB_SHA256 \
  ZLIB_INFLATE ZLIB_DEFLATE LZO_COMPRESS LZO_DECOMPRESS \
  ZSTD_COMPRESS ZSTD_DECOMPRESS FS_IOMAP RAID6_PQ XOR_BLOCKS XXHASH \
  FS_POSIX_ACL CRYPTO_ZSTD; do
  printf '%-32s ' "$k"
  grep -E "^(# )?CONFIG_${k}(=| is not set)" "$C" || echo '(absent)'
done
```

Output:

| Symbol | Value | Source |
|---|---|---|
| `BTRFS_FS` | `=y` | board.config override (log: "redefined by ... board.config") |
| `BTRFS_FS_POSIX_ACL` | `=y` | upstream fragment |
| `PAGE_SIZE_LESS_THAN_256KB` | `=y` | `depends on` |
| `BLK_CGROUP_PUNT_BIO` | `=y` | Kconfig select |
| `CRC32` | `=y` | Kconfig select |
| `CRYPTO_LIB_BLAKE2B` | `=y` | Kconfig select |
| `CRYPTO_LIB_SHA256` | `=y` | Kconfig select |
| `ZLIB_INFLATE` | `=y` | Kconfig select |
| `ZLIB_DEFLATE` | `=y` | Kconfig select |
| `LZO_COMPRESS` | `=y` | Kconfig select |
| `LZO_DECOMPRESS` | `=y` | Kconfig select |
| `ZSTD_COMPRESS` | `=y` | Kconfig select |
| `ZSTD_DECOMPRESS` | `=y` | Kconfig select |
| `FS_IOMAP` | `=y` | Kconfig select |
| `RAID6_PQ` | `=y` | Kconfig select |
| `XOR_BLOCKS` | `=y` | Kconfig select |
| `XXHASH` | `=y` | Kconfig select |
| `FS_POSIX_ACL` | `=y` | selected by BTRFS_FS_POSIX_ACL |
| `CRYPTO_ZSTD` | `=m` | **not** a btrfs dependency (btrfs uses `ZSTD_COMPRESS/DECOMPRESS=y`) |

All btrfs select/depends symbols are `=y`; none is `=m`. Gate passed.

## 2. Build command and result

Official entry, from repo root, background process with full log:

```sh
cd /home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK
setsid bash -c '. quectel_build/compile/build.sh; buildall' \
  > /tmp/fullbuild.log 2>&1 &
```

Environment: defaults (`VARIANT=gnome`, `ROOTFS_FS=btrfs` from `config.env`,
`DEBIAN_MODE=rolling`), no `FORCE_KERNEL`, no manual `build-firmware.sh`.
Existing `quectel_build/config/buildconfig.sh` used as-is
(`QSM565DWF v1.0`, `DEBIAN`, `STD`, board `quectel-pi-h1`).

- Start: `2026-12-31T12:30:43Z` (20:30:43 +0800)
- End: `20:33:13 +0800` (`/tmp/fullbuild.log` mtime)
- Elapsed: ~2 min 30 s
- Result: **FAIL**, `BUILD_RC=1`
- Residual build processes after exit: none
  (`ps ... | grep -E 'build-firmware\.sh|build-kernel-deb|build-vendor-debs|build-kmods|mmdebstrap|debos'`
  produced no output).

Pre-build stamp report (`STAMPS_ONLY=1 buildall`):

```
kernel             17b0671d... stale
kmod-goodix        aea54403... fresh
kmod-hdmi-codec-alias ce71494b... fresh
kmod-qcacld        fc1684bf... fresh
kmod-yt6801        de752d46... fresh
vendor             24582f00... stale
source-debs        7c104c53... fresh
rootfs-pkgs        c470a780... stale
images             2fa92f58... stale

rootfs stamp: computed=c456cb3b... recorded=4794e832...
stage 5: full debos run (recipe/variant/apt mode/rootfs fs changed since the last full build)
```

### What completed before the failure

- Stage 1/7 kernel deb: rebuilt (stamp was stale after the rev 26 bootstrap
  build); config merge log shows `CONFIG_BTRFS_FS` redefined by
  `boards/quectel-pi-h1/kernel/board.config`, `kernelrelease:
  7.2.0-qcom-next-20260826`, published
  `linux-image-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-26quecpih1_arm64.deb`
  and matching headers deb into `out/quectel-pi-h1/local-repo/` (20:32).
- Stage 2/7 out-of-tree kmods: all four rebuilt and published at rev 26
  (`kmod-goodix-ts`, `kmod-hdmi-codec-alias`, `kmod-wlan`, `kmod-yt6801`,
  20:32–20:33).
- Stage 3/7 vendor deb: failed before producing a new package (see §3).
- Stages 4–7 (repo index finalization, rootfs debos, UKI, flash images): not
  reached.

## 3. Failure log excerpt

```
[+] 3/7 vendor deb (quectel-pi-h1-vendor 22)
[+]      building (inputs changed or the deb is missing)
[x] prebuilt deb boards/quectel-pi-h1/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-25quecpih1_arm64.deb pins 'linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-25quecpih1)'; expected exactly 'linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-26quecpih1)'
[ERROR] buildall: build-firmware.sh failed (rc=1)
BUILD_RC=1
```

Root cause evidence:

```
$ dpkg-deb -f boards/quectel-pi-h1/debs/camx-camera_*.deb Package Version Depends
Package: camx-camera
Version: 1.7.0+1.0.13+7.2.0-qcom-next-20260826-25quecpih1
Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-25quecpih1), libc6, libgcc-s1, libstdc++6, libglib2.0-0t64, libxml2, libcamera0.4

$ ls boards/quectel-pi-h1/debs/
camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-25quecpih1_arm64.deb
README.md
```

`PREBUILT_DEBS_REQUIRE_KERNEL=yes` in `board.env` makes `build-vendor-debs.sh`
reject the `25quecpih1` pin once `BOARD_KERNEL_REV` is `26quecpih1`. Lead has a
fallback fix for the camx prebuilt and will re-dispatch the build; this task
did not modify anything.

## 4. Artifact verification (not reached / stale)

Because the build aborted at stage 3/7, stages 5–7 did not run. All pipeline
artifacts are still the pre-build state (no new rootfs/UKI/flash images):

```
2026-12-31 07:30:10 6704332800  out/quectel-pi-h1/rootfs.tar   (old: rev 25 kernel, no Stage 2, no btrfs-progs)
2026-12-31 07:30:15 33043968    out/quectel-pi-h1/linux-quectel-pi-h1.efi
2026-12-31 07:30:45 8589934592  out/quectel-pi-h1/flash/system-small.img  (8 GiB, old)
2026-12-31 07:30:45 536870912   out/quectel-pi-h1/flash/efi.img
2026-12-29 19:26:44 rootfs.stamp (old)
```

`out/quectel-pi-h1/local-repo/` now holds rev 26 kernel + rev 26 kmod debs, but
the vendor deb is still the old
`quectel-pi-h1-vendor_20+7.2.0-qcom-next-20260826-25quecpih1_arm64.deb` and the
prebuilt `camx-camera` deb is still `25quecpih1`. No rev 22 vendor deb exists.

Per-item checks that were planned but are **NOT VERIFIED** in this run:

| Check | Status |
|---|---|
| rootfs.tar contains Stage 2 files + btrfs modules line + btrfs-progs + 26 kernel | NOT RUN (stale rootfs.tar) |
| initrd has ota-initramfs selector/config, modules.builtin btrfs, no btrfs.ko | NOT RUN |
| flash/system-small.img 12 GiB btrfs LABEL=system, fstab btrfs line, rawprogram0.xml | NOT RUN (old 8 GiB ext4-state image) |
| UKI regenerated | NOT RUN |
| vendor deb rev 22 root/root, Stage 2 files, relative symlinks | NOT RUN (not built) |
| kernel deb rev 26 without btrfs.ko in rootfs `/lib/modules` | partial: deb exists in local-repo at 26 (from stage 1), rootfs not rebuilt |
| btrfs Kconfig select deps all `=y` | PASS (§1) |

## 5. Unverified / not done

- Full debos rootfs, initramfs, UKI, 12 GiB btrfs system image: not built in
  this attempt (blocked by camx prebuilt kernel pin).
- On-board flash, boot, first-boot `ota_run init`, subvolume rollback: not
  tested (outside this task; no flash authorized/performed).
- No source files were modified by this task; `git status` tracked-file changes
  are pre-existing plus the new report file. No commit made.
