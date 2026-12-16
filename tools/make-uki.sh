#!/bin/bash
# Build the UKI for one board: kernel and initrd from the built rootfs, the board
# DTB from our own kernel package, cmdline and file name from boards/<board>/board.env.
#
# Usage: tools/make-uki.sh <board>
# Env:   ROOTFS=<extracted rootfs>   (default $OUT/rootfs-x)
#        USE_NATIVE=1                use the host ukify instead of the container
#
# Why the DTB is embedded: the dtb_a partition holds the vendor 6.6 DTB, which
# does not match the 7.2 register layout; with the DTB inside the UKI the kernel
# prefers that copy, so dtb_a stops mattering.
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$TOOLS/lib.sh"
sdk_init "${1:-}"

[ -n "${UKI_NAME:-}" ] || die "UKI_NAME unset in $BOARD_DIR/board.env"
[ -n "${DTB:-}" ]      || die "DTB unset in $BOARD_DIR/board.env"

ROOTFS="${ROOTFS:-$OUT/rootfs-x}"
[ -d "$ROOTFS" ] || die "missing $ROOTFS (extract the rootfs before calling this)"

VMLINUZ="$ROOTFS/boot/vmlinuz-$KVER"
INITRD="$ROOTFS/boot/initrd.img-$KVER"
DTB_FILE="$ROOTFS/usr/lib/linux-image-$KVER/$DTB"
UKI="$OUT/$UKI_NAME"
[ -f "$VMLINUZ" ]  || die "missing $VMLINUZ"
[ -f "$INITRD" ]   || die "missing $INITRD"
[ -f "$DTB_FILE" ] || die "missing $DTB_FILE (DTB=$DTB, KVER=$KVER)"
say "kernel = $KVER"
say "dtb    = $DTB ($(du -h "$DTB_FILE" | cut -f1))"

# arm64 PE stub: the container is amd64 and ukify defaults to the x64 stub, which
# produces a UKI that resets the board. Fetched once, then cached under hw/.
STUB="${STUB:-$SDK/debian/$BOARD/hw/linuxaa64.efi.stub}"
if [ ! -s "$STUB" ]; then
  STUB_PKG="${STUB_PKG:-systemd-boot-efi_257.13-1~deb13u1_arm64.deb}"
  command -v curl     >/dev/null || die "missing curl (needed to fetch the arm64 stub)"
  command -v dpkg-deb >/dev/null || die "missing dpkg-deb (needed to unpack the arm64 stub)"
  say "fetching arm64 PE stub: $STUB_PKG"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL -o "$tmp/s.deb" "https://deb.debian.org/debian/pool/main/s/systemd/$STUB_PKG" \
    || die "stub download failed, place it manually at $STUB"
  dpkg-deb -x "$tmp/s.deb" "$tmp/x"
  mkdir -p "$(dirname "$STUB")"
  cp -f "$tmp/x/usr/lib/systemd/boot/efi/linuxaa64.efi.stub" "$STUB"
  rm -rf "$tmp"
  trap - EXIT
fi
[ -s "$STUB" ] || die "missing arm64 stub: $STUB"

mkdir -p "$OUT"
if [ "${USE_NATIVE:-0}" = "1" ]; then
  command -v ukify >/dev/null || die "USE_NATIVE=1 but the host has no ukify (install systemd-ukify)"
  say "native ukify $(ukify --version 2>/dev/null || echo '(version unknown)')"
  ukify build \
    --stub="$STUB" \
    --linux="$VMLINUZ" \
    --initrd="$INITRD" \
    --devicetree="$DTB_FILE" \
    --cmdline="$CMDLINE" \
    --os-release="@$ROOTFS/usr/lib/os-release" \
    --output="$UKI"
else
  docker run --rm \
    -v "$(cd "$ROOTFS" && pwd):/rootfs:ro" \
    -v "$(cd "$OUT" && pwd):/out" \
    -v "$(cd "$(dirname "$STUB")" && pwd):/stub:ro" \
    -v "$(cd "$(dirname "$DTB_FILE")" && pwd):/dtb:ro" \
    "$DEBOS_IMAGE" bash -c "
      set -e
      ukify build \
        --stub=/stub/$(basename "$STUB") \
        --linux=/rootfs/boot/vmlinuz-$KVER \
        --initrd=/rootfs/boot/initrd.img-$KVER \
        --devicetree=/dtb/$(basename "$DTB_FILE") \
        --cmdline='$CMDLINE' \
        --os-release='@/rootfs/usr/lib/os-release' \
        --output=/out/$UKI_NAME
    "
fi

# The board's UEFI only loads AArch64 images; an x64 UKI reboots in a loop.
machine=$(python3 -c "
import struct
d=open('$UKI','rb').read()
pe=struct.unpack('<I',d[0x3c:0x40])[0]
print('%04x'%struct.unpack('<H',d[pe+4:pe+6])[0])")
say "PE machine = 0x$machine"
[ "$machine" = "aa64" ] || die "not AArch64, the board will reboot endlessly"

# ... and the .dtb section must really be in there, see the header.
python3 -c "
import struct,sys
d=open('$UKI','rb').read()
pe=struct.unpack('<I',d[0x3c:0x40])[0]
n=struct.unpack('<H',d[pe+6:pe+8])[0]; o=struct.unpack('<H',d[pe+20:pe+22])[0]
secs=[d[pe+24+o+40*i:pe+24+o+40*i+8].rstrip(b'\x00').decode() for i in range(n)]
print('[*] sections:', ','.join(secs))
sys.exit(0 if '.dtb' in secs else 1)
" || die "the UKI has no .dtb section"

ls -lh "$UKI"
