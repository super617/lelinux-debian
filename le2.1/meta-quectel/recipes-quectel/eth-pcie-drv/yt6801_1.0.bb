DESCRIPTION = "Motorcomm YT6801 PCIe gigabit Ethernet driver"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://Notice.txt;md5=057ad143667d3591db7f50d9b130994d"

# Sources live inside the layer (LE/QLI convention). Do not point at an external
# ${WORKSPACE}/sources tree: WORKSPACE is a Quectel-SDK variable, not an OE one.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI = " \
    file://yt6801 \
    file://0001-yt6801-7.2-hex-h.patch \
    file://0002-yt6801-7.2-ethtool-rxfh.patch \
    file://0003-yt6801-7.2-pcim-double-disable.patch \
"
S = "${UNPACKDIR}/yt6801"

inherit module

# This driver's Makefile takes KDIR (r8168 takes KERNELDIR - do not copy blindly).
EXTRA_OEMAKE += "KDIR=${STAGING_KERNEL_DIR}"

KERNEL_MODULE_AUTOLOAD += "yt6801"

# Kernel modules only make sense for aarch64 targets.
COMPATIBLE_MACHINE = "^$"
COMPATIBLE_MACHINE:aarch64 = "(.*)"
