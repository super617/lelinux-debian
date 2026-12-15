DESCRIPTION = "Lontium LT9611UXD DSI-to-HDMI bridge MCU firmware"
LICENSE = "CLOSED"

# The LT9611UXD is an MCU-based bridge and cannot drive TMDS without this file
# in /lib/firmware. It is chip firmware, not board data, so it is named after
# the chip. The stock kernel ships no such file.
#
# A missing firmware is silent: the driver only calls request_firmware() when
# the chip reports version 0, and shipping boards report 0x0101, so probe
# succeeds with no firmware loaded and the display simply stays dark.
FILESEXTRAPATHS:prepend := "${THISDIR}/files/lt9611uxd-firmware:"
SRC_URI = "file://LT9611UXD.bin"

S = "${UNPACKDIR}"

do_install() {
	install -d ${D}${nonarch_base_libdir}/firmware
	install -m 0644 ${UNPACKDIR}/LT9611UXD.bin ${D}${nonarch_base_libdir}/firmware/LT9611UXD.bin
}

FILES:${PN} = "${nonarch_base_libdir}/firmware/LT9611UXD.bin"
