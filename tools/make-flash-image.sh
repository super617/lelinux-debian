#!/bin/bash
# Turn rootfs.tar into qdl-flashable ext4/btrfs + FAT images plus rawprogram0.xml.
#
# Usage: tools/make-flash-image.sh <board>
# Env:   ROOTFS_TAR UKI WORK FW_SRC   (defaults live under $OUT)
#
# Everything runs in one fakeroot session: the rootfs carries root:root owners and
# a 4755 sudo, and a plain `tar -xpf` silently loses both, which ends in systemd
# emergency mode. Unpack, edits and mke2fs must share that session.
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$TOOLS/lib.sh"
sdk_init "${1:-}"

ROOTFS_TAR="${ROOTFS_TAR:-$OUT/rootfs.tar}"
UKI="${UKI:-$OUT/$UKI_NAME}"
WORK="${WORK:-$OUT/flash}"
# Firehose programmer: vendor binary, not shipped. Point FW_SRC at a vendor
# recovery/partition directory, or drop the programmer into $WORK yourself.
FW_SRC="${FW_SRC:-}"

[ -n "${SYSTEM_GIB:-}" ]   || die "SYSTEM_GIB unset in $BOARD_DIR/board.env"
[ -n "${RAWPROGRAM:-}" ]   || die "RAWPROGRAM unset in $BOARD_DIR/board.env"
[ -n "${FIREHOSE:-}" ]     || die "FIREHOSE unset in $BOARD_DIR/board.env"
[ -n "${ESP_UKI_NAME:-}" ] || die "ESP_UKI_NAME unset in $BOARD_DIR/board.env"
[ -n "${BOOT_TITLE:-}" ]   || die "BOOT_TITLE unset in $BOARD_DIR/board.env"
[ -n "${SYSTEM_PARTLABEL:-}" ] || die "SYSTEM_PARTLABEL unset in $BOARD_DIR/board.env"
[ -n "${EFI_PARTLABEL:-}" ]    || die "EFI_PARTLABEL unset in $BOARD_DIR/board.env"
[ -n "${ESP_SIZE_MIB:-}" ]     || die "ESP_SIZE_MIB unset in $BOARD_DIR/board.env"
[ -n "${ESP_FAT_SECTOR_SIZE:-}" ] || die "ESP_FAT_SECTOR_SIZE unset in $BOARD_DIR/board.env"
[ -n "${STORAGE_TYPE:-}" ]     || die "STORAGE_TYPE unset in $BOARD_DIR/board.env"

FSTAB_EXTRA_FILE=""
if [ -n "${FSTAB_EXTRA:-}" ]; then
    FSTAB_EXTRA_FILE="$SDK/$FSTAB_EXTRA"
    [ -f "$FSTAB_EXTRA_FILE" ] || die "missing $FSTAB_EXTRA_FILE"
fi

[ -f "$ROOTFS_TAR" ] || die "missing $ROOTFS_TAR"
[ -f "$UKI" ]        || die "missing $UKI"
command -v fakeroot >/dev/null || die "missing fakeroot (apt install fakeroot)"
if [ "$ROOTFS_FS" = "btrfs" ]; then
    command -v mkfs.btrfs >/dev/null || die "ROOTFS_FS=btrfs needs mkfs.btrfs (install btrfs-progs)"
    command -v btrfs >/dev/null || die "ROOTFS_FS=btrfs needs btrfs (install btrfs-progs)"
    command -v blkid >/dev/null || die "ROOTFS_FS=btrfs needs blkid (install util-linux)"
fi

mkdir -p "$WORK"

# ---- everything below runs inside one fakeroot session ----
fakeroot -- bash -s "$ROOTFS_TAR" "$WORK" "$SYSTEM_GIB" "$FSTAB_EXTRA_FILE" "$ROOTFS_FS" \
  "$SYSTEM_PARTLABEL" "$EFI_PARTLABEL" <<'FAKE'
set -e
TAR="$1"; WORK="$2"; GIB="$3"; FSTAB_EXTRA_FILE="${4:-}"; ROOTFS_FS="${5:-btrfs}"
SYSTEM_PARTLABEL="${6:-system}"; EFI_PARTLABEL="${7:-efi}"
R="$WORK/rootfs"

echo "[*] unpacking the rootfs (inside fakeroot, keeps root:root and setuid)"
rm -rf "$R"; mkdir -p "$R"
tar --numeric-owner -xpf "$TAR" -C "$R"

echo "[*] writing /etc/fstab (debos leaves it UNCONFIGURED, root fs $ROOTFS_FS)"
if [ "$ROOTFS_FS" = "btrfs" ]; then
cat > "$R/etc/fstab" <<EOF
# <file>                                    <dir>     <type>  <options>                                                            <dump> <pass>
/dev/disk/by-partlabel/$SYSTEM_PARTLABEL     /         btrfs   rw,noatime                                                           0      0
# nofail on the ESP: the board UEFI has already loaded the UKI, and a failed
# vfat mount here breaks systemd-remount-fs and drops to emergency mode.
PARTLABEL=$EFI_PARTLABEL                     /boot/efi vfat    umask=0077,fmask=0177,dmask=0077,shortname=mixed,nofail,noauto      0      0
EOF
else
cat > "$R/etc/fstab" <<EOF
# <file>                                    <dir>     <type>  <options>                                                            <dump> <pass>
/dev/disk/by-partlabel/$SYSTEM_PARTLABEL     /         ext4    rw,errors=remount-ro                                                 0      1
# nofail on the ESP: the board UEFI has already loaded the UKI, and a failed
# vfat mount here breaks systemd-remount-fs and drops to emergency mode.
PARTLABEL=$EFI_PARTLABEL                     /boot/efi vfat    umask=0077,fmask=0177,dmask=0077,shortname=mixed,nofail,noauto      0      0
EOF
fi

# Board-specific mounts come from boards/<board>/flash/fstab.extra, and their
# mount points must exist in the image (drivers test for the directory).
if [ -n "$FSTAB_EXTRA_FILE" ]; then
  cat "$FSTAB_EXTRA_FILE" >> "$R/etc/fstab"
  awk '$1 !~ /^#/ && NF >= 2 { print $2 }' "$FSTAB_EXTRA_FILE" | while read -r mp; do
    [ -n "$mp" ] || continue
    mkdir -p "$R$mp"
    chown root:root "$R$mp"; chmod 755 "$R$mp"
  done
fi
chown root:root "$R/etc/fstab"; chmod 644 "$R/etc/fstab"

echo "[*] unlocking root and debian (password: debian) for serial/adb debugging"
HASH='$6$wLz4L.f1Y4mekuJv$cX93fBfg47F1ZWKUkB38ri1pe2h8zB60jvoHO/L7urYbKKB8u3O.k82yTmVlOOC1GFmAJwAQzY570dHLtLqX//'
python3 - "$R" "$HASH" <<'PY'
import sys, pathlib
r, h = sys.argv[1], sys.argv[2]
p = pathlib.Path(r) / 'etc/shadow'
lines = p.read_text().splitlines()
out = []
for l in lines:
    f = l.split(':')
    if f[0] in ('root', 'debian'):
        f[1] = h
        l = ':'.join(f)
    out.append(l)
p.write_text('\n'.join(out) + '\n')
PY
chown root:shadow "$R/etc/shadow"; chmod 640 "$R/etc/shadow"

echo "[*] building system.img (${GIB}GiB, $ROOTFS_FS)"
IMG="$WORK/system-small.img"
IMG_OK=0
trap '[ "$IMG_OK" = 1 ] || rm -f "$IMG"' EXIT
rm -f "$IMG"
truncate -s "${GIB}G" "$IMG"
if [ "$ROOTFS_FS" = "btrfs" ]; then
  # --rootdir can grow past the partition; --shrink minimizes before padding.
  if ! mkfs.btrfs -f -L "$SYSTEM_PARTLABEL" --rootdir "$R" --shrink "$IMG"; then
    echo "[x] mkfs.btrfs failed building $IMG (${GIB}GiB)" >&2
    exit 1
  fi
  SZ_BYTES=$(stat -c %s "$IMG")
  MAX_BYTES=$((GIB * 1024 * 1024 * 1024))
  if [ "$SZ_BYTES" -gt "$MAX_BYTES" ]; then
    echo "[x] btrfs rootfs minimum $SZ_BYTES bytes exceeds ${GIB}GiB partition ($MAX_BYTES)" >&2
    exit 1
  fi
  truncate -s "${GIB}G" "$IMG"
  [ "$(blkid -s TYPE -o value "$IMG" 2>/dev/null)" = "btrfs" ] \
    || { echo "[x] $IMG is not a btrfs filesystem" >&2; exit 1; }
  [ "$(blkid -s LABEL -o value "$IMG" 2>/dev/null)" = "$SYSTEM_PARTLABEL" ] \
    || { echo "[x] $IMG label is not $SYSTEM_PARTLABEL" >&2; exit 1; }
  echo "[*] checking btrfs image integrity"
  btrfs check --readonly "$IMG" >/dev/null
else
  mke2fs -q -F -t ext4 -b 4096 -L "$SYSTEM_PARTLABEL" -d "$R" \
         -E lazy_itable_init=1,lazy_journal_init=1 "$IMG"

  echo "[*] checking file owners inside the image (must be root:root, not 1000)"
  debugfs -R "stat /etc/passwd" "$IMG" 2>/dev/null | grep -i "user:" | head -1
  debugfs -R "stat /usr/bin/sudo" "$IMG" 2>/dev/null | grep -iE "user:|mode:" | head -2
fi
IMG_OK=1
FAKE

say "rootfs part done"

# ---- efi.img (no root semantics needed) ----
EFI_IMG="$WORK/efi.img"
say "building efi.img (${ESP_SIZE_MIB}MiB FAT32 with the DTB-carrying UKI)"
rm -f "$EFI_IMG"
truncate -s "${ESP_SIZE_MIB}M" "$EFI_IMG"
# FAT sector size must match the storage logical block size (board.env).
mkfs.vfat -F 32 -S "$ESP_FAT_SECTOR_SIZE" -n "$EFI_PARTLABEL" "$EFI_IMG" >/dev/null 2>&1
TMPD=$(mktemp -d)
mkdir -p "$TMPD/EFI/Linux" "$TMPD/EFI/BOOT" "$TMPD/boot/loader/entries"
# The board UEFI loads this exact name from the ESP, so it is a board fact.
cp "$UKI" "$TMPD/EFI/Linux/$ESP_UKI_NAME"
BOOTAA64="$BOARD_DIR/hw/bootaa64.efi"
if [ -f "$BOOTAA64" ]; then
  cp "$BOOTAA64" "$TMPD/EFI/BOOT/"
else
  warn "no $BOOTAA64; the ESP relies on the board's own loader"
fi
printf 'default boot.conf\ntimeout 10\n' > "$TMPD/boot/loader/loader.conf"
printf 'title %s\nlinux /EFI/Linux/%s\n' "$BOOT_TITLE" "$ESP_UKI_NAME" \
  > "$TMPD/boot/loader/entries/boot.conf"
mcopy -s -i "$EFI_IMG" "$TMPD"/* ::/ 2>/dev/null
rm -rf "$TMPD"

# ---- rawprogram0.xml: only efi + system, never the GPT or the boot chain ----
say "copying $RAWPROGRAM (only efi + system; patch0.xml is an empty no-op)"
cp "$SDK/$RAWPROGRAM" "$WORK/rawprogram0.xml"
PATCH_XML="${RAWPROGRAM%/*}/patch0.xml"
if [ -f "$SDK/$PATCH_XML" ]; then
  cp "$SDK/$PATCH_XML" "$WORK/patch0.xml"
fi
if [ -n "$FW_SRC" ] && [ -f "$FW_SRC/$FIREHOSE" ]; then
  cp "$FW_SRC/$FIREHOSE" "$WORK/"
elif [ -f "$WORK/$FIREHOSE" ]; then
  : # already placed by the user
else
  cat >&2 <<WARN
[!] $FIREHOSE not found.
    Images are built, but qdl needs the vendor Firehose programmer to flash.
    Provide it by either:
      FW_SRC=/path/to/vendor/recovery $TOOLS/make-flash-image.sh $BOARD
    or copying $FIREHOSE into $WORK/ yourself.
WARN
fi

say "done"
ls -lh "$WORK/efi.img" "$WORK/system-small.img" "$WORK/rawprogram0.xml"
echo
echo "flash (after the board is in 9008):"
echo "  cd $WORK && sudo qdl -s $STORAGE_TYPE -i . $FIREHOSE rawprogram0.xml"
