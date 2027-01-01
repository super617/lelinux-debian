# Quectel Pi H1 AT/atcid deferred work

Supported media commands use the C-only helper `/usr/lib/quectel-pi-h1/atci_media`
(no Python or shell helper scripts):

- `AT+CAMERA0_START` / `AT+CAMERA1_START` / `AT+CAMERA2_START` and
  `AT+CAMERA_STOP`: V4L2 `/dev/video10` (CamxBridge) NV12 1280x720 into an
  xdg-shell Wayland window; H1 has one camera, so all three aliases use it.
- `AT+HEADSET_START` / `AT+HEADSET_STOP`: checks the `Headset Jack` evdev
  switch, finds PipeWire `Headset microphone` / `Headphones` IDs via
  `wpctl`, records 3 s with `pw-record`, verifies a non-silent WAV in C,
  plays it with `pw-play`; no permanent volume or sink change.

The following QLI AT commands/features were intentionally not ported yet.
Unknown commands return `ERROR` immediately (no missing backend blocking).

- `AT+QNVW` / `AT+QNVR`: MAC/NV persistence in `DEV_DATA`/`DEV_BACKUP`; verify
  Debian persist paths and whether `AT+QMAC` is sufficient for factory flow.
- `AT+QCFG="dumpenable"` persistence: sysfs write works, but there is no
  `qpi-config.ini`/boot restore hook on Debian. Add a systemd oneshot if needed.
- `AT+QADC`, `AT+QSCLK`, `AT+QTEST`, `AT+QPCIE`, `AT+QFTCMD`, `AT+IPR`,
  `AT+QBASELINE`, `AT+EGMR`, `AT+QWSETMAC`, `AT+QUIMSLOT`: platform-specific
  or modem-backed; `AT+QUIMSLOT` had a NULL `sim_slot` crash in QLI.
- `AT+QFCT` WiFi/BT/ETH/BLE/RF branches (`btconfig`, `Qcmbr`, `Btdiag`,
  `qcom-hciattach`, `wlan.ko` reload): Yocto-only binaries, dropped.
- `AT+40PINLED*`: BLOCKED. 1.7 drives 28 40-pin GPIOs with the Yocto `rgs`
  helper after `quecpi_config 40pin set`; Debian has no `rgs`/`quecpi_config`,
  no DTS pinctrl mapping for those pins and no `CONFIG_GPIO_SYSFS`. Raw
  gpio-cdev on unconfigured header pins is unsafe.
- `AT+SSDTEST`, `AT+KEYGET` hardware path, `AT+UANT` radio tests:
  Yocto/GNOME/unsafe or hardware-key grabbing; `AT+KEYGET` currently reports
  zero keys.
- Generic/RIL/battery tables (`AT%*`, `AT+CM*`, `AT@*`, `AT+CPIN`, `AT+CFUN`
  modem modes): no rild/atci-service/battery sysfs backend on Debian.
- `AT+QUSBMODE` expects `/sys/class/udc/a600000.usb/current_speed`; adapt if
  the mainline UDC name differs.
- `auto-time`, `dconf-update`, `pi-cleanup`, `gpio_led`/`audio_loop` shell
  scripts: dropped; Debian owns time sync, persistence and user accounts, and
  headset audio runs in the C helper.

## Version identity (buildconfig)

`ATI`, `AT+GMR`/`AT+CGMR`/`AT+QGMR`, `AT+GMM`/`AT+CGMM`, `AT+QSVN` and
`AT+QAPSUB` read `QUECTEL_PROJECT_NAME`, `QUECTEL_PROJECT_REV` and
`QUECTEL_CUSTOM_NAME` from generated `quectel-buildconfig-gen.h` (built in the
build directory, never committed). Defaults live in `buildconfig.env`; override
at build time with the same environment variables, e.g.
`QUECTEL_PROJECT_NAME=TESTPROJ QUECTEL_PROJECT_REV=TEST_BD01_V09 \
QUECTEL_CUSTOM_NAME=LINUX/DBG tools/build-source-debs.sh quectel-pi-h1`.

The deb also installs `/etc/build_version_wf` (0644) generated from the same
resolved values: `mainversion=<QUECTEL_PROJECT_REV>` (AT+GMR/AT+QGMR revision),
`subversion=<trailing V<digits>, fallback V01>` (AT+QAPSUB/AT+CSUB), and
`ati_vesion=<rev prefix before first '_', else full rev>` (ATI revision).
atcid reads this file at startup with compiled-header fallbacks.
