# FC900E (QCA9377, "QCA1023") SDIO Wi-Fi as an out-of-tree driver (contract)

User decision: take ONLY the driver and the firmware from the 1.7 vendor package
(no hostapd/wpa_supplicant/ftm/btdiag/Qcmbr/btconfig tools, no services), ship them
the SDK way: driver = kmod deb (boards/<board>/kmods/*.conf), firmware = vendor
deb (FIRMWARE_FILES). Power-up must be decoupled from the MMC host driver.

Vendor sources (read-only):
- 1.7 recipe: /home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/layers/meta-quectel/recipes-quectel/wifi-bt-drv/qca1023-wlan_1.0.bb
- files/WiFi/cnss_host_LEA/chss_proc/host/AIO/drivers/qcacld-new (+ Makefile, patches/)
  and the 6.6 patches files/0001_fc2x-driver-kernel-6.6.patch,
  files/0001-add-support-shadow-dev-addr-feature.patch (apply in recipe order).
- Firmware installed by the recipe: wlan_firmware/sdio/*.bin -> /lib/firmware,
  bdf/FC900EABMD/bdwlan30.bin -> /lib/firmware, host/wlan_host/sdio/qcom_cfg.ini
  -> /lib/firmware/wlan. Only those paths.
- 1.7 kernel DTS qcs6490-idp-pi.dts:1380-1420: wifi_3v3_vreg (tlmm 132),
  wifi_1v8_vreg (tlmm 130), &sdhc_1 vmmc/vqmmc + quec,wifi-en-gpio tlmm 84
  (the vendor raised gpio84 inside sdhci-msm.c probe, commit d997c87722: do NOT copy).

## Design
- DTS (board): two regulator-fixed nodes (132 3V3, 130 1V8), a
  `mmc-pwrseq-simple` node with `reset-gpios = <&tlmm 84 GPIO_ACTIVE_LOW>`
  (released high at power-up), and &sdhc_1: status okay, bus-width 4,
  non-removable, no-sd, no-mmc, keep-power-in-suspend, cap-sdio-irq,
  /delete-property/ supports-cqe, vmmc/vqmmc, mmc-pwrseq. No sdhci-msm change.
- Driver: boards/quectel-pi-h1/kmods/src/qcacld/ trimmed to what wlan.ko needs
  (SDIO, CONFIG_PERF_BUILD as the recipe). Port to 7.2 APIs. Module name must
  not clash with in-tree modules; check ath10k_sdio does not grab the device
  first (blacklist it in the kmod deb via /etc/modprobe.d if needed - through the
  deb, not by hand). kmods/qcacld.conf modelled on yt6801.conf.
- Firmware: vendor deb FIRMWARE_FILES with the exact install paths above.
- No version bumps; no commit.

## Verification
- After flash: gpio84/130/132 high, /sys/bus/sdio/devices shows 0271:0701 (or
  whatever the module reports - record it), wlan.ko loads from the deb, firmware
  loads, wlan0 exists, `iw dev wlan0 scan` lists APs. Reboot completes cleanly.
- Evidence in log/2026-12-17-wifi-qca1023/ with README.txt.
