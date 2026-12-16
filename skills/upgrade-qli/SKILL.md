---
name: upgrade-qli
description: >-
  Move this SDK from one Qualcomm Linux (LE/QLI) release to the next, e.g.
  2.1 to 2.2: update the pinned versions, find out whether the DTS and the
  out-of-tree drivers still fit the new kernel, rebuild the kernel and the
  vendor module deb, rebuild the image, flash and verify. Use when asked to
  "upgrade to QLI 2.2", "bump the kernel to 7.3", "move to the next LE
  release", or when a board must follow a newer Qualcomm Linux drop. Do NOT
  use for adding a board (see add-board) or for a one-off kernel patch
  (see build §5a).
metadata:
  version: "0.1"
---

# upgrade-qli: follow the Qualcomm Linux release train

This SDK reproduces one QLI release on one board. The kernel tag must match the
tag QLI built: the `.config`, the module ABI and the DTB all come from that same
drop. "Track the latest kernel" is therefore not an option — the kernel moves
when QLI moves, and this skill is that move.

## 0. What actually has to change

All upstream pins live in `versions.env`:

```bash
QCOM_DEB_IMAGES_COMMIT   # debos recipes (Debian side)
META_QCOM_TAG            # meta-qcom tag of the target release
KERNEL_TAG               # qualcomm-linux/kernel tag QLI built
KERNEL_SRCREV            # full sha of that tag
KVER                     # kernelrelease, i.e. uname -r on the board
KVER_PKG                 # linux-image-<KVER>,linux-headers-<KVER>
SNAPSHOT                 # Debian snapshot the QLI packages were published into
```

Nothing else hardcodes a version except two explanatory comments. If you find
yourself editing a second file, that is a bug in this layout.

## 1. Find the new values

```bash
# kernel tag + sha for the release being targeted
git ls-remote --tags https://github.com/qualcomm-linux/kernel.git | grep qcom-next-7

# meta-qcom tag
git ls-remote --tags https://github.com/qualcomm-linux/meta-qcom.git | grep qli-

# kver: read it out of the QLI apt package, do not guess
apt-cache madison linux-image-qcom-next        # after adding the QLI repo
# or: dpkg-deb -f <linux-image pkg>.deb Version
```

`SNAPSHOT` is the part people get wrong. It must be the snapshot the QLI 2.x
packages were published into; a stale snapshot resolves to packages from the
previous release and the build silently produces a mixed image.

## 2. Check the cheap failure modes first

```bash
# do the patches still apply at the new tag? ~2 minutes, no compiler
CLONE_ONLY=1 ./tools/build-kernel-deb.sh
```

If `0001-dsi-bind-...` fails to apply, the surrounding code moved. Edit the
patch by hand against the new tree (`out/kernel-build` after the clone) rather
than regenerating it blindly.

```bash
# did the board DTS baseline move under us?
git -C out/kernel-build diff <old-tag>..<new-tag> -- \
    arch/arm64/boot/dts/qcom/qcs6490-rb3gen2.dts | head -100
```

`boards/quectel-pi-h1/qcs6490-quectel-pi-h1.dts` includes that file, so any
rename or node restructure there breaks the board DTS. Fix it before building,
and compile it alone to check:

```bash
make -C le2.1/kernel ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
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
git -C out/kernel-build diff <old-tag>..<new-tag> -- \
    include/drm/drm_bridge.h include/drm/drm_panel.h include/drm/drm_connector.h \
    include/drm/drm_edid.h sound/soc.h | grep -E "^[+-].*(detect|get_modes|edid_read|drm_panel_init|dai_ops|void \*data)" | head -40
```

Any hit means a driver needs editing. That is the difference between a two-day
upgrade and a two-week one; decide before starting.

## 4. Rebuild in dependency order

```bash
# 4a. kernel: Image + all modules + DTBs + headers  (~2-2.5 h)
./tools/build-kernel-deb.sh

# the script asserts this itself; if it stops here, versions.env disagrees with
# what the QLI package actually reports
#   kernelrelease is '7.2.0+', expected '7.3.0-qcom-next-...'

# 4b. vendor modules against the new kernel  (minutes)
KVER=<new> ./tools/build-vendor-debs.sh

# 4c. image  (30-40 min)
./build-firmware.sh
```

The order matters: `build-vendor-debs.sh` compiles against `le2.1/kernel` and
needs the new `.config`/`Module.symvers` that step 4a produces.

## 5. Verify before trusting the flash

On the built artifacts:

```bash
# 1. the patched symbol is in the module, not the image (the 2026-12-16 bug)
aarch64-linux-gnu-nm out/kernel-build/vmlinux | grep -w dsi_bind    # empty
find out/kernel-deb -name msm.ko -exec aarch64-linux-gnu-nm {} \; | grep dsi_bind

# 2. vermagic matches what the board runs
modinfo out/kernel-deb/lib/modules/<kver>/kernel/drivers/gpu/drm/msm/msm.ko | grep vermagic

# 3. the rootfs carries the self-built kernel, not the QLI one
dpkg-deb -c out/local-repo/linux-image-*.deb | grep vmlinuz
```

On the board after flashing:

```bash
uname -r                              # must equal KVER in versions.env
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
| meta-qcom layer bump only, kernel tag unchanged | hours |

Note that this SDK's `.ko` files and the QLI package's `.ko` files must never be
mixed across releases: the whole point of step 4a is that every module is rebuilt
from the same tree as the image.
