# QCA1023 power experiments (contract)

## Facts measured on boot1 (image 8quecpih1, 16:48)
- DTB in the kernel deb: /soc@0/mmc@7c4000 status = "okay". Running board:
  status = "disabled". Of all DT status properties this is the ONLY one that
  differs (log/.../boot1-dt-status.txt). => firmware (UEFI / DT fixup protocol
  called by the UKI stub) disables sdhc_1 at boot.
- Consequence: wifi_3v3_vreg (tlmm132) and wifi_1v8_vreg (tlmm130) are only
  consumed by sdhc_1 -> stay off; gpio84 low; BT (qcom,qca9377-bt on uart7,
  BT_EN tlmm85) gets "0xfc00 tx timeout" because the module has no power;
  wlan.ko: "hif registration timedout".

## Fast loop (no full build)
DTS edit -> rebuild only the DTB in the existing kernel obj tree (same container
as tools/build-kernel-deb.sh, `make dtbs` or the single dtb target) -> rebuild the
UKI with that DTB (tools/make-uki.sh takes the DTB from the rootfs/kernel deb
path; find the least invasive way, e.g. DTB override env if present, else copy
into the staging path it reads, NOT into the committed tree) -> flash ONLY the
efi partition (skills/flash; qdl with a rawprogram containing only efi, or
whatever the skill documents) -> boot -> measure. Save every DTS variant as
/tmp/dts.expA etc. and record each step in log/2026-12-17-wifi-qca1023/exp.txt.

## Experiment A (one variable: rail lifetime)
Add `regulator-always-on; regulator-boot-on;` to wifi_3v3_vreg and
wifi_1v8_vreg. Nothing else.
Pass: gpio130/132 out high; dmesg BT shows QCA version (record SOC/ROM ids),
rampatch/nvm loaded, `bluetoothctl show` has a controller. Record whether SDIO
still absent (expected, sdhc_1 still disabled).

## Experiment B (one variable: the sdhc_1 disable), only after A is measured
Step B0, no build: find HOW it is disabled. Check: does the UKI stub call
EFI_DT_FIXUP_PROTOCOL (systemd-stub does) and what in the DT the fixup could key
on (node path mmc@7c4000, alias mmc1, compatible). Check the vendor UEFI
(SDK quectel_build/.../uefi.elf, compressed FV; uefiplat.cfg if found) and the
1.7 DTS/kernel for any hint (e.g. aliases, "qcom,..." properties, SDHC config).
Then try ONE change per boot, e.g. B1: drop the `mmc1 = &sdhc_1` alias;
B2: ... report to lead before B2+. Pass: runtime status okay, mmc host for
7c4000 present, SDIO device enumerates (record vendor/device ids), wlan0.

Rules: edit tool only, English, comments <=2 lines, no version bumps, no commit,
no full ./build-firmware.sh. Revert failed variants before the next one.
Message the lead after A and after B0.
