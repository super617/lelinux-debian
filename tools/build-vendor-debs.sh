#!/bin/bash
# Pack the board's vendor resources into one deb and put it in the local apt
# repo, so debos installs it with apt during the rootfs build (the recipe's
# aptlocalrepo mechanism) instead of files being copied into the image later.
#
# Usage: tools/build-vendor-debs.sh <board>
#
#   FIRMWARE_FILES (board.env)      -> usr/lib/firmware/   (chip blobs, merged-/usr path)
#   boards/<board>/rootfs/          -> / verbatim      (systemd units + symlinks)
#   BTRFS_ROOTFS_DIR (board.env)    -> $BTRFS_PKG deb  (btrfs-only, when ROOTFS_FS=btrfs)
#
# Kernel modules are not here any more: in-tree drivers live in the kernel deb
# (tools/build-kernel-deb.sh) and out-of-tree ones in boards/<board>/kmods/
# (tools/build-kmods.sh). Optional PREBUILT_DEBS_DIR publishes prebuilt debs too.
set -e
TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/lib.sh
. "$TOOLS/lib.sh"

[ $# -ge 1 ] || die "usage: $0 <board>"
sdk_init "$1"
cd "$SDK"

STAGE="$(mktemp -d)"
STAGE2=""
trap 'rm -rf "$STAGE" ${STAGE2:+"$STAGE2"}' EXIT
# mktemp -d is 0700, which would give the package a wrong / mode
chmod 755 "$STAGE"
mkdir -p "$STAGE/DEBIAN" "$STAGE/usr/lib/firmware"

# Prebuilt debs are optional; validate before any repo_put so stale pins fail fast.
prebuilt_debs=()
validate_prebuilt_deb() {
    local deb="$1" expected="linux-image-$KVER"
    local depends dep name op ver found=0
    local -a deps=()
    depends=$(dpkg-deb -f "$deb" Depends 2>/dev/null || true)
    depends="${depends//$'\n'/ }"
    IFS=',' read -r -a deps <<<"$depends"
    for dep in "${deps[@]}"; do
        dep="${dep#"${dep%%[![:space:]]*}"}"
        dep="${dep%"${dep##*[![:space:]]}"}"
        case "$dep" in
            linux-image-*)
                found=1
                # Accept bare name or any version constraint satisfied by $KDEBVER.
                # Revert to exact pin by requiring name and "= $KDEBVER" again.
                name="$dep"; op=""; ver=""
                case "$dep" in
                    *'('*)
                        [[ "$dep" =~ ^([^[:space:]]+)[[:space:]]*\([[:space:]]*(<<|<=|=|>=|>>)[[:space:]]*([^[:space:]()]+)[[:space:]]*\)$ ]] \
                            || die "prebuilt deb $deb has malformed linux-image dependency '$dep'; expected '$expected' with an optional (=, >=, >>, <=, <<) constraint"
                        name="${BASH_REMATCH[1]}"; op="${BASH_REMATCH[2]}"; ver="${BASH_REMATCH[3]}"
                        ;;
                esac
                [ "$name" = "$expected" ] || die "prebuilt deb $deb depends on '$dep'; expected package '$expected'"
                if [ -n "$op" ]; then
                    dpkg --compare-versions "$KDEBVER" "$op" "$ver" \
                        || die "prebuilt deb $deb requires '$dep'; current kernel version '$KDEBVER' does not satisfy it"
                fi
                ;;
        esac
    done
    if [ "${PREBUILT_DEBS_REQUIRE_KERNEL:-no}" = "yes" ] && [ "$found" -eq 0 ]; then
        die "prebuilt deb $deb must depend on '$expected' (PREBUILT_DEBS_REQUIRE_KERNEL=yes)"
    fi
}
if [ -n "${PREBUILT_DEBS_DIR:-}" ]; then
    [ -d "$PREBUILT_DEBS_DIR" ] || die "PREBUILT_DEBS_DIR not found: $PREBUILT_DEBS_DIR"
    shopt -s nullglob
    prebuilt_debs=("$PREBUILT_DEBS_DIR"/*.deb)
    shopt -u nullglob
    for deb in "${prebuilt_debs[@]}"; do
        validate_prebuilt_deb "$deb"
    done
fi

count=0

# ---- chip firmware -------------------------------------------------------
say "packing chip firmware"
for fw in $FIRMWARE_FILES; do
    [ -f "$fw" ] || die "missing firmware $fw"
    install -m 644 "$fw" "$STAGE/usr/lib/firmware/$(basename "$fw")"
    echo "    + $(basename "$fw") -> usr/lib/firmware/"
    count=$((count + 1))
done

# ---- files the board ships verbatim (systemd units, /etc snippets) --------
# -a keeps symlinks as symlinks: systemd wants-links are relative on purpose.
if [ -d "$BOARD_DIR/rootfs" ]; then
    say "packing $BOARD_DIR/rootfs"
    cp -a "$BOARD_DIR/rootfs/." "$STAGE/"
    ( cd "$BOARD_DIR/rootfs" && find . -mindepth 1 | sort ) | sed 's|^\./|    + |'
    count=$((count + 1))
fi

[ "$count" -gt 0 ] || die "no vendor resources for $BOARD (FIRMWARE_FILES empty and no rootfs/)"
# The working tree's umask must not leak into the image: 0644 files, 0755 dirs
chmod -R go-w "$STAGE"

# ---- package -------------------------------------------------------------
# Version carries the kernel build so a kernel bump also rebuilds this package.
PKGVER="${VENDOR_VER}+${KDEBVER}"
cat > "$STAGE/DEBIAN/control" <<EOF
Package: $VENDOR_PKG
Version: $PKGVER
Architecture: arm64
Maintainer: $BOARD_NAME SDK <devnull@example.invalid>
Depends: linux-image-$KVER (= $KDEBVER)
Section: misc
Priority: optional
Description: $BOARD_NAME chip firmware and system files
 Firmware blobs the board's display bridge needs, plus the systemd units that
 are board specific. Installed through the local apt repo so a rootfs build
 always carries them and their ownership/layout come from dpkg.
EOF

mkdir -p "$REPO"
DEB="$REPO/${VENDOR_PKG}_${PKGVER}_arm64.deb"
# --root-owner-group: every file must end up root:root, not the calling uid
dpkg-deb --build --root-owner-group "$STAGE" "$DEB" >/dev/null
repo_put "$DEB"

say "artifact: $DEB"
dpkg-deb -I "$DEB" | sed 's/^/    /'
echo
dpkg-deb -c "$DEB" | sed 's/^/    /'

# ---- btrfs-only package ---------------------------------------------------
# Own deb, built only on btrfs rootfs; filtered out of KPKGS on ext4 by build-firmware.sh.
if [ "$ROOTFS_FS" = "btrfs" ] && [ -n "${BTRFS_ROOTFS_DIR:-}" ] && [ -n "${BTRFS_PKG:-}" ]; then
    [ -d "$BTRFS_ROOTFS_DIR" ] || die "BTRFS_ROOTFS_DIR not found: $BTRFS_ROOTFS_DIR"
    STAGE2="$(mktemp -d)"
    chmod 755 "$STAGE2"
    mkdir -p "$STAGE2/DEBIAN"
    say "packing $BTRFS_ROOTFS_DIR as $BTRFS_PKG"
    cp -a "$BTRFS_ROOTFS_DIR/." "$STAGE2/"
    ( cd "$BTRFS_ROOTFS_DIR" && find . -mindepth 1 | sort ) | sed 's|^\./|    + |'
    chmod -R go-w "$STAGE2"
    PKGVER2="${BTRFS_VER}+${KDEBVER}"
    cat > "$STAGE2/DEBIAN/control" <<EOF
Package: $BTRFS_PKG
Version: $PKGVER2
Architecture: arm64
Maintainer: $BOARD_NAME SDK <devnull@example.invalid>
Depends: linux-image-$KVER (= $KDEBVER), btrfs-progs
Replaces: $VENDOR_PKG (<< ${VENDOR_VER}+${KDEBVER})
Breaks: $VENDOR_PKG (<< ${VENDOR_VER}+${KDEBVER})
Section: misc
Priority: optional
Description: $BOARD_NAME btrfs rootfs snapshot tools
 snapctl, its initramfs volume-selector hooks and the snap-boot systemd unit,
 installed only on btrfs rootfs images.
EOF
    mkdir -p "$REPO"
    DEB2="$REPO/${BTRFS_PKG}_${PKGVER2}_arm64.deb"
    dpkg-deb --build --root-owner-group "$STAGE2" "$DEB2" >/dev/null
    repo_put "$DEB2"
    say "artifact: $DEB2"
    dpkg-deb -I "$DEB2" | sed 's/^/    /'
    echo
    dpkg-deb -c "$DEB2" | sed 's/^/    /'
fi
if [ "$ROOTFS_FS" != "btrfs" ] && [ -n "${BTRFS_PKG:-}" ]; then
    for stale in "$REPO/${BTRFS_PKG}_"*.deb; do
        [ -e "$stale" ] || continue
        say "removing stale btrfs deb: $stale"
        rm -f "$stale"
    done
    repo_index
fi

# ---- prebuilt/third-party debs -------------------------------------------
if [ -n "${PREBUILT_DEBS_DIR:-}" ]; then
    if [ "${#prebuilt_debs[@]}" -gt 0 ]; then
        say "publishing prebuilt debs from $PREBUILT_DEBS_DIR"
        for deb in "${prebuilt_debs[@]}"; do
            repo_put "$deb"
            say "prebuilt artifact: $REPO/$(basename "$deb")"
        done
    else
        say "no prebuilt debs in $PREBUILT_DEBS_DIR"
    fi
fi
repo_index
