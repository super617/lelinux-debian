#!/bin/bash
# Build Debian firmware for one board, in this order (see log/2026-12-16-board-refactor):
#   1. kernel deb    tools/build-kernel-deb.sh   (meta-qcom pin, never the QLI deb)
#   2. driver debs   tools/build-kmods.sh        (out-of-tree, boards/<board>/kmods)
#   3. vendor deb    tools/build-vendor-debs.sh  (chip firmware + boards/<board>/rootfs)
#   4. local apt repo index, 5. rootfs via debos, 6. UKI + flash images
#
# Usage: ./build-firmware.sh [board]     (default: the only board in boards/)
# Env:   FORCE_KERNEL=1                  rebuild the kernel deb even if it is in $REPO
#        VARIANT=gnome|console|...       rootfs variant (default gnome)
#        USE_NATIVE=1                    host debos/ukify instead of the containers
#
# Artifacts land in out/<board>/: rootfs.tar, the UKI and flash/ (efi.img,
# system-small.img, rawprogram0.xml). Board facts come from boards/<board>/board.env.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

# shellcheck source=tools/lib.sh
. "$HERE/tools/lib.sh"

if [ -z "${1:-}" ]; then
  boards=()
  for d in "$HERE"/boards/*/; do
    [ -f "$d/board.env" ] && boards+=("$(basename "$d")")
  done
  [ "${#boards[@]}" -eq 1 ] || die "give a board name (found: ${boards[*]:-none})"
  set -- "${boards[0]}"
fi
sdk_init "$1"

VARIANT="${VARIANT:-gnome}"
export USE_NATIVE="${USE_NATIVE:-0}"
KVER_PKGS="linux-image-$KVER,linux-headers-$KVER"
mkdir -p "$OUT"

say "$BOARD_NAME ($BOARD)"
echo "    kernel   = $KVER (deb version $KDEBVER)"
echo "    mode     = $DEBIAN_MODE"
[ "$DEBIAN_MODE" = "pinned" ] && echo "    snapshot = $SNAPSHOT"
echo "    variant  = $VARIANT"
echo "    out      = $OUT"

# ---- 1/6 kernel deb -----------------------------------------------------
# Skipped when both debs at $KDEBVER are already in the repo: a kernel build is
# the long step. FORCE_KERNEL=1 rebuilds anyway (use after touching a patch).
say "1/6 kernel deb ($KDEBVER)"
IMG_DEB="$REPO/linux-image-${KVER}_${KDEBVER}_arm64.deb"
HDR_DEB="$REPO/linux-headers-${KVER}_${KDEBVER}_arm64.deb"
if [ "${FORCE_KERNEL:-0}" = "1" ] || [ ! -f "$IMG_DEB" ] || [ ! -f "$HDR_DEB" ]; then
  "$HERE/tools/build-kernel-deb.sh" "$BOARD"
else
  say "     reusing $(basename "$IMG_DEB") (FORCE_KERNEL=1 rebuilds)"
fi

# ---- 2/6 out-of-tree driver debs ---------------------------------------
say "2/6 out-of-tree driver debs"
"$HERE/tools/build-kmods.sh" "$BOARD"

# ---- 3/6 vendor deb ----------------------------------------------------
say "3/6 vendor deb ($VENDOR_PKG $VENDOR_VER)"
"$HERE/tools/build-vendor-debs.sh" "$BOARD"

# ---- 4/6 local apt repo ------------------------------------------------
say "4/6 indexing $REPO"
repo_index
[ -f "$REPO/Packages" ] || die "no $REPO/Packages"
awk -v p="linux-image-$KVER" -v v="$KDEBVER" '
  /^Package:/ { cur = $2 }
  cur == p && /^Version:/ && $2 == v { found = 1 }
  END { exit !found }
' "$REPO/Packages" || die "$REPO/Packages has no linux-image-$KVER at $KDEBVER"

# Everything in the repo (kernel, drivers, vendor files) installs through the
# recipe's aptlocalrepo, so hand the whole list to debos as kernelpackages.
KPKGS="$KVER_PKGS"
for p in $(repo_packages | tr ',' ' '); do
  case ",$KPKGS," in *",$p,"*) ;; *) KPKGS="$KPKGS,$p" ;; esac
done
say "     packages = $KPKGS"

# ---- 5/6 rootfs --------------------------------------------------------
say "5/6 Debian rootfs (debos, variant $VARIANT)"
[ -d debian/qcom-deb-images/debos-recipes ] \
  || die "missing debian/qcom-deb-images/debos-recipes (run ./fetch-upstream.sh first)"
# debos resolves overlay and recipe paths relative to the recipe directory, so
# our recipes must sit next to the upstream overlays; re-stage on every run.
for f in debian/recipes/*.yaml; do
  cp -f "$f" debian/qcom-deb-images/debos-recipes/
done
if [ "$USE_NATIVE" = "1" ]; then
  APTLOCALREPO="$REPO"
else
  APTLOCALREPO="/recipes/$(realpath --relative-to="$HERE" "$REPO")"
fi
DEBOS_ARGS=(
  -t "suite:trixie"
  -t "variant:$VARIANT"
  -t "kernelpackages:$KPKGS"
  -t "aptlocalrepo:$APTLOCALREPO"
)
# The recipe defaults to no snapshot (rolling); pinned mode rewrites the sources.
if [ "$DEBIAN_MODE" = "pinned" ]; then
  DEBOS_ARGS+=(-t "snapshot:$SNAPSHOT")
fi
ART="$OUT" ./tools/run-debos.sh "${DEBOS_ARGS[@]}" \
  debian/qcom-deb-images/debos-recipes/rootfs.yaml

# ---- 6/6 UKI + flash assets --------------------------------------------
say "6/6 UKI and flash images"
# The UKI needs vmlinuz, initrd, os-release and the board DTB from the kernel package.
rm -rf "$OUT/rootfs-x"
mkdir -p "$OUT/rootfs-x"
tar -xf "$OUT/rootfs.tar" -C "$OUT/rootfs-x" \
    ./boot ./usr/lib/os-release "./usr/lib/linux-image-$KVER"
ROOTFS="$OUT/rootfs-x" ./tools/make-uki.sh "$BOARD"
ROOTFS_TAR="$OUT/rootfs.tar" UKI="$OUT/$UKI_NAME" WORK="$OUT/flash" \
  ./tools/make-flash-image.sh "$BOARD"

say "all done"
ls -lh "$OUT/rootfs.tar" "$OUT/$UKI_NAME" "$OUT/flash/efi.img" "$OUT/flash/system-small.img"
echo
echo "flash (hold USB_BOOT while powering on to enter 9008, lsusb | grep 05c6:9008):"
echo "  cd $OUT/flash"
echo "  qdl -s ufs -i . $FIREHOSE rawprogram0.xml"
echo
echo "  first boot: the desktop wizard creates the first account (the image ships none)"
echo "  serial: before an account exists the serial port only shows boot logs"
