# 06 — Independent verification of ROOTFS_FS implementation (verifyfs)

- Date: 2026-12-31
- Role: independent verifier (`verifyfs`); read-only except this file.
- Scope: verify the working-tree implementation of `ROOTFS_FS=ext4|btrfs`
  (default `btrfs`, repo-root `config.env`, official entry `quectel_build/compile/build.sh`).
- No source edited, no debos, no flash, no commit. Original `out/quectel-pi-h1/` untouched.
- **Headline finding:** the real-rootfs `ROOTFS_FS=btrfs` image builds and is valid
  btrfs with label `system`, **but `mkfs.btrfs --rootdir` grew the image from the truncated
  8 GiB to 12,604,932,096 bytes (11.74 GiB)**, which **exceeds the 8 GiB `system` partition**
  (`rawprogram0.xml size_in_KB="8388608.0"`). See item E.

Tools used: bash/read/write. Timestamp of run: 2026-12-31 ~09:50–09:57 CST.

---

## A. Static checks — PASS

Commands:

```bash
bash -n tools/lib.sh build-firmware.sh tools/make-flash-image.sh tools/update-rootfs.sh quectel_build/compile/build.sh
sh -n boards/quectel-pi-h1/rootfs/usr/sbin/quectel-pi-h1-grow-rootfs
git diff -U0 -- tools/lib.sh build-firmware.sh tools/make-flash-image.sh tools/update-rootfs.sh \
  debian/recipes/rootfs.yaml quectel_build/compile/build.sh | grep '^+' | grep -inE 'quectel-pi-h1|quectel_pi'
git show HEAD:tools/make-flash-image.sh | grep '^/dev/disk/by-partlabel/system'
grep '^/dev/disk/by-partlabel/system' /tmp/verifyfs-out-ext4/flash/rootfs/etc/fstab
git show HEAD:tools/make-flash-image.sh | sed -n '/^mke2fs -q -F -t ext4/,+1p'
```

Measured output:

- `bash -n` all 5 scripts: OK; `sh -n` grow script: OK.
- Board names in added lines of shared files (`tools/*`, `build-firmware.sh`,
  `debian/recipes/rootfs.yaml`, `quectel_build/compile/build.sh`): **NONE**.
  (Full-file grep finds board names only in pre-existing lines of
  `quectel_build/compile/build.sh` — the documented project->board mapping/help text;
  the new `_q_rootfs_fs` helper adds no board name.)
- ext4 fstab root line: byte-identical to `HEAD`:
  `/dev/disk/by-partlabel/system               /         ext4    rw,errors=remount-ro                                                 0      1`
  (`EXT4_LINE_IDENTICAL=YES`).
- ext4 `mke2fs` command: identical options to HEAD
  (`mke2fs -q -F -t ext4 -b 4096 -L system -d "$R" -E lazy_itable_init=1,lazy_journal_init=1 "$IMG"`;
  only indentation changed inside the `else` branch).
- Added comments: English and <=2 lines. (`config.env` 2 lines; `lib.sh` doc line added;
  `make-flash-image.sh` 1-line header update; recipe comments 1 line each; grow script 1 line.
  The `# <file> ...` / `# nofail ...` lines shown in diff are the pre-existing fstab heredoc
  content preserved in both branches.)

Verdict: **PASS**.

---

## B. Configuration priority matrix — PASS

Method: isolated temp SDK views (`/tmp/verifyfs-sdk/<case>/`) containing a copy of
`tools/lib.sh` plus symlinks to the repo `versions.env`, `boards`, `le2.1`; a temp copy of
`config.env` was placed per case. `sdk_init quectel-pi-h1` run in a subshell, printing
`$ROOTFS_FS`. Repo `config.env` md5 checked before/after.

| # | Case | Command/env | Result | Verdict |
|---|---|---|---|---|
| B1 | default repo `config.env` | no env override | `btrfs`, rc=0 | PASS |
| B2 | `config.env` says `ext4` (temp copy) | `ROOTFS_FS="${ROOTFS_FS:-ext4}"` | `ext4`, rc=0 | PASS |
| B3 | env overrides default config.env | `ROOTFS_FS=ext4` + repo config.env (btrfs default) | `ext4`, rc=0 | PASS |
| B4 | illegal value | `ROOTFS_FS=xfs` | stderr `[x] ROOTFS_FS must be ext4 or btrfs (got 'xfs')`, rc=1 | PASS |
| B5 | missing `config.env` | isolated SDK copy without config.env | `btrfs`, rc=0 | PASS |

Repo `config.env` md5 before/after: `c7badc7768412feb9453850ba5b988e6` == same (UNCHANGED).

Verdict: **PASS**.

---

## C. Stamp / hash includes `rootfs_fs` and differs — PASS

Commands:

```bash
ROOTFS_FS=ext4  STAMPS_ONLY=1 ./build-firmware.sh quectel-pi-h1
ROOTFS_FS=btrfs STAMPS_ONLY=1 ./build-firmware.sh quectel-pi-h1
```

Key measured output (both rc=0; banner shows `rootfs fs= ext4` / `btrfs`):

| Component | ext4 | btrfs |
|---|---|---|
| `rootfs-pkgs` | `efb137ba49e6e5964d1b954682e57905d83c0791c017c9139d20306266949246` | `a00d8df27d963fbdf0c08a8384917c50499c62fac1ea458efcd03cc1692eddcc` |
| `images` | `b6365b9d6cf3d4405e7f7311dad2542c962b222550bfbe1445aaa0e19c64b222` | `582bdb804c385d4c92e09645d7536ea9e7cb46b630de1b3cab442be3cf1412c7` |
| `rootfs stamp` computed | `a431ea48...` | `c456cb3b...` (recorded `4794e832...`) |
| stage 5 reason | `recipe/variant/apt mode/rootfs fs changed since the last full build` | same |

Rootfs and images hashes differ between the two filesystems; `rootfs_fs` appears in both
(the stage-5 reason text changed accordingly). `STAMPS_ONLY=1` prints only, no build.

Verdict: **PASS**.

---

## D. Official entry `quectel_build/compile/build.sh` defaults to btrfs — PASS

Reused existing generated config `quectel_build/config/buildconfig.sh`
(`QUECTEL_BOARD='quectel-pi-h1'`, DEBIAN, STD); did not re-run `buildconfig`.

Commands / measured output:

```text
$ bash -c 'source quectel_build/compile/build.sh; buildenv'
    ...
    rootfs fs     = btrfs
    out dir       = .../out/quectel-pi-h1
    rc=0

$ bash -c 'source quectel_build/compile/build.sh; STAMPS_ONLY=1 buildall'
    [INFO] buildall: board=quectel-pi-h1 variant=gnome rootfs_fs=btrfs stamps_only=1
    rootfs fs= btrfs
    rootfs-pkgs  a00d8df2... stale
    images       582bdb80... stale
    rc=0

$ bash -c 'source quectel_build/compile/build.sh; ROOTFS_FS=ext4 STAMPS_ONLY=1 buildall'
    [INFO] buildall: board=quectel-pi-h1 variant=gnome rootfs_fs=ext4 stamps_only=1
    rootfs fs= ext4
    rootfs-pkgs  efb137ba... stale
    images       b6365b9d... stale
    rc=0

$ bash -c 'source quectel_build/compile/build.sh; ROOTFS_FS=xfs STAMPS_ONLY=1 buildall'
    [ERROR] buildall: ROOTFS_FS must be ext4 or btrfs (got 'xfs')
    rc=1
```

`buildall` exports the resolved value into the subshell invoking
`./build-firmware.sh`; `buildenv` reports it. `git status` after tests shows no new
tracked modifications from the verification (no `buildconfig` regeneration).

Verdict: **PASS**.

---

## E. Real-rootfs image generation (2 images, temp OUT under /tmp) — MIXED

Setup: copied `out/quectel-pi-h1/rootfs.tar` (6.3 GiB, md5 recorded) and
`linux-quectel-pi-h1.efi` (+ firehose) into `/tmp/verifyfs-out-{btrfs,ext4}`, then:

```bash
ROOTFS_FS=btrfs OUT=/tmp/verifyfs-out-btrfs tools/make-flash-image.sh quectel-pi-h1
ROOTFS_FS=ext4  OUT=/tmp/verifyfs-out-ext4  tools/make-flash-image.sh quectel-pi-h1
```

### E1. ext4 — PASS

- rc=0; `debugfs` owner output: `/usr/bin/sudo` `Mode: 04755` `User: 0 Group: 0`
  (ext4 debugfs path works).
- `blkid -s TYPE -o value` → `ext4`
- `blkid -s LABEL -o value` → `system`
- temp rootfs `/etc/fstab` root line:
  `/dev/disk/by-partlabel/system               /         ext4    rw,errors=remount-ro                                                 0      1`
  (byte-identical to HEAD line)
- sizes: `system-small.img` = **8,589,934,592 bytes (8.00 GiB)** = `SYSTEM_GIB=8`;
  `efi.img` = 512 MiB.
- files: `flash/system-small.img`, `flash/efi.img`, `flash/rawprogram0.xml`, `flash/patch0.xml`.

### E2. btrfs — type/label/fstab PASS, **image size FAIL**

- rc=0; `mkfs.btrfs` v5.16.2 completed (`Making image is completed.`,
  `btrfs check --readonly` 7/7 steps OK).
- `blkid -s TYPE -o value` → `btrfs`
- `blkid -s LABEL -o value` → `system`
- temp rootfs `/etc/fstab` root line:
  `/dev/disk/by-partlabel/system               /         btrfs   rw,noatime                                                           0      0`
- **Image size:** `stat -c %s` = **12,604,932,096 bytes (11.74 GiB)**.
  Script did `truncate -s 8G` first, but `mkfs.btrfs -f -L system --rootdir "$R" "$IMG"`
  auto-grew the regular-file image to 11.74 GiB (FS bytes used 6.22 GiB, Data block group
  8.62 GiB single + Metadata 0.5 GiB DUP).
- Measured mismatch vs partition:

```text
partition bytes=8589934592 (rawprogram0.xml size_in_KB="8388608.0", num_partition_sectors=2097152)
btrfs bytes=12604932096 (11.74 GiB) fits=False
ext4  bytes=8589934592 (8.00 GiB) fits=True
```

  Consequence: `system-small.img` is 4,150,974,464 bytes larger than the 8 GiB `system`
  partition described by `rawprogram0.xml`. The implementation's synthetic test (tiny rootfs)
  reported 8.0 GiB and did not exercise this real-rootfs growth. **Not fixed by verifier.**

### E3. Original `out/quectel-pi-h1/` untouched — PASS

- `out/quectel-pi-h1/rootfs.tar` md5 before/after: `57f81c4a5eaad9a1187915650b5237d5` (same)
- `out/quectel-pi-h1/linux-quectel-pi-h1.efi` md5 before/after:
  `251c1c70c4c953950b5b4c3925de79d7` (same)
- `out/quectel-pi-h1/flash/system-small.img` mtime still `2026-12-31 07:30:45`,
  size 8,589,934,592; `out/.../flash/rootfs/etc/fstab` mtime `07:30:25` (untouched).
- All generated files live in `/tmp/verifyfs-out-{btrfs,ext4}/`.

Verdict: **FAIL on btrfs image size vs partition** (type/label/fstab all PASS);
ext4 PASS; original out untouched PASS.

---

## F. Recipe static inspection (`debian/recipes/rootfs.yaml`) — PASS

Static (no debos):

- Top: `{{- $rootfsfs := or .rootfsfs "btrfs" }}` default **btrfs**,
  with validation `fail (printf "rootfsfs must be ext4 or btrfs, got %q" $rootfsfs)`.
- Package list (lines 417-424): `dosfstools`, `e2fsprogs`, then
  `{{- if eq $rootfsfs "btrfs" }}` / `# btrfs tools...` / `- btrfs-progs` / `{{- end }}`
  / `- init`; indentation consistent with sibling list items (6 spaces before `-`).
- Initramfs: new conditional `- action: run` / `description: Ensure btrfs is in the initramfs
  module list` / `chroot: true` / `command: |` writing `btrfs` to
  `/etc/initramfs-tools/modules` only if not already present; placed immediately before
  the existing `Generate the initramfs for all installed kernels` action; template
  directives at column 0 as elsewhere.
- `build-firmware.sh` passes `-t "rootfsfs:$ROOTFS_FS"` matching the template variable name.

Verdict: **PASS** (static only; Go-template rendering by debos not executed).

---

## G. Grow service unit + script — PASS (with tracking/vendor-deb notes)

- `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service`:
  `ExecStart=-/usr/sbin/quectel-pi-h1-grow-rootfs` (points to new script);
  `ConditionPathExists=!/var/lib/.rootfs-grown` and
  `ExecStartPost=/usr/bin/touch /var/lib/.rootfs-grown` retained;
  `multi-user.target.wants/...` symlink still `../quectel-pi-h1-grow-rootfs.service`.
- `boards/quectel-pi-h1/rootfs/usr/sbin/quectel-pi-h1-grow-rootfs`:
  POSIX sh, `sh -n` OK, branches `ext4) resize2fs /dev/disk/by-partlabel/system`,
  `btrfs) btrfs filesystem resize max /`, else error exit 1; marker file handling
  remains in the unit.
- Permissions on disk: `-rwxr-xr-x` (0755).
- Notes:
  - New script is **untracked** (`git status` `?? .../quectel-pi-h1-grow-rootfs`), so
    `git ls-files --stage` is empty; git mode will only be recorded (expected 100755) on
    `git add`. Existing sibling `usr/sbin/quectel-wifi-country` is tracked as 100755.
  - Existing `out/quectel-pi-h1/local-repo/quectel-pi-h1-vendor_20+7.2.0-qcom-next-20260826-25quecpih1_arm64.deb`
    is version 20 and does **not** contain the new grow script; board.env now has
    `VENDOR_VER=21`. A rebuilt vendor deb (VENDOR_VER=21) was not produced/verified in this
    read-only run (05 reported a temp build; not re-run here).

Verdict: **PASS** on unit/script content and on-disk mode; git mode & fresh vendor deb
remain to be recorded when committing/building.

---

## Untested / unverified (explicit)

1. Full debos rootfs build: Go-template rendering, conditional `btrfs-progs` install,
   `/etc/initramfs-tools/modules` write, initramfs actually containing `btrfs.ko`/`fsck.btrfs`.
2. `tools/update-rootfs.sh` btrfs guard and `ROOTFS_FS` container forwarding (static only).
3. fakeroot + `mkfs.btrfs --rootdir` ownership/setuid preservation on the real rootfs
   (only ext4 `debugfs` owner output was observed; btrfs offline owner check not done).
4. 8 GiB btrfs capacity/partition fit — **actually measured FAIL** (11.74 GiB image vs
   8 GiB partition); fix/retest required (e.g. constrain image size / shrink option / metadata
   profile) before flashing.
5. On-board boot: initramfs loading btrfs, mount options `rw,noatime`, grow service execution,
   `/var/lib/.rootfs-grown`, UFS stability.
6. `make-flash-image.sh` EXIT-trap cleanup of partial image on mid-build failure (not exercised).
7. Docs sync (`skills/build/SKILL.md` knob/host dependency) not checked as part of this run.
8. Vendor deb VENDOR_VER=21 rebuild against `VENDOR_VER=21` not run here.

---

## Summary to lead

Static checks, config priority matrix (default/config/env/invalid/missing all correct),
stamp/`images` hashing, `quectel_build/compile/build.sh` default-to-btrfs path, ext4 literal
compatibility, recipe statics and grow unit/script all **PASS**. Two real caveats found:
(1) **btrfs `system-small.img` built from the actual `rootfs.tar` is 12,604,932,096 bytes
(11.74 GiB)** because `mkfs.btrfs --rootdir` grew the truncated 8 GiB file, exceeding the
8 GiB `system` partition (`rawprogram0.xml` = 8,388,608 KiB) — this is a blocking issue for
flashing and was not covered by the earlier synthetic test; btrfs type/label/fstab and
`btrfs check` themselves pass. (2) The new grow script is untracked (0755 on disk; git mode
not recorded yet) and `out/.../local-repo` still holds vendor deb v20 without it.
Original `out/quectel-pi-h1/` was verified unchanged (md5/mtime). Full debos/on-board/fakeroot
btrfs ownership remain unverified.
