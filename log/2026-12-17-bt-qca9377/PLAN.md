# FC900E (QCA9377) Bluetooth over UART (contract)

## Vendor 1.7 facts (read-only)
- Kernel DTS qcs6490-idp-pi.dts: `rfkill { compatible = "quec,rfkill"; bt_en-gpios = <&tlmm 85 ...>; pinctrl bt_en, sw_ctrl }` (~line 347), aliases serial1 = &uart7, hsuart0 = &uart4; uart7 CTS/RTS pinconf ~1269-1290.
- Script layers/meta-quectel/recipes-quectel/wifi-bt-drv/files/WiFi/scripts/check_mac_addr:
  writes BT MAC to /etc/bluetooth/.bt_nv.bin, toggles /sys/devices/platform/rfkill/bt_en 0->1,
  then `qcom-hciattach /dev/ttyHS1 qca -t120 3000000 flow`.
- bluez5_5.72.bbappend: patched hciattach (0001-hciattach-add-support-for-qualcomm-chip.patch) installed as qcom-hciattach.
- Firmware: files/WiFi/meta_build/load_meta/bt_firmware/{tfbtfw11.tlv,tfbtnv11.bin} -> /lib/firmware/qca.

## Our side (measured)
- 7.2 hci_qca.c supports `qcom,qca9377-bt` (QCA_ROME) via serdev; btqca loads
  qca/rampatch_00440302.bin + qca/nvm_00440302.bin, both already in the rootfs (Debian firmware).
- Board currently: no /dev/ttyHS*, only ttyMSM0. rb3gen2.dts may already put a different
  Bluetooth node on uart7 (check and override/delete it). Bluetooth currently logs
  `hci0: command 0xfc00 tx timeout` at boot -> some hci_qca instance already probes
  against the wrong chip/UART; find out which node.

## Design (preferred: upstream, power decoupled, no userspace hacks)
A. DTS: on the UART that carries BT (prove which: uart7 per alias; confirm by pinctrl/
   schematic hints in the vendor DTS), a child `bluetooth { compatible = "qcom,qca9377-bt";
   enable-gpios = <&tlmm 85 GPIO_ACTIVE_HIGH>; max-speed = <3000000>; }` plus the
   vendor pinctrl for bt_en/sw_ctrl. Remove/override any inherited rb3gen2 BT node.
   hci_qca drives BT_EN itself -> no rfkill driver, no script.
B. Firmware: first try Debian's rampatch/nvm_00440302. If the chip reports another
   version or calibration is wrong, ship the vendor tfbtfw11.tlv/tfbtnv11.bin through
   the vendor deb FIRMWARE_FILES under the name btqca requests (record the request
   from dmesg).
C. BD address: if the controller comes up with an invalid/default address, set it the
   upstream way (DTS `local-bd-address` filled by bootloader is absent -> use
   `btmgmt public-addr` from a small systemd unit in boards/<board>/rootfs, deb channel),
   mirroring check_mac_addr's MAC source. Only if needed.
D. Fallback ONLY if A fails with evidence: build the patched hciattach from bluez
   5.x source as a userspace deb (qcom-hciattach), power via the upstream
   `rfkill-gpio` DT binding (not quec,rfkill), and a systemd unit. Ask the lead first.

No sdhci/serial driver edits. No version bumps. No commit.

## Verification
`hciconfig -a`/`btmgmt info`: hci0 UP with a valid address, firmware lines in dmesg
(Rome version, rampatch/nvm loaded), no 0xfc00 timeouts, `bluetoothctl scan on`
lists devices. Reboot clean. Evidence: log/2026-12-17-bt-qca9377/ + README.txt.
