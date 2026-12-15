DESCRIPTION = "Lontium LT9611UXD DSI-to-HDMI bridge driver"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://lontium-lt9611uxd.c;beginline=1;endline=3;md5=70947c6eacebc22245d3cbb096747717"

# Chip driver, not board specific: matching is on "lontium,lt9611uxd" and every
# GPIO/regulator comes from the board DTS. The stock kernel has no LT9611UXD
# driver at all, and it must be built in-tree (see skills/display/SKILL.md).
# Vendored and adapted in place to the current DRM API; see files/ADAPTATIONS.md.
FILESEXTRAPATHS:prepend := "${THISDIR}/files/lt9611uxd:"
SRC_URI = "file://lontium-lt9611uxd.c \
           file://lcd_panel_info.h \
           file://Makefile"

S = "${UNPACKDIR}"
inherit module

COMPATIBLE_MACHINE = "^$"
COMPATIBLE_MACHINE:aarch64 = "(.*)"

KERNEL_MODULE_AUTOLOAD += "lontium-lt9611uxd"
