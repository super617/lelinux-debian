2026-12-22 UXC (Quectel Pi H1, QCS6490) DP hotplug / Type-C OTG

Board: UXC serial ebaf82c6, 192.168.3.114, kernel 7.2.0-qcom-next-20260826 #18quecpih1
(Run-from-initrd test modules; no built #19 kernel deb yet.)

Symptoms found during DP hotplug testing
1. DP could stay black after hotplug / after boot:
   UCSI called typec_set_mode(TYPEC_STATE_USB) and overwrote the
   pmic_glink_altmode DP mux state (SBU gpio165 went back high).
   Fix: 0015-usb-typec-ucsi-skip-mode-control-on-qcm6490.patch
   (UCSI_NO_MODE_CONTROL for qcom,qcm6490-pmic-glink).
2. Dual display black / mutter CRTC swap:
   all primary/cursor planes had possible_crtcs for every CRTC.
   Fix: 0016-drm-msm-dpu-pin-primary-cursor-planes-to-crtc.patch
   (verified previously; colord masked separately in commit 0a3b6c0).
3. DP -> PC warm switch left the PC unable to enumerate UXC:
   qmp_combo_typec_mux_set() saw the DP PHY still powered and
   returned 0 with "delaying switch", but nothing retried after
   qmp_combo_dp_power_off().
   Evidence from test module (before fix):
     [72.638] DBG typec_mux_set state_mode=0 svid=0 cur=1(DP_ONLY) want=2(USB3_ONLY) dp_on=1
     [72.638] DBG typec_mux_set: DELAYED cur=1 want=2
     [77.050] DBG dp_power_off mode=1 usb=0 dp=1 init=2
   No following switch; QMP stayed DP_ONLY, USB3 PHY stayed off.
   Fix: 0017-phy-qcom-qmp-combo-apply-delayed-mux-mode-on-dp-power-off.patch
   (remember pending_mode at the delayed call, apply it in
    qmp_combo_dp_power_off() after dp_powered_on=false).
4. After the role switch DP -> PC, UDC enumerated but adb showed "offline":
   adbd did not reopen FunctionFS after the UDC disappeared and reappeared.
   Manual `systemctl restart adbd` made it online. This is the same class as
   the existing 50-adbd-usb-resume sleep hook.
   Persistent fix:
     boards/quectel-pi-h1/rootfs/etc/udev/rules.d/70-quectel-adbd-udc.rules
     boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-adbd-rebind.service
   Service only restarts adbd when adbd is already active, so cold boot is
   not affected; it restarts adbd on the `udc` add uevent.

Measured verification (test image with DBG prints, 0015+0016+0017):
  efi.img sha256 06101c6747e6d676d466196140858e1458f28cc5038992ab4656972b525bfaaa
  - DP plugged at 38.17 s: mux SWITCH 2(USB3_ONLY) -> 1(DP_ONLY); DP displayed.
  - DP unplugged at 50.60 s: DELAYED cur=1 want=2.
  - 55.04 s dp_power_off -> DBG typec_mux_set: SWITCH 1 -> 2.
  - Host at 13:07:13 saw idVendor=18d1 idProduct=0100 debian_SN:ebaf82c6.
  - adb initially offline; after udev rule/service installation and a second
    DP->PC cycle at 13:09:55, quectel-adbd-rebind.service restarted adbd;
    host at 13:09:56 saw 18d1:0100 and `adb devices` showed:
      ebaf82c6        device usb:4-2.2
  - Board state: udc a600000.usb state=configured, typec [device]/[sink],
    adbd active at 13:09:55.

Files
  log/2026-12-22-dp-hotplug/qmp-debug-dmesg.txt
  log/2026-12-22-dp-hotplug/board-state-after-fix.txt
  log/2026-12-22-dp-hotplug/host-usb-after-fix.txt
  log/2026-12-22-dp-hotplug/adb-after-fix.txt

Not yet verified / next steps
  - The clean 0017 patch has been built as a module only (no warnings).
  - A full ./build-firmware.sh with 0015+0016+0017 and the new rootfs files
    (board.env BOARD_KERNEL_REV=19quecpih1, VENDOR_VER=14) has not been run.
    The new rootfs files were only copied onto the running board for the
    behavioral test above.
  - adbd offline recovery is via udev restart service, not an adbd source fix.
