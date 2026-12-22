2026-12-21 UXC DP + HDMI simultaneous display (colord/DSPP issue)

Board: Quectel Pi H1 UXC, serial ebaf82c6, 192.168.3.114
Kernel: 7.2.0-qcom-next-20260826 #18quecpih1 (patch 0014 dwc3 hotplug fix)

Symptom
  Both cables connected:
    HDMI-A-1: Lenovo T27UD-40 (EDID md5 202ab9d18eb34867d91004a263f654c9)
    DP-1:     Realtek WCS Display demoset-1 (EDID md5 beaa85d316346ba0ce5c2fc04cc24c45)
  - After GDM greeter boot: only HDMI-A-1 enabled, DP-1 disabled.
  - With GDM autologin p: both CRTCs attempted, both displays black;
    dmesg:
      [drm:_dpu_rm_check_lm_and_get_connected_blks] [dpu error]LM_2, invalid DSPP_-1
      [drm:_dpu_rm_check_lm_and_get_connected_blks] [dpu error]LM_3, invalid DSPP_-1
      [drm:_dpu_rm_make_reservation] [dpu error]unable to find appropriate mixers
      [drm:dpu_rm_reserve] [dpu error]failed to reserve hw resources: -119
    GNOME logs: Page flip failed: drmModeAtomicCommit: Invalid argument
  - Restarting GDM while outputs were active produced another failure mode:
      [PLANE:46:plane-0] switching CRTC directly -> DRM core EINVAL
    (mutter reassigning plane-0 between active CRTCs; avoid GDM restart
    while displays active).

Root cause
  sc7280 DPU catalog (dpu_7_2_sc7280.h):
    LM_0 has DSPP_0; LM_2/LM_3 have no DSPP; catalog has only 1 DSPP.
  GNOME colord/gsd-color generated ICC profiles on first p login:
    /home/p/.local/share/icc/edid-*.icc
  (colormgr showed xrandr devices for both displays, e.g.
   /home/p/.local/share/icc/edid-202ab9d18eb34867d91004a263f654c9.icc and
   .../edid-beaa85d316346ba0ce5c2fc04cc24c45.icc).
  Mutters/gsd-color setting gamma_lut/CTM makes dpu_crtc_get_topology()
  request topology.num_dspp = topology.num_lm for every CRTC; the second
  display lands on LM_2/LM_3 which cannot provide DSPP -> reservation -119
  and the whole atomic commit fails.

Workaround verified on board
  1. Moved generated ICC files to /root/icc-backup/:
       mkdir -p /root/icc-backup
       mv /home/p/.local/share/icc/*.icc /root/icc-backup/
  2. Masked colord:
       ln -sf /dev/null /etc/systemd/system/colord.service
       systemctl daemon-reload
  3. Restarted GDM (from a state with displays disabled, avoiding plane swap).
  Result:
    DP-1: status=connected enabled=enabled dpms=On
          mode=3840x2160@60, link 540000 4 lanes, crtc-0 LM_0/CTL_0,
          dp_debug active=3840x2160 refresh=60 pixel=533120
    HDMI-A-1: status=connected enabled=enabled dpms=On
          mode=1920x1080@60, crtc-1 LM_2/CTL_1
    No new DPU/DSPP errors after ~290 s; no page flip failures;
    GNOME Shell started and registered session (p, seat0 tty2).
    User confirmed both screens show picture.

Persistent fix in SDK
  Commit 0a3b6c0 systemd: mask colord to keep dual displays on sc7280
    boards/quectel-pi-h1/rootfs/etc/systemd/system/colord.service -> /dev/null
    boards/quectel-pi-h1/board.env VENDOR_VER 12 -> 13
  Board-local also has the same persistent symlink in
    /etc/systemd/system/colord.service -> /dev/null
  (the earlier runtime mask in /run was removed).
  Image rebuild: log/2026-12-21-uxc-hotplug/build-colord-mask.log
  Verify in out/quectel-pi-h1/rootfs.tar that
    ./etc/systemd/system/colord.service is a symlink to /dev/null.

Notes / limitations
  - This disables GNOME color management (colord) on this board. On sc7280
    there is only one DSPP, so colord gamma/CTM on two CRTCs cannot be
    supported by the current DPU catalog/reservation. If color management is
    needed later, a kernel DPU change should let LMs without DSPP skip
    gamma/CTM instead of failing reservation.
  - Dual 4K is not possible: 4K mode needs 2 LMs and sc7280 exposes only 3
    LMs (LM_0, LM_2/LM_3 pair, only one LM pair). Verified dual output is
    DP 4K + HDMI 1080p.
  - Board-local temporary autologin for p was enabled in
    /etc/gdm3/daemon.conf during testing (backup /tmp/gdm-daemon.conf.bak,
    not part of the image). Restore it to get the normal GDM login screen.
  - systemctl reboot from SSH left UXC unreachable (powered off/hung);
    user physically power-cycled it. Prefer a physical power cycle when
    validating board reboot in this setup.
