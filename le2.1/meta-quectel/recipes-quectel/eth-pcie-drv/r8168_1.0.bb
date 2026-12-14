DESCRIPTION = "Realtek RTL8168 PCIe gigabit Ethernet driver"
LICENSE = "GPL-2.0-only"
# No standalone licence file in the vendor drop; the SPDX header is in the source.
LIC_FILES_CHKSUM = "file://r8168_n.c;beginline=1;endline=20;md5=7c9816d2d55059f1df4c9b5af045332c"

FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI = "file://r8168"
S = "${UNPACKDIR}/r8168"

inherit module

# r8168's Makefile needs an explicit target; yt6801's defaults to modules.
MAKE_TARGETS = "modules"
# This driver's Makefile takes KERNELDIR (yt6801 takes KDIR - not the same).
EXTRA_OEMAKE += "KERNELDIR=${STAGING_KERNEL_DIR}"

KERNEL_MODULE_AUTOLOAD += "r8168"

COMPATIBLE_MACHINE = "^$"
COMPATIBLE_MACHINE:aarch64 = "(.*)"
