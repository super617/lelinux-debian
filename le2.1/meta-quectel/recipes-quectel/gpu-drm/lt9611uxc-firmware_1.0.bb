DESCRIPTION = "Lontium LT9611UXC DSI-to-HDMI bridge MCU firmware"
LICENSE = "CLOSED"

# The LT9611UXC is a separate MCU-based bridge from the UXD, and needs its own
# blob. Note the naming difference: UXC is lower-case `lt9611uxc_fw.bin`, UXD is
# `LT9611UXD.bin`. The driver declares it via MODULE_FIRMWARE(), and the file is
# not in the stock kernel's linux-firmware, so it has to be vendored.
#
# Taken from the 1.7 linux-firmware tree (all-qcom-linux, 20251125), 17932 B,
# md5 1ec4527beb2dc65c086e11edb45421de.
FILESEXTRAPATHS:prepend := "${THISDIR}/files/lt9611uxc-firmware:"
SRC_URI = "file://lt9611uxc_fw.bin"

S = "${UNPACKDIR}"

do_install() {
	install -d ${D}${nonarch_base_libdir}/firmware
	install -m 0644 ${UNPACKDIR}/lt9611uxc_fw.bin ${D}${nonarch_base_libdir}/firmware/lt9611uxc_fw.bin
}

FILES:${PN} = "${nonarch_base_libdir}/firmware/lt9611uxc_fw.bin"
