DESCRIPTION = "Quectel LT9611 DSI-to-HDMI bridge driver and DSI panel"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://lontium-lt9611uxd.c;beginline=1;endline=3;md5=70947c6eacebc22245d3cbb096747717"

# Vendored and adapted in place to the current kernel's DRM API; see
# files/ADAPTATIONS.md. The stock kernel has no LT9611UXD driver at all.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI = "file://lontium-lt9611uxd.c \
           file://lcd_panel_info.h \
           file://Makefile"
S = "${UNPACKDIR}"

inherit module

COMPATIBLE_MACHINE = "^$"
COMPATIBLE_MACHINE:aarch64 = "(.*)"

KERNEL_MODULE_AUTOLOAD += "lontium-lt9611uxd"
