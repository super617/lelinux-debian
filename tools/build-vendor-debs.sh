#!/bin/bash
# Pack board vendor resources (in-tree drivers + chip firmware) as a deb and put
# it in the local apt repo, so debos can install it with apt during the rootfs
# stage (the recipe's aptlocalrepo mechanism).
#
# Inputs:
#   boards/<board>/kmods.conf        in-tree driver list (paths relative to le2.1/kernel)
#   gpu-drm/files/*-firmware/*.bin   chip firmware (next to its driver)
# Output:
#   out/local-repo/<pkg>_<ver>_arm64.deb
#
# .BTF is stripped before packing: the QLI kernel rejects modules built from the
# Yocto tree ("failed to validate module BTF: -22").
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
SDK="$(cd "$TOOLS/.." && pwd)"
cd "$SDK"

BOARD="${BOARD:-quectel-pi-h1}"
OUT="${OUT:-out}"
# every version pin lives in versions.env
[ -f "$SDK/versions.env" ] || die "missing $SDK/versions.env"
# shellcheck source=versions.env
. "$SDK/versions.env"
PKG="${PKG:-quectel-pi-h1-vendor}"
VER="${VER:-1.0}"
OBJCOPY="${OBJCOPY:-aarch64-linux-gnu-objcopy}"
REPO="$OUT/local-repo"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
chmod 755 "$STAGE"   # mktemp -d is 0700, which gives the package a wrong / mode
mkdir -p "$STAGE/DEBIAN" "$STAGE/lib/modules/$KVER/updates" \
         "$STAGE/etc/modules-load.d" "$STAGE/lib/firmware"

have_driver=0
have_firmware=0

CONF="boards/$BOARD/kmods.conf"
if [ -f "$CONF" ]; then
    say "packing in-tree drivers ($CONF)"
    while read -r rel _; do
        case "$rel" in ''|'#'*) continue ;; esac
        src="le2.1/kernel/$rel"
        [ -f "$src" ] || die "missing $src (build it in le2.1/kernel first)"
        name=$(modinfo -F name "$src" 2>/dev/null) || die "cannot read module name from $src"
        "$OBJCOPY" --remove-section .BTF --remove-section .BTF.ext \
            --remove-section .BTF_ids "$src" \
            "$STAGE/lib/modules/$KVER/updates/$name.ko"
        printf '%s\n' "$name" > "$STAGE/etc/modules-load.d/$name.conf"
        echo "    + $name -> lib/modules/$KVER/updates/"
        have_driver=1
    done < "$CONF"
fi

# Firmware source: next to its driver (le2.1/meta-quectel/.../files/*-firmware/).
# The Yocto SRC_URI uses the same file, so there is only one copy per blob.
FW_GLOB="le2.1/meta-quectel/recipes-quectel/gpu-drm/files/*-firmware/*.bin"
if compgen -G "$FW_GLOB" >/dev/null; then
    say "packing firmware ($FW_GLOB)"
    for fw in $FW_GLOB; do
        install -m 644 "$fw" "$STAGE/lib/firmware/$(basename "$fw")"
        echo "    + $(basename "$fw") -> lib/firmware/"
        have_firmware=1
    done
fi

[ "$have_driver" = 1 ] || [ "$have_firmware" = 1 ] || die "no vendor resources to pack"

cat > "$STAGE/DEBIAN/control" <<EOF
Package: $PKG
Version: $VER
Architecture: arm64
Maintainer: Quectel Pi H1 SDK <noreply@example.com>
Depends: linux-image-$KVER
Section: misc
Priority: optional
Description: Quectel Pi H1 vendor drivers and chip firmware
 In-tree kernel modules that the QLI kernel package does not ship, plus the
 chip firmware they load. Installed through the local apt repo so the rootfs
 build owns the file layout, ownership and depmod run.
EOF

cat > "$STAGE/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
# Rebuild module dependencies after install; the module dir may not be populated
# by the kernel package yet, so a failure here is not fatal.
depmod -a $KVER 2>/dev/null || true
exit 0
EOF
chmod 755 "$STAGE/DEBIAN/postinst"

mkdir -p "$REPO"
rm -f "$REPO"/*.deb "$REPO"/Packages "$REPO"/Packages.gz
fakeroot dpkg-deb --build --root-owner-group "$STAGE" \
    "$REPO/${PKG}_${VER}_arm64.deb" >/dev/null
# apt needs a package index to install from a file:// source; without it
# apt-get update silently drops the source
( cd "$REPO" && dpkg-scanpackages . /dev/null > Packages && gzip -kf Packages )
say "artifact: $REPO/${PKG}_${VER}_arm64.deb (with Packages index)"
dpkg-deb -c "$REPO/${PKG}_${VER}_arm64.deb" | sed 's/^/    /'
