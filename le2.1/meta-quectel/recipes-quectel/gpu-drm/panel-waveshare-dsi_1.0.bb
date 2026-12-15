DESCRIPTION = "Waveshare MIPI-DSI panel driver (and DSI mux presence probe)"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://panel-waveshare-dsi.c;beginline=1;endline=3;md5=3d96576c41c6e6665a6ff493cd26683e"

# Chip/panel driver, not board specific: it matches 14 waveshare variants and
# takes every GPIO from the board DTS (switch/power/dsi). On boards with no MIPI
# panel fitted it is used purely as an I2C presence probe that flips the DSI
# mux, then returns -ENODEV.
FILESEXTRAPATHS:prepend := "${THISDIR}/files/panel-waveshare:"
SRC_URI = "file://panel-waveshare-dsi.c \
           file://Makefile"

S = "${UNPACKDIR}"
inherit module

COMPATIBLE_MACHINE = "^$"
COMPATIBLE_MACHINE:aarch64 = "(.*)"

KERNEL_MODULE_AUTOLOAD += "panel-waveshare-dsi"
