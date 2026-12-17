---
name: kernel-build
description: >-
  Build the kernel this SDK ships from the meta-qcom pinned source and publish
  it as linux-image / linux-headers debs. Covers where the pins come from
  (tools/lib.sh:kernel_pins reads linux-qcom-next_git.bb), the config merge
  order, local patches (KERNEL_PATCH_DIRS, KERNEL_FILES, KERNEL_DTS, config
  fragments, BOARD_KERNEL_REV), the CLONE_ONLY / CONFIG_ONLY / FORCE_KERNEL
  switches and the out/<board>/kernel artifacts. Use when asked to "build the
  kernel", "rebuild the kernel deb", "我的补丁没生效", "编内核", or "which kernel
  version does this release use". Not for the rootfs or image assembly (see
  build) and not for out-of-tree drivers (see kmod-integrate).
---

# kernel-build: the kernel is ours, built from the meta-qcom pin

This SDK does not install the QLI prebuilt kernel. It builds
`qualcomm-linux/kernel` at the tag `meta-qcom` pins, applies local patches and
publishes the result as debs, so a change reaches the board through `msm.ko` as
well as through `Image`. Scope here is the kernel only; the rootfs, UKI and
flash images are `build`, out-of-tree drivers are `kmod-integrate`.

---

## 1. Deciding fact — the pin is derived, never typed

`tools/lib.sh:kernel_pins` reads one file,
`le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next_git.bb` at
`META_QCOM_TAG`, and derives everything:

| Variable | Source in that recipe | Example (LE 2.1) |
|---|---|---|
| `KERNEL_TAG` | `# tag: qcom-next-<ver>-<date>` | `qcom-next-7.2-20260826` |
| `KERNEL_SRCREV` | `SRCREV ?= "<40 hex>"` | `d49c33864d06e9672dce57738be8851384578fcf` |
| `LINUX_VERSION` | `LINUX_VERSION ?= "<x.y>"` | `7.2` |
| `KERNEL_LOCALVERSION` | `-qcom-next-${KERNEL_TAG##*-}` | `-qcom-next-20260826` |
| `KVER` | `${LINUX_VERSION}.0${KERNEL_LOCALVERSION}` | `7.2.0-qcom-next-20260826` |
| `KDEBVER` | `${KVER}-${BOARD_KERNEL_REV}` | `7.2.0-qcom-next-20260826-5quecpih1` |

Consequences:

- A QLI bump is **one line** in `versions.env` (`META_QCOM_TAG`), see
  `upgrade-qli`. Never type a kernel version into a script.
- `KVER` is what the board reports as `uname -r`, and it is what every module
  vermagic must match byte for byte.
- `KDEBVER` is the only Debian revision in play. `build-firmware.sh` skips the
  kernel build when `$REPO` already holds both debs at that exact version.

## 2. Config merge order

`tools/build-kernel-deb.sh` reproduces what `qcom-deb-images`
`scripts/build-linux-deb.py` does for `qcom-next`, then adds the board on top.
Fragments are merged in this order with `scripts/kconfig/merge_config.sh -m -r`:

1. `make ARCH=arm64 defconfig`
2. `arch/arm64/configs/prune.config`
3. `arch/arm64/configs/qcom.config`
4. `debian/qcom-deb-images/kernel-configs/*.config` (sorted)
5. `le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next/configs/*.cfg` (sorted)
6. `$KERNEL_CONFIG_FRAGMENTS` from `boards/<board>/board.env`
7. `# CONFIG_LOCALVERSION_AUTO is not set` — arm64 defconfig leaves it on, which
   turns the release into `7.2.0-g<sha>-dirty` instead of `$KVER`

then `olddefconfig` and `syncconfig` (the second one is not redundant:
`olddefconfig` rewrites `.config` without resyncing `auto.conf`, which is what
`kernelrelease` reads).

Fragment survival is not left to trust: every `=y`/`=m` line of every fragment
is re-checked against the merged `.config` and the survivors are reported in
`$OUT/kernel/dropped-fragments.txt`. A non-empty file means a board option
lost against `defconfig` — read it before building. `CONFIG_*` lines set to
`n`/`= ` are not checked (they are not claims).

## 3. What "local patches" means here

Everything board- or patch-specific is declared in `boards/<board>/board.env`
and applied to a **clean** clone on every run (`git reset --hard` +
`git clean -fdxq`), so the tree is a pure function of the pin plus these inputs:

| Variable | Meaning | Applied as |
|---|---|---|
| `KERNEL_FILES` | `<repo file>:<path in tree>`, one per line | copied before patches |
| `KERNEL_PATCH_DIRS` | patch directories, applied in order, files sorted | `git apply`, dies on failure |
| `KERNEL_DTS` | board `.dts` files | copied to `arch/arm64/boot/dts/qcom/` + `dtb-$(CONFIG_ARCH_QCOM) += <name>.dtb` appended once |
| `KERNEL_CONFIG_FRAGMENTS` | config fragments | step 6 above |
| `BOARD_KERNEL_REV` | Debian revision of the package | `KDEBVER = $KVER-$BOARD_KERNEL_REV` |

In-tree driver sources (the LT9611UXD bridge, the waveshare panel) live in
`boards/<board>/kernel/drivers/` and reach the kernel tree through
`KERNEL_FILES`, so there is exactly one copy per driver. Only real diffs against
the upstream tag belong in `boards/<board>/kernel/patches/`.

**`BOARD_KERNEL_REV` is bumped only in the commit that lands a patch, a
`KERNEL_FILES` entry, a fragment or a DTS change.** `build-firmware.sh` stage 1
hashes those inputs and rebuilds on any change, and stage 5 reinstalls the local
repo's exact version into the rootfs, so a local iteration reaches the image
without a bump. The exception is a running board: apt will not replace an equal
version, so a same-version deb needs `dpkg -i` or a reflash.

## 4. Switches

```bash
tools/build-kernel-deb.sh <board>

CLONE_ONLY=1  tools/build-kernel-deb.sh <board>   # clone + files + patches + DTBs, stop
CONFIG_ONLY=1 tools/build-kernel-deb.sh <board>   # ... + config merge + release check, stop
FORCE_KERNEL=1 ./build-firmware.sh <board>        # rebuild even if the debs exist
JOBS=n        tools/build-kernel-deb.sh <board>   # parallelism (default nproc)
```

`CLONE_ONLY=1` costs about a minute and answers the only question that matters
when the pin moves: do the patches still apply. `CONFIG_ONLY=1` adds the
config merge and the `kernelrelease` equality check. Neither compiles a kernel,
so both are safe to run while another build is in flight.

The build itself runs inside `$KMOD_IMAGE` (`qcs6490-kmod:4`) as the calling
uid: QLI built the board kernel with Debian trixie gcc 14.2 and a host gcc 11
fails on `-fmin-function-alignment=8`.

## 5. Artifacts

```
out/<board>/kernel/src/                  clean clone of $KERNEL_TAG (gitignored)
out/<board>/kernel/obj/                  make O= objects, kept for incremental builds
out/<board>/kernel/*.deb                 bindeb-pkg output
out/<board>/kernel/kernelrelease.txt     `make -s kernelrelease`, must equal $KVER
out/<board>/kernel/dropped-fragments.txt fragment options that did not survive
out/<board>/kernel/config-diff.txt       scripts/diffconfig of QLI vs ours
out/<board>/local-repo/linux-image-<kver>_<kdebver>_arm64.deb
out/<board>/local-repo/linux-headers-<kver>_<kdebver>_arm64.deb
```

`linux-libc-dev` is **not** published: the Debian one is what the rootfs should
build against, and a second copy in the local repo only creates a version fight.
`repo_put` also drops older revisions of the same package name, so the repo
never accumulates kernels.

## 6. Why the QLI kernel is never installed

The image contains `/etc/apt/preferences.d/local-kernel.pref`, written by
`debian/recipes/rootfs.yaml`:

```
Package: linux-image-* linux-headers-* linux-libc-dev
Pin: release o=Qualcomm
Pin-Priority: -1
```

`Pin-Priority: -1` means "never a candidate", so the QLI repository can neither
supply nor upgrade a kernel even if a newer one appears there. The kernel comes
from the local repo, which `build-firmware.sh` bind-mounts for the rootfs
build only. The file stays in the image, which is why a `apt upgrade` on the
board cannot move the kernel either — see `rootfs-update`.

## 7. Sanity check printed by the script

```
  board DTB qcom/qcs6490-quectel-pi-h1.dtb                1 hit(s)
  msm.ko vermagic                              7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64
  msm.ko dsi_bind symbols                                 1
```

| Line | Expected | Meaning when wrong |
|---|---|---|
| board DTB | ≥ 1 hit | the DTB is not in the image deb, so the UKI cannot embed it |
| `msm.ko` vermagic | starts with `$KVER ` | `LOCALVERSION` did not reach make |
| `dsi_bind` | ≥ 1 | the patch is in `Image` but not in the module — the kernel is patched, the driver is not |

## 8. Acceptance criteria

| Check | Command | Expected |
|---|---|---|
| release | `cat out/<board>/kernel/kernelrelease.txt` | `7.2.0-qcom-next-20260826` |
| fragments | `cat out/<board>/kernel/dropped-fragments.txt` | only `=y` lines a later fragment set to `=m` (qcom.config vs kernel-configs); anything else is a real loss |
| repo | `grep -A2 '^Package: linux-image-' out/<board>/local-repo/Packages` | image + headers at `$KDEBVER` |
| no libc-dev | `ls out/<board>/local-repo/linux-libc-dev*` | no such file |
| after flashing | `uname -r` on the board | equals `$KVER` |

## 9. Verified on hardware (2026-12-16)

Full build, rootfs and boot on a Quectel Pi H1 passed; evidence and open
items in `log/2026-12-16-board-refactor/README.txt`. Measured: cold build
~30 min, incremental + packaging ~7 min (most of it the `-dbg` deb).

## 10. Pitfalls hit in the first full build

| Symptom | Cause | Fix |
|---|---|---|
| `dpkg-checkbuilddeps: unmet build dependencies: libssl-dev` | cross bindeb-pkg needs the target-arch lib | `libssl-dev:arm64` in `tools/Dockerfile.kmod` |
| headers deb: `scripts/sorttable.c: sys/types.h: No such file` | headers package rebuilds `scripts/` for arm64 | `libc6-dev:arm64` |
| Dockerfile fix has no effect | `kmod_image` only builds a missing tag | bump the tag in `tools/lib.sh` (now `qcs6490-kmod:4`) |
| debs vanish after the build | bindeb-pkg writes to `$OBJ/..`; a container-only mount loses them | mount `$OUT/kernel` at its real path |
| `lcd_panel_info.h: No such file` in a panel driver | header only copied next to the bridge driver | one `KERNEL_FILES` entry per directory that includes it |
| `WARNING kernel/sched/idle.c:269 do_idle` once on CPU5 | not investigated; non-fatal | open item |
