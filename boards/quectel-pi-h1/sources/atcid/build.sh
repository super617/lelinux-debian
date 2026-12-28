#!/bin/bash
# Build boards/<board>/sources/atcid into quectel-pi-h1-atci_<ver>_arm64.deb.
# Usage: build.sh [outdir]
# Env: CROSS_COMPILE / CC, PKG_VERSION (default: KDEBVER if set, else 1.0.0+23quecpih1)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK="$(cd "$HERE/../../../.." && pwd)"
BOARD="$(basename "$(cd "$HERE/../../.." && pwd)")"
OUTDIR="${1:-${REPO:-$SDK/out/$BOARD/local-repo}}"
CC="${CC:-${CROSS_COMPILE:-aarch64-linux-gnu-}gcc}"
VERSION="${PKG_VERSION:-${KDEBVER:-1.0.0+23quecpih1}}"
PKG=quectel-pi-h1-atci

BUILD="$(mktemp -d)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$BUILD" "$STAGE"' EXIT
chmod 755 "$STAGE"

"$CC" -O2 -Wall -Wextra -std=gnu11 "$HERE/atcid.c" -o "$BUILD/atcid"

mkdir -p "$STAGE/DEBIAN" "$STAGE/usr/sbin" \
    "$STAGE/usr/lib/systemd/system" \
    "$STAGE/etc/systemd/system/adbd.service.d" \
    "$STAGE/etc/systemd/system/multi-user.target.wants" \
    "$STAGE/usr/share/doc/$PKG"

install -m 755 "$BUILD/atcid" "$STAGE/usr/sbin/atcid"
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

for unit in atci.service fct-usb-client.service fan_ctrl.service atci-screen-hold.service atci-pre-restore.service; do
    ln -s "../../../usr/lib/systemd/system/$unit" \
        "$STAGE/etc/systemd/system/multi-user.target.wants/$unit"
done

cat > "$STAGE/DEBIAN/control" <<EOF
Package: $PKG
Version: $VERSION
Architecture: arm64
Maintainer: Quectel Pi H1 SDK <devnull@example.invalid>
Depends: libc6, libstdc++6, systemd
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
