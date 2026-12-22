2026-12-21 UXC DP/HDMI hotplug verification (patch 0014)

Board: Quectel Pi H1 UXC, serial ebaf82c6, 192.168.3.114
Kernel: 7.2.0-qcom-next-20260826 #18quecpih1

Change under test
  patch 0014-usb-dwc3-qcom-use-static-software-node.patch
  dwc3-qcom: replace per-probe managed software node with one static
  software node and remove it explicitly in probe error path and remove().
  Commit 9a9135b usb: dwc3-qcom: use a static software node
  (with board.env BOARD_KERNEL_REV 17quecpih1 -> 18quecpih1)

Build / image update
  ./build-firmware.sh quectel-pi-h1 -> rc=0
  out/quectel-pi-h1/flash/efi.img  536870912 bytes, sha256
    133731cbd471210108e3e3a8842beb1b3cd463369df331d6ac0aec69a3900581
  out/quectel-pi-h1/linux-quectel-pi-h1.efi sha256
    5bae387c2b88ca6b3b373ff10d725c0685b16235ffeb70688227ee1874f41257

Important initramfs trap
  Replacing only /usr/lib/modules/.../dwc3-qcom.ko in the rootfs did not
  change the loaded module: Debian initramfs also contains dwc3-qcom.ko and
  loaded the old copy first. Proof:
    /sys/module/dwc3_qcom/notes/.note.gnu.build-id =
      928f7562e573b150cd0302767eb176cf6e262474  (old /tmp/dwc3-qcom-old.ko)
  New module build-id:
      13fdc23abeca57967fc3f0f6c27e80a3ae09afc9
  Verified new initramfs module extracted from
    out/quectel-pi-h1/rootfs-x/boot/initrd.img-7.2.0-qcom-next-20260826
  and UKI inside efi.img matches linux-quectel-pi-h1.efi (sha256 above).

Deployment to UXC (only ebaf82c6; RK3399 untouched)
  adb -s ebaf82c6 push out/quectel-pi-h1/flash/efi.img /tmp/efi-new.img
  adb -s ebaf82c6 shell 'dd if=/tmp/efi-new.img of=/dev/sda1 bs=1M conv=fsync'
  readback sha256 of /dev/sda1 matched image sha256; sync; reboot.
  (Board FAT mount is rejected on UFS: "FAT-fs: logical sector size too
  small for device", so raw partition write was used; partition size
  1048576 sectors * 512 = 536870912 bytes equals efi.img.)

Verified after reboot
  uname -a: 7.2.0-qcom-next-20260826 #18quecpih1
  loaded dwc3_qcom build-id: 13fdc23a... (new)
  eth0 UP 192.168.3.114/24, gateway ping OK, ssh/NetworkManager active
  No dwc3 refcount/Oops in dmesg.
  Thermal max 60.1 C (cpu8-thermal) after hotplug; all zones < 80 C.

Hotplug results
  Boot without display (DP-1 disconnected). Screen attached at ~476 s:
    xhci-hcd re-registered; monitor hub + touchscreen enumerated;
    DP-1 connected/enabled, dpms=On, mode 3840x2160@60,
    link rate 540000, 4 lanes, 8 bpc; fb0 msmdrmfb created at 479 s.
    NO refcount_warn_saturate / dwc3 Oops.
  First attach screen was black: GDM greeter had started headless before
  display existed. systemctl restart gdm (at ~669 s) produced image.
    Related log at restart: detected fb_set_par error -16; fb0
    sys_imageblit framebuffer not in virtual address space (fbcon switch).
  Subsequent physical unplug/replug cycles (~755-774 s, ~795-796 s):
    xhci remove/re-add and USB hub/touch re-enumeration observed;
    DP-1 briefly enabled=disabled / dpms=Off during replug, then
    automatically back to connected/enabled/dpms=On; user confirmed
    picture returned automatically several times.
    NO dwc3 refcount/Oops.
  Typec roles:
    with host PC: data_role = host [device] (adb ebaf82c6 enumerated)
    with DP screen: data_role = [host] device (hub/touch enumerated)
    power_role source; orientation normal; gpio165 low, gpio166 low.
    OTG device<->host role switching remains intact.

Caveats / non-regressions
  - While inspecting DP debugfs I read
    /sys/kernel/debug/dri/0/DP-1/dp_test_{active,data,type}; each caused
    a NULL-deref Oops in msm_dp_test_*_show (6 Oops entries at uptime
    572-573 s). This is an existing msm DP debugfs bug, unrelated to
    dwc3/hotplug; board stayed alive. Later replug tests ran on this
    tainted kernel; a reboot clears the taint. Do not read those files.
  - dmesg "dwc3-qcom ... request ... was not queued to ep0out" and
    "msm_dpu ... Cannot find any crtc or sizes" also appear on the old
    kernel; not introduced by patch 0014.

Evidence files
  log/2026-12-21-uxc-hotplug-before-replug.txt
  log/2026-12-21-uxc-dp/verify-18-uki.txt
  log/2026-12-21-uxc-dp/build-hotplug-image2.log
  /tmp/dpdbg/after-0014-hotplug1.txt
  /tmp/dpdbg/after-replug2.txt
