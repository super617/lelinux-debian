DESCRIPTION = "Quectel LT9611UXD DSI-to-HDMI bridge MCU firmware"
LICENSE = "CLOSED"

# LT9611UXD is an MCU-based bridge: without its firmware in /lib/firmware the
# chip never drives TMDS, and the panel is dark even though DRM reports the
# connector as connected and the DSI clock is running.  The stock kernel ships
# no such file, so it is vendored here.
FILESEXTRAPATHS:prepend := "${THISDIR}/files/firmware:"
SRC_URI = "file://LT9611UXD.bin"

S = "${UNPACKDIR}"

do_install() {
	install -d ${D}${nonarch_base_libdir}/firmware
	install -m 0644 ${UNPACKDIR}/LT9611UXD.bin ${D}${nonarch_base_libdir}/firmware/LT9611UXD.bin
}

FILES:${PN} = "${nonarch_base_libdir}/firmware/LT9611UXD.bin"
