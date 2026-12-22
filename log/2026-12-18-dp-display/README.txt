# 2026-12-18 DP-display-only build + flash (44afa12f only)

Target board: 44afa12f only. ebaf82c6 was never flashed/touched (remained adb online during EDL/qdl).
Pre-existing dirty work was backed up to /tmp/dpbuild-backup first, then restored after evidence collection.

## Build inputs (DP-only state at build time)
- DTS: HEAD + DP-only hunks (usb_1_sbu_mux PI3USB102 on GPIO165/166; delete i2c1 typec-mux@1c;
  pmic_glink_ss_in <-> usb_dp_qmpphy_out; pmic_glink_sbu_in <-> usb_1_sbu_mux_ep;
  delete dp-connector; disable mdss_edp/mdss_edp_phy; delete mdss_edp_out remote-endpoint;
  add &tlmm usb_1_sbu_default). No HDMI pinctrl / no hdmi-playback-dai-link; dp-dai-link stays deleted.
- lt9611uxd.c restored to HEAD (md5 4a9f656e3862eea79efa9a5bed088f08).
- tplg restored to HEAD symlink -> QCM6490-IDP-tplg.bin.
- Patches: 0001-0007 only (0008/0009/0010 moved aside); 0007 OCP kept.
- board.env at HEAD: BOARD_KERNEL_REV=14quecpih1, VENDOR_VER=9.

## Build / flash results
Commands and logs are in this directory:
- tools/build-kernel-deb.sh quectel-pi-h1           -> rc=0 (build-kernel.log)
- tools/build-kmods.sh quectel-pi-h1               -> rc=0 (build-kmods.log)
- tools/build-vendor-debs.sh quectel-pi-h1         -> rc=0 (build-vendor.log)
- tools/update-rootfs.sh quectel-pi-h1 (KPKGS=linux-image...,linux-headers...,
  kmod-goodix-ts,kmod-wlan,kmod-yt6801,quectel-pi-h1-vendor; VARIANT=gnome DEBIAN_MODE=rolling)
                                                    -> rc=0 (update-rootfs.log)
- refresh out/quectel-pi-h1/rootfs-x from new rootfs.tar, then
  tools/make-uki.sh quectel-pi-h1                   -> rc=0 (make-uki.log)
  (note: make-uki was run after rootfs update so the new kernel/DTB/initrd were embedded)
- tools/make-flash-image.sh quectel-pi-h1           -> rc=0 (make-flash-image.log)
- EDL entry: adb -s 44afa12f shell '/sbin/reboot edl' -> 9008 seen after 6s;
  only 05c6:9008 device was product QUSB_BULK_CID:042F_SN:44AFA12F (enter-edl.log).
- qdl -S 44AFA12F -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml
  -> Flashing device (PID 0x9008, serial: 44AFA12F), efi + system flashed, QDL_RC=0 (qdl-flash.log).

Packages in local-repo after build: linux-image/headers 7.2.0-qcom-next-20260826-14quecpih1,
kmod-goodix-ts/wlan/yt6801 7.2.0-qcom-next-20260826-14quecpih1,
quectel-pi-h1-vendor 9+7.2.0-qcom-next-20260826-14quecpih1.

Rootfs/UKI verification:
- rootfs.tar DTB md5 c4d086090abe99b226dbdf72e6319a4e == built qcs6490-quectel-pi-h1.dtb.
- UKI .dtb payload md5 c4d086090abe99b226dbdf72e6319a4e == built DTB (PE section raw size padded to 156160, totalsize 155845).
- rootfs.tar contains DMIC UCM lines in Quectel-Pi-H1/HiFi.conf; tplg is symlink -> QCM6490-IDP-tplg.bin.
- efi.img UKI md5 == out/quectel-pi-h1/linux-quectel-pi-h1.efi (ce29f662424841fac297279b460e91cc).

## Post-flash board state (44afa12f)
- boot_id changed to bf154cb7-fa94-4b3d-81ef-594b8c9de653 (pre-flash: 191c3f96-481a-41dc-8cc4-f18c52b0bb5f).
- uname: 7.2.0-qcom-next-20260826 #14quecpih1 SMP PREEMPT Fri Dec 18 14:48:34 UTC 2026.
- dpkg: kernel/headers/kmods 14quecpih1, vendor 9+...14; sound card 0: Quectel-Pi-H1 (aplay -l OK).
- Loaded DTB has /usb-1-sbu-mux compatible "pericom,pi3usb102 gpio-sbu-mux",
  enable-gpios <165 active-low>, select-gpios <166 active-high>; dp-connector absent;
  edp@aea0000 and phy@aec2a00 status=disabled; /sound children only va/wcd links (no dp-dai-link, no hdmi-playback-dai-link).
- Auto-suspend: reset by reflash to default 'suspend'; set live GNOME session
  sleep-inactive-ac-type/battery-type='nothing' (verified via running session bus; dconf dump shows both nothing).
  logind IdleAction=ignore; sleep/suspend/hibernate/hybrid targets static+inactive.

## DP structural evidence (board/*.txt)
- /sys/class/drm: card0-DP-1 exists; status=disconnected, enabled=disabled, modes empty, dpms=On.
  card0-DSI-1 connected/enabled 1280x800 dpms On; Writeback-1 disabled.
- Driver binds: /sys/bus/platform/drivers/gpio_sbu_mux/usb-1-sbu-mux bound (note underscore path;
  /sys/bus/platform/drivers/gpio-sbu-mux does not exist); msm-dp-display binds ae90000.displayport-controller;
  msm-mdss binds ae00000.display-subsystem; pmic_glink + altmode + ucsi bound.
- Typec: port0 exists (data_role host [device], power_role source [sink], orientation normal,
  power_operation_mode default, usb_capability usb2 [usb3], typec rev 1.3, vconn_source no,
  waiting_for_supplier=0; port0-partner accessory_mode=none, no PD). typec_mux nodes for
  usb-1-sbu-mux and 88e8000.phy exist, waiting_for_supplier=0.
- GPIO165/166: pinctrl pinmux assigned to usb-1-sbu-mux (func gpio); debugfs gpio:
  gpio165 out high func0 16mA no pull; gpio166 out low func0 16mA no pull.
- interrupts: dp_display_isr IRQ exists (msm_mdss 181), dp_hs_phy_irq IRQs 141/165, all counts 0.
- /sys/kernel/debug/devices_deferred: only 17a10040.wifi ath11k failed to get rproc (not DP).
- debugfs dri 0 has DP-1 + DSI-1 + Writeback-1; DP-1 dp_debug shows rate=0, num_lanes=0, active=0.

## Dmesg findings / issues (board/dmesg-display.txt)
- msm-dp-display ae90000.displayport-controller: 3x "error -EINVAL: invalid resource (null)"
  at boot 6.28-6.30s (known non-fatal from handoff; controller still binds and card0-DP-1 exists).
- qcom_pmic_glink: "Failed to create device link (0x180)" with suppliers 88e8000.phy,
  usb-1-sbu-mux, and 88e0000.eud for /pmic-glink/connector@0.
- qcom_eud 88e0000.eud: "error -ENODEV: failed to get controller node for port 1".
- msm_dpu bound ae90000.displayport-controller and drm initialized; no sink/partner present.

## Proven vs unproven
Proven: DP-only image built/flashed with the expected DTB, version, sound card, and DMIC UCM;
DP controller and DRM connector/typec port/SBU mux driver/pinctrl/GPIO states are all present and structurally configured.
Cannot prove without a USB-C DP sink/monitor: actual DP link training, HPD/altmode negotiation,
modes/EDID, active video output. Current board state shows DP-1 disconnected/enabled=disabled/modes empty,
typec partner none, dp link rate/lanes 0.

## Restore
After evidence saved, pre-build dirty files restored verbatim from /tmp/dpbuild-backup:
DTS (md5 0c79a139e95c7ed12e13c34473ae8402), lt9611uxd.c (94ac9c6af8931193151e88e5415cbf0e),
tplg regular binary (67112f802bdac911a47c34ba0c324965), patches 0008/0009/0010 (0007 unchanged).
out/quectel-pi-h1 artifacts from DP build left in place. No commit made.
