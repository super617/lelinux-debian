#!/bin/bash
# Build Ubuntu 26.04 firmware for one board into out/<board>-ubuntu26.04/.
# Reuses the SDK UKI and flash tools; never writes or deletes out/<board>/.
set -e
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"
# shellcheck source=tools/lib.sh
. "$HERE/tools/lib.sh"

BOARD_ARG="${1:-}"
[ -n "$BOARD_ARG" ] || die "usage: $0 <board>"
sdk_init "$BOARD_ARG"

OUT="$SDK/out/${BOARD}-ubuntu26.04"
export OUT
mkdir -p "$OUT" "$OUT/stamps" "$OUT/kernel"
exec 9>"$OUT/.build.lock"
flock -n 9 || die "another Ubuntu 26.04 build is already running for $BOARD"

say "Ubuntu 26.04 firmware for $BOARD_NAME ($BOARD), kernel $KVER"
echo "    out = $OUT"

"$HERE/ubuntu/build-rootfs.sh" "$BOARD"
mkdir -p "$OUT/kernel"
printf '%s\n' "$KVER" > "$OUT/kernel/kernelrelease.txt"

say "extracting UKI inputs"
rm -rf "$OUT/rootfs-x"
mkdir -p "$OUT/rootfs-x"
tar -xf "$OUT/rootfs.tar" -C "$OUT/rootfs-x" \
    ./boot ./usr/lib/os-release "./usr/lib/linux-image-$KVER"

say "building UKI"
ROOTFS="$OUT/rootfs-x" "$HERE/tools/make-uki.sh" "$BOARD"

say "building flash images"
FW_SRC=""
if [ -f "$SDK/out/$BOARD/flash/$FIREHOSE" ]; then
    FW_SRC="$SDK/out/$BOARD/flash"
fi
ROOTFS_TAR="$OUT/rootfs.tar" UKI="$OUT/$UKI_NAME" WORK="$OUT/flash" \
    FW_SRC="$FW_SRC" "$HERE/tools/make-flash-image.sh" "$BOARD"

say "all done"
ls -lh "$OUT/rootfs.tar" "$OUT/$UKI_NAME" "$OUT/flash/efi.img" "$OUT/flash/system-small.img"
