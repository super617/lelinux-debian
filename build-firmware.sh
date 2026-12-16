#!/bin/bash
# Build Debian 13 firmware for QCS6490 (Quectel Pi H1), using the LE/QLI 2.1
# kernel (= 7.2 qcom-next).
#
# Artifacts (default out/):
#   rootfs.tar                  Debian 13 rootfs
#   linux-quectel-pi-h1.efi     UKI (kept only if the AArch64 check passes)
#   dtbs.tar.gz                 kernel DTB bundle (unused here; UEFI loads the
#                               Quectel DTB from the dtb_a partition)
#
# Key facts (measured 2026-12-14, do not rediscover):
#   1. The QLI 2.1 kernel is 7.2, but the apt metapackage linux-image-qcom-next
#      rolls forward to 7.3/7.4. Pin the concrete package name or you get the
#      wrong kernel.
#   2. The UKI PE stub must be the arm64 linuxaa64.efi.stub. The container is
#      amd64 and ukify defaults to the x64 stub; the resulting UKI resets the
#      board on load.
#   3. This board does not use the kernel DTS: UEFI loads the Quectel DTB from
#      dtb_a, so the UKI has no .dtb section. The DTS port (tools/port-dts.sh)
#      therefore does not affect whether this script runs.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

# LE/QLI alignment: every pin lives in versions.env
[ -f versions.env ] || { echo "missing versions.env" >&2; exit 1; }
# shellcheck source=versions.env
. ./versions.env
SNAP="${SNAPSHOT}"
KVER_PKG="${KVER_PKG}"
VARIANT="${VARIANT:-gnome}"
OUT="${OUT:-$HERE/out}"
export IMAGE="${IMAGE:-debos-trixie:3}"
# USE_NATIVE=1 uses host tools throughout (debos/ukify/cross symlinks) and skips
# the container. It needs a Debian 13-class host, see README "Docker or native?".
export USE_NATIVE="${USE_NATIVE:-0}"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

mkdir -p "$OUT"

# The recipe must live under debos-recipes/ (debos resolves overlay paths
# relative to the recipe directory), and that copy comes from fetch-upstream.sh.
# Re-stage it before every build, otherwise edits to this repo's recipe are
# ignored and the stale copy is used -- measured (the log still showed the old
# description).
if [ -d debian/qcom-deb-images/debos-recipes ]; then
  cp -f debian/quectel-pi-h1/rootfs-quectel-pi-h1.yaml \
        debian/qcom-deb-images/debos-recipes/rootfs-quectel-pi-h1.yaml
  cp -f debian/quectel-pi-h1/qualcomm-linux-debian-rootfs-variant.yaml \
        debian/qcom-deb-images/debos-recipes/qualcomm-linux-debian-rootfs-variant.yaml
else
  die "missing debian/qcom-deb-images/debos-recipes (run ./fetch-upstream.sh first)"
fi

say "LE/QLI 2.1 alignment"
echo "    snapshot = $SNAP"
echo "    kernel   = $KVER_PKG"
echo "    variant  = $VARIANT"
echo "    image    = $IMAGE$([ "$USE_NATIVE" = "1" ] && echo '  (native, no container)')"
echo "    out      = $OUT"

# ---- 1/4 rootfs ----
say "1/4 building the Debian rootfs (pinning the QLI 2.1 7.2 kernel)"
# The recipe must live under debos-recipes/: debos resolves overlay paths
# relative to the recipe directory and overlays/dtb-loader lives in the upstream
# repo. A misplaced recipe fails at the overlay stage with "lstat no such file".
# Board vendor resources (in-tree drivers + chip firmware) are packed as a deb
# and installed from the recipe's local apt repo. Manifests:
# boards/<board>/kmods.conf (drivers) and gpu-drm/files/*-firmware/*.bin
# (firmware). The deb is installed during debos' rootfs stage, so file
# ownership, depmod and modules-load are all owned by the package manager.
KVER="${KVER_PKG%%,*}"; KVER="${KVER#linux-image-}"
KVER="$KVER" ./tools/build-vendor-debs.sh
if [ "${USE_NATIVE:-0}" = "1" ]; then
  APTLOCALREPO="$(cd "$OUT/local-repo" && pwd)"
else
  APTLOCALREPO="/recipes/$(realpath --relative-to="$HERE" "$OUT/local-repo")"
fi

ART="$OUT" ./tools/run-debos.sh \
  -t "snapshot:$SNAP" -t "suite:trixie" -t "variant:$VARIANT" \
  -t "kernelpackages:$KVER_PKG" \
  -t "aptlocalrepo:$APTLOCALREPO" \
  debian/qcom-deb-images/debos-recipes/rootfs-quectel-pi-h1.yaml

# ---- 2/4 extract boot/ ----
say "2/4 extracting boot/ for the UKI"
rm -rf "$OUT/rootfs-x"
mkdir -p "$OUT/rootfs-x"
tar -xf "$OUT/rootfs.tar" -C "$OUT/rootfs-x" ./boot ./usr/lib/os-release

# ---- 3/4 UKI (with the arm64 architecture check) ----
say "3/4 building the UKI (arm64 stub + embedded DTB)"
./debian/quectel-pi-h1/make-uki.sh "$OUT/rootfs-x" "$OUT"

# ---- 4/4 assemble qdl-flashable firmware ----
say "4/4 assembling flash assets (efi.img + system.img + rawprogram0.xml)"
ROOTFS_TAR="$OUT/rootfs.tar" UKI="$OUT/linux-quectel-pi-h1.efi" WORK="$OUT/flash" \
  USE_NATIVE="$USE_NATIVE" ./tools/make-flash-image.sh

say "all done"
ls -lh "$OUT/rootfs.tar" "$OUT/linux-quectel-pi-h1.efi" "$OUT/flash/efi.img" "$OUT/flash/system-small.img"
echo
echo "flash (hold USB_BOOT while powering on to enter 9008, lsusb | grep 05c6:9008):"
echo "  cd $OUT/flash"
echo "  qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml"
echo
echo "  first boot: run gnome-initial-setup on HDMI to create the first account"
echo "              (the image ships no accounts)"
echo "  serial: before an account exists the serial port only shows boot logs"
