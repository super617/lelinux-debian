---
name: upgrade-qli
description: >-
  Move this SDK from one Qualcomm Linux (LE/QLI) release to the next, e.g.
  2.1 to 2.2: bump META_QCOM_TAG, re-fetch the layers, find out whether the DTS
  and the out-of-tree drivers still fit the new kernel, rebuild the kernel and
  the image, flash and verify. Use when asked to "upgrade to QLI 2.2", "bump
  the kernel to 7.3", "move to the next LE release", "升级LE", "换个 QLI 版本",
  or when a board must follow a newer Qualcomm Linux drop. Do NOT use for adding
  a board (see add-board) or for a one-off kernel patch (see kernel-build).
metadata:
  version: "0.2"
---

# upgrade-qli: follow the Qualcomm Linux release train

This SDK reproduces one QLI release on one board. The kernel tag must match the
tag QLI built: the `.config`, the module ABI and the DTB all come from that same
drop. "Track the latest kernel" is therefore not an option — the kernel moves
when QLI moves, and this skill is that move.

## 0. What actually has to change

One line. `versions.env` holds the release, and the kernel is derived from it:

```bash
: "${META_QCOM_TAG:=qli-2.1.1}"        # <- the only pin an upgrade touches
: "${QCOM_DEB_IMAGES_COMMIT:=d4db691b…}"  # debos recipes (Debian side)
: "${DEBIAN_MODE:=rolling}"            # rolling | pinned, see rootfs-update
: "${SNAPSHOT:=20261001T000000Z}"      # only read when DEBIAN_MODE=pinned
```

`KERNEL_TAG`, `KERNEL_SRCREV`, `LINUX_VERSION`, `KVER` and `KDEBVER` are
**derived** from `le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next_git.bb`
by `tools/lib.sh:kernel_pins` (`kernel-build §1`). They are not in
`versions.env` and must not be typed anywhere: a stale hardcoded `KVER` is how
a build ends up with a kernel the board cannot load modules into.

## 1. Find the new values

```bash
# meta-qcom tag for the release being targeted: this is the whole upgrade
git ls-remote --tags https://github.com/qualcomm-linux/meta-qcom.git | grep qli-

# then check what that tag actually pins (kernel tag, sha, LINUX_VERSION)
./fetch-upstream.sh                 # follows META_QCOM_TAG on re-run
sed -n '1,30p' le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next_git.bb
```

`./fetch-upstream.sh` re-checks the meta-qcom tag out when it changed, so run it
immediately after editing `versions.env`. Do not patch `le2.1/meta-qcom` by hand
— it is a copy of an upstream tag.

`SNAPSHOT` only matters in pinned mode, and only then does it have to be the
snapshot the target release's packages were published into; a stale snapshot
silently produces a mixed image.

## 2. Check the cheap failure modes first

```bash
# do the patches still apply at the new tag? ~1 minute, no compiler
CLONE_ONLY=1 ./tools/build-kernel-deb.sh <board>
```

If a patch fails to apply, the surrounding code moved. Edit the patch by hand
against the new tree (`out/<board>/kernel/src` after the clone) rather than
regenerating it blindly.

```bash
# did the board DTS baseline move under us?
git -C out/<board>/kernel/src diff <old-tag>..<new-tag> -- \
    arch/arm64/boot/dts/qcom/qcs6490-rb3gen2.dts | head -100
```

`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts` includes that file, so any
rename or node restructure there breaks the board DTS. Fix it before building,
and compile it alone to check:

```bash
make -C out/<board>/kernel/src O=$PWD/out/<board>/kernel/obj \
     ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
     qcom/qcs6490-quectel-pi-h1.dtb
```

## 3. Check the expensive failure mode: driver API

The three display drivers were ported against one kernel's DRM/EDID/ASoC API:

| file | what broke last time (1.7 -> 7.2) |
|---|---|
| `lontium-lt9611uxc-quectel.c` | `drm_edid_read_custom`, `drm_edid_alloc`, `bridge->detect(connector)`, ELD removal, `snd_soc` `void *data` |
| `lontium-lt9611uxd.c` | same family |
| `panel-waveshare-dsi.c` | `drm_panel_init()` removed (assign `funcs`/`dev`/`type` directly) |

Diff the structures they touch between the old and new tag:

```bash
git -C out/<board>/kernel/src diff <old-tag>..<new-tag> -- \
    include/drm/drm_bridge.h include/drm/drm_panel.h include/drm/drm_connector.h \
    include/drm/drm_edid.h sound/soc.h | grep -E "^[+-].*(detect|get_modes|edid_read|drm_panel_init|dai_ops|void \*data)" | head -40
```

Any hit means a driver needs editing. That is the difference between a two-day
upgrade and a two-week one; decide before starting.

## 4. Rebuild in dependency order

```bash
# 4a. package revision: a patch, fragment or DTS change needs a new version,
#     otherwise apt keeps the installed kernel and uname -r does not move
$EDITOR boards/<board>/board.env        # BOARD_KERNEL_REV=...

# 4b. kernel: Image + all modules + DTBs + headers  (hours)
./tools/build-kernel-deb.sh <board>

# 4c. everything else: driver debs, vendor deb, rootfs, UKI, flash images
./build-firmware.sh <board>
```

The script asserts `make kernelrelease` against `$KVER` itself; if it stops
there, `versions.env` (via `META_QCOM_TAG`) disagrees with what the recipe
says, e.g.

```
kernelrelease '7.3.0-qcom-next-20261120' != KVER '7.2.0-qcom-next-20260826'
```

`build-firmware.sh` reuses the kernel debs when `$REPO` already holds them at
`$KDEBVER`; `FORCE_KERNEL=1` rebuilds anyway.

## 5. Verify before trusting the flash

On the built artifacts:

```bash
# 1. the release the board will report, and config fragments that did not survive
cat out/<board>/kernel/kernelrelease.txt      # must equal $KVER
wc -l out/<board>/kernel/dropped-fragments.txt # 0, otherwise a board option was lost
head -40 out/<board>/kernel/config-diff.txt    # QLI config (-) vs ours (+)

# 2. the patched symbol is in the module, not the image (the 2026-12-16 bug)
aarch64-linux-gnu-nm out/<board>/kernel/obj/vmlinux | grep -w dsi_bind    # empty
find out/<board>/kernel -name msm.ko -exec aarch64-linux-gnu-nm {} \; | grep dsi_bind

# 3. vermagic matches what the board runs
modinfo $(find out/<board>/kernel -name msm.ko) | grep vermagic

# 4. the rootfs carries the self-built kernel, not the QLI one
dpkg-deb -c out/<board>/local-repo/linux-image-*.deb | grep vmlinuz
```

On the board after flashing:

```bash
uname -r                              # must equal $KVER (kernel-build §1)
dmesg | grep -iE "disagrees about version|version magic"   # must be empty
ls /sys/class/drm/                    # card0-HDMI-A-1 (or the DSI connector)
ip link                               # YT6801 present
```

## 6. Write down what changed

`log/<date>-qli-<release>/README.txt`: old and new pins, which patches needed
rework, which driver APIs moved, what was verified on hardware and what was not.
The next upgrade starts by reading that file, not by re-deriving it.

## Cost reference

| situation | effort |
|---|---|
| kernel patch releases, driver API untouched | 1-2 days (mostly build + flash + verify) |
| driver API moved (DRM/EDID/ASoC) | 1-2 weeks (port the three display drivers again) |
| meta-qcom tag bump only, kernel tag unchanged | hours |

Note that this SDK's `.ko` files and the QLI package's `.ko` files must never be
mixed across releases: the whole point of step 4b is that every module is
rebuilt from the same tree as the image. The QLI prebuilt kernel is never
installed (`kernel-build §6`).
