#!/bin/bash
# Fetch every upstream dependency this SDK needs, pinned to the versions that
# were validated on 2026-12-14.
#
# The repo deliberately does NOT vendor these (they are hundreds of MB to
# several GB). Run this once after cloning; afterwards ./build-firmware.sh
# works offline.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

# ---- pinned versions (validated) ----
QCOM_DEB_IMAGES_COMMIT="d4db691b59e16c9da564ce9ee9d0744208c2256d"   # upstream main, 2026-12-10
META_QCOM_TAG="qli-2.1.1"                                          # LE/QLI 2.1 = b094cfc, 2026-10-01
KERNEL_TAG="qcom-next-7.2-20260826"                                # = meta-qcom LINUX_VERSION 7.2 SRCREV
KERNEL_SRCREV="d49c33864d06e9672dce57738be8851384578fcf"

# ---- 1. Debian side: qcom-deb-images (full clone; overlays/ is required) ----
if [ ! -d debian/qcom-deb-images/.git ]; then
  say "cloning qcom-deb-images @ $QCOM_DEB_IMAGES_COMMIT"
  mkdir -p debian
  git clone https://github.com/qualcomm-linux/qcom-deb-images.git debian/qcom-deb-images
  git -C debian/qcom-deb-images checkout --quiet "$QCOM_DEB_IMAGES_COMMIT"
else
  say "qcom-deb-images already present"
fi
[ -d debian/qcom-deb-images/debos-recipes/overlays ] \
  || die "qcom-deb-images is missing debos-recipes/overlays (a trimmed snapshot will not do, needs a full clone)"

# our recipe must live next to the upstream overlays (debos resolves
# overlay paths relative to the recipe directory)
cp -f debian/quectel-pi-h1/rootfs-quectel-pi-h1.yaml \
      debian/qcom-deb-images/debos-recipes/rootfs-quectel-pi-h1.yaml
cp -f debian/quectel-pi-h1/qualcomm-linux-debian-rootfs-variant.yaml \
      debian/qcom-deb-images/debos-recipes/qualcomm-linux-debian-rootfs-variant.yaml
say "recipe staged into debos-recipes/"

# ---- 2. LE/QLI 2.1: meta-qcom at the release tag ----
if [ ! -d le2.1/meta-qcom/.git ]; then
  say "cloning meta-qcom @ $META_QCOM_TAG"
  mkdir -p le2.1
  git clone --branch "$META_QCOM_TAG" --depth 50 \
      https://github.com/qualcomm-linux/meta-qcom.git le2.1/meta-qcom
else
  say "meta-qcom already present"
fi
grep -q 'LINUX_VERSION ?= "7.2"' le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next_git.bb \
  || die "meta-qcom LINUX_VERSION is not 7.2, the tag is wrong"

# ---- 3. Kernel source at the exact qcom-next tag (needed for DTS + modules) ----
if [ ! -d le2.1/kernel/.git ]; then
  say "cloning qualcomm-linux/kernel @ $KERNEL_TAG (about 2.1 GB)"
  git clone --branch "$KERNEL_TAG" --depth 1 \
      https://github.com/qualcomm-linux/kernel.git le2.1/kernel
else
  say "kernel already present"
fi
HAVE=$(git -C le2.1/kernel rev-parse HEAD)
[ "$HAVE" = "$KERNEL_SRCREV" ] \
  || say "WARNING: kernel HEAD $HAVE != expected $KERNEL_SRCREV"

# ---- 4. Board DTS (ours) + Makefile registration ----
# Board DTS belongs to the board: boards/<board>/, no separate firmware/ dir
cp -f boards/quectel-pi-h1/qcs6490-quectel-pi-h1.dts \
      le2.1/kernel/arch/arm64/boot/dts/qcom/qcs6490-quectel-pi-h1.dts
MK=le2.1/kernel/arch/arm64/boot/dts/qcom/Makefile
grep -q "qcs6490-quectel-pi-h1.dtb" "$MK" || \
  sed -i 's|^dtb-$(CONFIG_ARCH_QCOM)\t+= qcs6490-rb3gen2.dtb|dtb-$(CONFIG_ARCH_QCOM)\t+= qcs6490-rb3gen2.dtb\ndtb-$(CONFIG_ARCH_QCOM)\t+= qcs6490-quectel-pi-h1.dtb|' "$MK"
say "board DTS installed"

# ---- 5. Build containers ----
say "building debos container (debos-trixie:3)"
docker build -q -f tools/Dockerfile.debos -t debos-trixie:3 . >/dev/null
say "building cross-toolchain container (qcs6490-kmod:1)"
docker image inspect qcs6490-kmod:1 >/dev/null 2>&1 || \
  docker build -q -f tools/Dockerfile.kmod -t qcs6490-kmod:1 . >/dev/null
say "obtaining ESP fallback loader (bootaa64.efi)"
./tools/get-bootaa64.sh || say "WARNING: bootaa64.efi not obtained - see tools/get-bootaa64.sh for options"

# ---- 5. Agent skills (user-level, not part of this repo) ----
# The Qualcomm skill catalog is a separate upstream project and the deb-images
# skills live in the fetched tree above, so they are not committed here. This
# links whatever is now available into every agent's skills directory, which is
# what makes a fresh clone give the same set on another machine. Safe to
# re-run; failure must not break the firmware setup.
say "installing Qualcomm agent skills (pi/claude/codex/cursor)"
./tools/qcom-skills.sh install || say "WARNING: skill install failed - run ./tools/qcom-skills.sh install manually"

cat <<EOF

$(printf '\033[1;32m[+]\033[0m') setup complete

Next:
  ./build-firmware.sh                  # full build (gnome by default)
  VARIANT=console ./build-firmware.sh  # smaller/faster
  ./tools/build-kmods.sh yt6801        # out-of-tree vendor driver
  ./tools/make-flash-image.sh          # rootfs.tar -> flash images

Then follow skills/flash-SKILL.md to put it on the board.

Notes:
  * debian/qcom-deb-images and le2.1/kernel are NOT tracked by this repo
    (too large); this script recreates them at the validated commits.
  * The boot-chain fallback loader bootaa64.efi is intentionally not shipped;
    the board's own ESP copy is used (see skills/flash-SKILL.md).
  * Qualcomm agent skills were linked into ~/.agents/skills (and ~/.claude,
    ~/.codex, ~/.cursor). They are a separate upstream project, not files in
    this repo: ./tools/qcom-skills.sh update follows upstream, `status` shows
    state, `autoupdate on` does it daily.
EOF
