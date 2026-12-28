# Quectel Pi H1 AT/atcid deferred work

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
- `AT+CAMERA*`, `AT+HEADSET_START`, `AT+LED*`, `AT+40PINLED*`, `AT+SSDTEST`,
  `AT+KEYGET` hardware path, `AT+UANT` radio tests: Yocto/GNOME/unsafe or
  hardware-key grabbing; `AT+KEYGET` currently reports zero keys.
- Generic/RIL/battery tables (`AT%*`, `AT+CM*`, `AT@*`, `AT+CPIN`, `AT+CFUN`
  modem modes): no rild/atci-service/battery sysfs backend on Debian.
- `AT+QUSBMODE` expects `/sys/class/udc/a600000.usb/current_speed`; adapt if
  the mainline UDC name differs.
- `auto-time`, `dconf-update`, `pi-cleanup`, `gpio_led`/`audio_loop` scripts:
  dropped; Debian owns time sync, persistence and user accounts.
