#!/bin/bash
# Build boards/<board>/sources/atcid into quectel-pi-h1-atci_<ver>_arm64.deb.
# Usage: build.sh [outdir]
# Env: CROSS_COMPILE / CC, PKG_VERSION (default: KDEBVER if set, else 1.0.0+25quecpih1)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK="$(cd "$HERE/../../../.." && pwd)"
BOARD="${BOARD:-$(basename "$(cd "$HERE/../.." && pwd)")}"
OUTDIR="${1:-${REPO:-$SDK/out/$BOARD/local-repo}}"
CC="${CC:-${CROSS_COMPILE:-aarch64-linux-gnu-}gcc}"
VERSION="${PKG_VERSION:-${KDEBVER:-1.0.0+25quecpih1}}"
PKG=quectel-pi-h1-atci

BUILD="$(mktemp -d)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$BUILD" "$STAGE"' EXIT
chmod 755 "$STAGE"

# Defaults from buildconfig.env; environment variables override them.
_env_name="${QUECTEL_PROJECT_NAME-}"
_env_rev="${QUECTEL_PROJECT_REV-}"
_env_cust="${QUECTEL_CUSTOM_NAME-}"
if [ -f "$HERE/buildconfig.env" ]; then
    # shellcheck disable=SC1091
    . "$HERE/buildconfig.env"
fi
if [ -n "$_env_name" ]; then QUECTEL_PROJECT_NAME="$_env_name"; fi
if [ -n "$_env_rev" ]; then QUECTEL_PROJECT_REV="$_env_rev"; fi
if [ -n "$_env_cust" ]; then QUECTEL_CUSTOM_NAME="$_env_cust"; fi

validate_value() {
    local name="$1" value="$2"
    if [ -z "$value" ]; then
        echo "$name is empty; set it in buildconfig.env or the environment" >&2
        exit 1
    fi
    case "$value" in
        *'"'*|*\\*|*$'\n'*|*$'\r'*)
            echo "$name contains a forbidden quote, backslash or newline: $value" >&2
            exit 1
            ;;
    esac
}
validate_value QUECTEL_PROJECT_NAME "$QUECTEL_PROJECT_NAME"
validate_value QUECTEL_PROJECT_REV "$QUECTEL_PROJECT_REV"
validate_value QUECTEL_CUSTOM_NAME "$QUECTEL_CUSTOM_NAME"

BUILD_TIME="$(date '+%b %e %Y %H:%M:%S')"
GIT_COMMIT="$(git -C "$SDK" rev-parse HEAD 2>/dev/null || echo unknown)"
GEN_H="$BUILD/quectel-buildconfig-gen.h"
cat > "$GEN_H" <<EOF
/* Generated from buildconfig.env/environment; do not edit. */
#ifndef __QL_BUILDCONFIG_GEN_H__
#define __QL_BUILDCONFIG_GEN_H__
#define QUECTEL_BUILD_TIME      "$BUILD_TIME"
#define QUECTEL_PROJECT_NAME    "$QUECTEL_PROJECT_NAME"
#define QUECTEL_PROJECT_REV     "$QUECTEL_PROJECT_REV"
#define QUECTEL_CUSTOM_NAME     "$QUECTEL_CUSTOM_NAME"
#define QUECTEL_GIT_COMMIT      "$GIT_COMMIT"
#endif
EOF
chmod 644 "$GEN_H"

# Derive version fields matching the RK build_version_wf format.
if [[ "$QUECTEL_PROJECT_REV" =~ (V[0-9]+)$ ]]; then
    SUBVERSION="${BASH_REMATCH[1]}"
else
    SUBVERSION="V01"
fi
ATI_VERSION="${QUECTEL_PROJECT_REV%%_*}"
GEN_VERSION="$BUILD/build_version_wf"
cat > "$GEN_VERSION" <<EOF
mainversion=$QUECTEL_PROJECT_REV
subversion=$SUBVERSION
ati_vesion=$ATI_VERSION
EOF
chmod 644 "$GEN_VERSION"

"$CC" -O2 -Wall -Wextra -std=gnu11 -I"$BUILD" "$HERE/atcid.c" -o "$BUILD/atcid"

WAYLAND_XML="${XDG_SHELL_XML:-/usr/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml}"
WAYLAND_LIBDIR="${WAYLAND_CLIENT_LIBDIR:-$SDK/out/$BOARD/flash/rootfs/usr/lib/aarch64-linux-gnu}"
if [ ! -e "$WAYLAND_LIBDIR/libwayland-client.so.0" ]; then
    echo "libwayland-client.so.0 not found in $WAYLAND_LIBDIR" >&2
    echo "set WAYLAND_CLIENT_LIBDIR to the arm64 sysroot lib directory" >&2
    exit 1
fi
wayland-scanner client-header "$WAYLAND_XML" "$BUILD/xdg-shell-client-protocol.h"
wayland-scanner private-code "$WAYLAND_XML" "$BUILD/xdg-shell-protocol.c"
"$CC" -O2 -Wall -Wextra -std=gnu11 -idirafter /usr/include -I"$BUILD" \
    "$HERE/atci_media.c" "$BUILD/xdg-shell-protocol.c" \
    -Wl,--allow-shlib-undefined -Wl,-rpath-link,"$WAYLAND_LIBDIR" \
    "$WAYLAND_LIBDIR/libwayland-client.so.0" -o "$BUILD/atci_media"

mkdir -p "$STAGE/DEBIAN" "$STAGE/usr/sbin" \
    "$STAGE/etc" \
    "$STAGE/usr/lib/quectel-pi-h1" \
    "$STAGE/usr/lib/systemd/system" \
    "$STAGE/etc/systemd/system/adbd.service.d" \
    "$STAGE/etc/systemd/system/multi-user.target.wants" \
    "$STAGE/usr/share/doc/$PKG"

install -m 755 "$BUILD/atcid" "$STAGE/usr/sbin/atcid"
install -m 755 "$BUILD/atci_media" "$STAGE/usr/lib/quectel-pi-h1/atci_media"
install -m 755 "$HERE/scripts/atci_init.sh" "$STAGE/usr/sbin/atci_init.sh"
install -m 755 "$HERE/scripts/fct_usb_client.sh" "$STAGE/usr/sbin/fct_usb_client.sh"
install -m 755 "$HERE/scripts/fan_ctrl.sh" "$STAGE/usr/sbin/fan_ctrl.sh"
install -m 755 "$HERE/scripts/quectel-atci-done" "$STAGE/usr/sbin/quectel-atci-done"
install -m 755 "$HERE/scripts/adbd-usb-gadget-wrapper" "$STAGE/usr/sbin/adbd-usb-gadget-wrapper"
install -m 755 "$HERE/scripts/atci_pre.sh" "$STAGE/usr/sbin/atci_pre.sh"

install -m 644 "$HERE/scripts/atci.service" "$STAGE/usr/lib/systemd/system/atci.service"
install -m 644 "$HERE/scripts/fct-usb-client.service" "$STAGE/usr/lib/systemd/system/fct-usb-client.service"
install -m 644 "$HERE/scripts/fan_ctrl.service" "$STAGE/usr/lib/systemd/system/fan_ctrl.service"
install -m 644 "$HERE/scripts/quectel-atci-done.service" "$STAGE/usr/lib/systemd/system/quectel-atci-done.service"
install -m 644 "$HERE/scripts/atci-screen-hold.service" "$STAGE/usr/lib/systemd/system/atci-screen-hold.service"
install -m 644 "$HERE/scripts/atci-pre-restore.service" "$STAGE/usr/lib/systemd/system/atci-pre-restore.service"
install -m 644 "$HERE/adbd.service.d/10-quectel-atci.conf" \
    "$STAGE/etc/systemd/system/adbd.service.d/10-quectel-atci.conf"
install -m 644 "$HERE/TODO.md" "$STAGE/usr/share/doc/$PKG/TODO.md"
install -m 644 "$GEN_VERSION" "$STAGE/etc/build_version_wf"

for unit in atci.service fct-usb-client.service fan_ctrl.service atci-screen-hold.service atci-pre-restore.service; do
    ln -s "../../../usr/lib/systemd/system/$unit" \
        "$STAGE/etc/systemd/system/multi-user.target.wants/$unit"
done

cat > "$STAGE/DEBIAN/control" <<EOF
Package: $PKG
Version: $VERSION
Architecture: arm64
Maintainer: Quectel Pi H1 SDK <devnull@example.invalid>
Depends: libc6, libstdc++6, systemd, libwayland-client0
Section: misc
Priority: optional
Description: Quectel Pi H1 AT/atcid, factory flag and fan control
 Trimmed Debian-safe AT daemon with USB ACM factory command channel,
 fct_done_flag service gating, adbd gadget wrapper and pwmfan control.
EOF

chmod -R go-w "$STAGE"
mkdir -p "$OUTDIR"
DEB="$OUTDIR/${PKG}_${VERSION}_arm64.deb"
rm -f "$OUTDIR/${PKG}_"*"_arm64.deb"
dpkg-deb --build --root-owner-group "$STAGE" "$DEB" >/dev/null
echo "built: $DEB"
