#!/bin/bash
# Integrate the LT9611UXD / DSI panel drivers into the kernel tree (in-tree).
#
# Why in-tree rather than an out-of-tree module:
#   The board's Debian kernel has a struct drm_bridge layout that differs from
#   what linux-headers-7.2.0-qcom-next-20260826 produces (list@128 on the board
#   vs list@144 from the headers). An out-of-tree drm module therefore corrupts
#   the bridge list on drm_bridge_add() and oopses:
#       Unable to handle kernel NULL pointer dereference at 0000000000000008
#       drm_bridge_add+0x48 -> list_del_init
#   Building the driver as part of the kernel makes the layout self-consistent
#   by construction. This is also what the Yocto/QLI side does.
#
# Usage: ./tools/integrate-lt9611.sh [kernel-tree]
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
HERE="$(cd "$TOOLS/.." && pwd)"
KSRC="${1:-$HERE/le2.1/kernel}"
SRC="$HERE/le2.1/meta-quectel/recipes-quectel/gpu-drm/files"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ -d "$KSRC/drivers/gpu/drm/bridge" ] || die "missing kernel tree: $KSRC (run fetch-upstream.sh first)"
[ -f "$SRC/lontium-lt9611uxd.c" ]     || die "missing driver source: $SRC/lontium-lt9611uxd.c"

BR="$KSRC/drivers/gpu/drm/bridge"

say "installing the LT9611UXD driver into $BR"
cp -f "$SRC/lontium-lt9611uxd.c" "$BR/lontium-lt9611uxd.c"
cp -f "$SRC/lcd_panel_info.h"    "$BR/lcd_panel_info.h"

# Kconfig: insert the UXD entry just before LT9611UXC (if not present)
if ! grep -q "config DRM_LONTIUM_LT9611UXD" "$BR/Kconfig"; then
  say "registering the Kconfig entry"
  python3 - "$BR/Kconfig" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1]); s = p.read_text()
entry = '''config DRM_LONTIUM_LT9611UXD
\ttristate "Lontium LT9611UXD DSI/HDMI bridge"
\tselect SND_SOC_HDMI_CODEC if SND_SOC
\tdepends on OF
\tselect DRM_PANEL_BRIDGE
\tselect DRM_KMS_HELPER
\tselect DRM_MIPI_DSI
\tselect REGMAP_I2C
\thelp
\t  Driver for Lontium LT9611UXD DSI to HDMI bridge
\t  chip driver that converts dual DSI and I2S to
\t  HDMI signals. The Quectel Pi H1 carries this
\t  variant (i2c address 0x41); upstream has no driver for it.

\t  Please say Y if you have such hardware.

'''
anchor = 'config DRM_LONTIUM_LT9611UXC'
assert anchor in s, "DRM_LONTIUM_LT9611UXC not found in Kconfig"
p.write_text(s.replace(anchor, entry + anchor, 1))
PY
else
  say "Kconfig already registered"
fi

# Makefile: add the obj line
if ! grep -q "lontium-lt9611uxd.o" "$BR/Makefile"; then
  say "registering the Makefile entry"
  python3 - "$BR/Makefile" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1]); s = p.read_text()
anchor = 'obj-$(CONFIG_DRM_LONTIUM_LT9611UXC) += lontium-lt9611uxc.o'
assert anchor in s, "LT9611UXC obj line not found in the Makefile"
p.write_text(s.replace(anchor,
    'obj-$(CONFIG_DRM_LONTIUM_LT9611UXD) += lontium-lt9611uxd.o\n' + anchor, 1))
PY
else
  say "Makefile already registered"
fi

# Enable UXD on top of the board's own config (olddefconfig defaults new options
# to off). Read the version pins so this follows a QLI bump automatically.
. "$HERE/versions.env"
CFG="$HERE/out/flash/rootfs/boot/config-$KVER"
if [ -f "$CFG" ]; then
  say "using the Debian config as the baseline"
  cp -f "$CFG" "$KSRC/.config"
  ( cd "$KSRC" && ./scripts/config --module DRM_LONTIUM_LT9611UXD \
      && make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null )
  grep -q "^CONFIG_DRM_LONTIUM_LT9611UXD=m" "$KSRC/.config" \
    || die "CONFIG_DRM_LONTIUM_LT9611UXD is not enabled"
  say "CONFIG_DRM_LONTIUM_LT9611UXD=m"
else
  say "WARN: $CFG not found, configure .config by hand"
fi

cat <<EOF

$(printf '\033[1;32m[+]\033[0m') integration done

Build (about 40-60 minutes on 32 cores, first time):
  cd $KSRC
  make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \\
       LOCALVERSION=-qcom-next-20260826 -j\$(nproc) Image modules

Install into the rootfs and rebuild the image: see the "build and flash"
section of skills/display/SKILL.md.

Note: after a kernel change the initrd must be rebuilt, otherwise boot stops at
  ALERT! /dev/disk/by-partlabel/system does not exist
because the UFS module inside the old initrd does not match the new kernel ABI.
EOF
