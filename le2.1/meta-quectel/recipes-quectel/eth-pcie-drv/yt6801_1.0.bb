DESCRIPTION = "Motorcomm YT6801 PCIe gigabit Ethernet driver"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://Notice.txt;md5=057ad143667d3591db7f50d9b130994d"

# Sources live inside the layer (LE/QLI convention). Do not point at an external
# ${WORKSPACE}/sources tree: WORKSPACE is a Quectel-SDK variable, not an OE one.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI = "file://yt6801"
S = "${UNPACKDIR}/yt6801"

inherit module

# This driver's Makefile takes KDIR (r8168 takes KERNELDIR - do not copy blindly).
EXTRA_OEMAKE += "KDIR=${STAGING_KERNEL_DIR}"

KERNEL_MODULE_AUTOLOAD += "yt6801"

# Kernel modules only make sense for aarch64 targets.
COMPATIBLE_MACHINE = "^$"
COMPATIBLE_MACHINE:aarch64 = "(.*)"

# The vendored tree is already adapted to this kernel (7.2 API changes); the
# changes are committed in-place in files/yt6801 and described in
# files/ADAPTATIONS.md. No patch files are carried on purpose: applying them on
# top of the already-adapted sources would fail as "previously applied".
# Re-derive against a fresh vendor drop with:
#   diff -Nru <pristine>/yt6801 files/yt6801
