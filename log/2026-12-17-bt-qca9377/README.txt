Bluetooth on quectel-pi-h1: QCA1023 over uart7 with the in-tree hci_qca
=======================================================================

Symptom (image 7quecpih1/8quecpih1): hci0 "command 0xfc00 tx timeout",
"Reading QCA version information failed (-110)", bluetoothctl: no controller.

Causes (phase1.txt, ../2026-12-17-wifi-qca1023/evidence/):
1. rb3gen2.dts puts a qcom,wcn6750-bt child on uart7 and gives BT_EN (tlmm85)
   to wcn6750_pmu. The board carries a Quectel QCA1023 module instead.
2. The module rails (tlmm132 3V3, tlmm130 1V8) had sdhc_1 as only consumer.
   The firmware DT fixup disables sdhc_1 at boot (open, Wi-Fi task), so the
   rails never came up and the chip had no power.

Fix (DTS only, user decision: in-tree hci_qca, no vendor qcom-hciattach):
- uart7 bluetooth -> compatible "qcom,qca9377-bt" (ROME path), enable-gpios
  tlmm85, 3 Mbaud, wcn6750 supplies deleted; bt-enable-gpios removed from
  wcn6750_pmu.
- wifi_3v3_vreg / wifi_1v8_vreg fixed regulators, always-on + boot-on.

Measured after the fix (efi-only flash, ../2026-12-17-wifi-qca1023/exp.txt):
  gpio85/130/132 high
  QCA Product ID 0x00000008, SOC Version 0x00000023, ROM 0x00000302, Patch 0x00000111
  Downloading qca/rampatch_00230302.bin, qca/nvm_00230302.bin (Debian firmware)
  QCA setup on UART is completed
  bluetoothctl: controller present, Powered: yes; hciconfig hci0 UP RUNNING

Open:
- BD address unset (00:00:00:00:5A:AD); vendor wrote it into the NVM from
  check_mac_addr. Needs an upstream-style address source.
- one 0xfc00 timeout + "Frame reassembly failed (-84)" when bluetoothd
  re-powers the controller (~153 s); recovers on retry.

Reproduce: adb shell 'dmesg | grep -i bluetooth; bluetoothctl show'
