#!/bin/bash
# Obtain the ESP fallback boot manager (EFI/BOOT/bootaa64.efi) for one board.
#
# Why this is not committed: it is a Qualcomm-signed binary. We do not
# redistribute it. Three ways to get it, tried in order:
#   1. already present at boards/<board>/hw/bootaa64.efi
#   2. pull from a board that still has its factory ESP (adb)
#   3. extract from a vendor recovery package's efi.bin (mtools)
#
# The image also works without it IF the board's NVRAM still points at
# EFI/Linux/$ESP_UKI_NAME directly; shipping it is the safe default because
# the vendor UEFI boots via this systemd-boot instance.
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
HERE="$(cd "$TOOLS/.." && pwd)"
# shellcheck source=lib.sh
. "$TOOLS/lib.sh"
sdk_init "${1:-}"

[ -n "${ESP_UKI_NAME:-}" ] || die "ESP_UKI_NAME unset in $BOARD_DIR/board.env"
DEST="$BOARD_DIR/hw/bootaa64.efi"

if [ -s "$DEST" ]; then
  say "already present: $DEST ($(stat -c%s "$DEST") bytes)"
  exit 0
fi
mkdir -p "$(dirname "$DEST")"

# --- 2. from a live board ---
if command -v adb >/dev/null && adb shell true 2>/dev/null; then
  say "trying to pull from the board's ESP"
  if adb shell 'sudo -n mkdir -p /mnt/esp && (mountpoint -q /mnt/esp || sudo -n mount /dev/disk/by-partlabel/efi /mnt/esp)' 2>/dev/null; then
    if adb exec-out 'sudo -n cat /mnt/esp/EFI/BOOT/bootaa64.efi' > "$DEST" 2>/dev/null && [ -s "$DEST" ]; then
      adb shell 'sudo -n umount /mnt/esp 2>/dev/null' || true
      say "pulled from board: $(stat -c%s "$DEST") bytes"
      exit 0
    fi
  fi
  rm -f "$DEST"
fi

# --- 3. from a vendor recovery package ---
FW_SRC="${FW_SRC:-}"
if [ -z "$FW_SRC" ]; then
  # look for any vendor recovery dir under ./vendor or ../ that ships efi.bin
  for d in "$HERE"/vendor/*/ "$HERE"/../*/extracted/*/ "$HOME"/Downloads/*/extracted/*/; do
    [ -f "${d}efi.bin" ] && FW_SRC="$d" && break
  done
fi
if [ -n "$FW_SRC" ] && [ -f "$FW_SRC/efi.bin" ]; then
  command -v mcopy >/dev/null || die "missing mtools (apt install mtools)"
  say "extracting from $FW_SRC/efi.bin"
  mcopy -i "$FW_SRC/efi.bin" ::/EFI/BOOT/bootaa64.efi "$DEST" 2>/dev/null || true
  if [ -s "$DEST" ]; then
    say "extracted: $(stat -c%s "$DEST") bytes"
    exit 0
  fi
  rm -f "$DEST"
fi

cat >&2 <<EOF
[x] could not obtain bootaa64.efi for $BOARD.

Provide it one of these ways:
  a) copy it from the board's factory ESP to boards/$BOARD/hw/bootaa64.efi
  b) set FW_SRC=/path/to/vendor/recovery/dir (must contain efi.bin) and re-run
  c) extract it yourself:
       mcopy -i <vendor>/efi.bin ::/EFI/BOOT/bootaa64.efi \\
             boards/$BOARD/hw/bootaa64.efi

Without it, tools/make-flash-image.sh still builds an image, but it relies on
the board's existing NVRAM boot entry pointing at EFI/Linux/$ESP_UKI_NAME.
EOF
exit 1
