Serial console capture — display arbitration (task #8)
=====================================================

Date: 2026-12-17 14:11:34 .. 14:14:34 +08:00
Port: /dev/ttyUSB0 115200 raw -echo   (read-only; nothing written to the port)
Command (as assigned, no deviation):

  mkdir -p log/2026-12-17-display-arbitration
  stty -F /dev/ttyUSB0 115200 raw -echo
  timeout 180 cat /dev/ttyUSB0 > log/2026-12-17-display-arbitration/serial-check.log

The board was power-cycled by the operator while the capture was running, so
the log contains a full cold boot from [0.000000].

File
----
serial-check.log  md5 3d17b7ece8c7c1f10397aefcf37a7bb9
110656 bytes, 1472 lines, 1 NUL byte (no binary garbage).
Last byte written 14:12 (file mtime). Kernel timestamp of the last line:
11.029759 s. Nothing was printed for the remaining ~170 s of the capture.

Result: the console stops at 11.03 s of boot and never comes back.
================================================================
No login prompt, no getty, no userspace shell. Boot hangs.

Evidence (verbatim, trimmed to 160 columns)
--------------------------------------------
[    0.000000] Linux version 7.2.0-qcom-next-20260826 (build@sdk) (aarch64-linux-gnu-gcc (Debian 14.2.0-19) ...
[    3.485744] WARNING: kernel/sched/idle.c:269 at do_idle+0x168/0x308, CPU#6: swapper/6/0
[    3.544923] Call trace:
[    3.544925]  do_idle+0x168/0x308 (P)
[    3.544936]  cpu_startup_entry+0x40/0x50
[    3.544946]  secondary_start_kernel+0x134/0x168
[    3.544957]  __secondary_switched+0xc0/0xc8
[    3.544968] ---[ end trace 0000000000000000 ]---
[    5.478357] msm-dp-display ae90000.displayport-controller: error -EINVAL: invalid resource (null)
[    6.649491] msm-dp-display aea0000.edp: error -EINVAL: invalid resource (null)
[    8.725760] panel detected number:1
[    8.729270] LCD panel: 1280x800, touch: invert_x=1 invert_y=0 swap_xy=1
[    8.746054] lt9611uxd 0-0041: MIPI panel owns the DSI, not probing
[    8.768700] lt9611uxc 0-002b: MIPI panel owns the DSI, not probing
[   10.651843] msm_dpu ae01000.display-controller: bound ae94000.dsi (ops dsi_ops [msm])
[   10.664594] msm_dpu ae01000.display-controller: bound aea0000.edp (ops msm_dp_display_comp_ops [msm])
[   10.676783] msm_dpu ae01000.display-controller: bound ae90000.displayport-controller (ops msm_dp_display_comp_ops [msm])
[   10.762893] msm_dpu ae01000.display-controller: bound 3d00000.gpu (ops a3xx_ops [msm])
[   10.851521] [drm:dpu_kms_hw_init:1196] dpu hardware revision:0x70020000
[   10.877757] [drm] Initialized msm 1.13.0 for ae01000.display-controller on minor 0
[   10.878587] msm_dpu ae01000.display-controller: [drm:adreno_request_fw [msm]] loaded qcom/a660_sqe.fw from new location
[   10.879537] msm_dpu ae01000.display-controller: [drm:adreno_request_fw [msm]] loaded qcom/a660_gmu.bin from new location
[   10.880484] [drm] Loaded GMU firmware v3.1.10
[   10.949881] remoteproc remoteproc2: remote processor cdsp is now up
[   11.029678] qcom_q6v5_pas 3700000.remoteproc: Handover signaled, but it already happened
[   11.029759] qcom_q6v5_pas 3700000.remoteproc: Handover signaled, but it already happened
   <-- console silent from here on (11.03 s -> end of 180 s window)

Observations
------------
1. Display stack DOES come up: msm_dpu binds DSI + eDP + DisplayPort + GPU,
   DRM initializes on minor 0, GMU firmware v3.1.10 loads. So this is not
   "no /dev/dri" class of failure at the kernel level.
2. The DSI is owned by the waveshare MIPI panel (1280x800), therefore
   lt9611uxd (0-0041) and lt9611uxc (0-002b) both decline to probe
   ("MIPI panel owns the DSI"). If the goal is the LT9611 DSI->HDMI bridge,
   the MIPI panel has to be the one disabled, not the bridge.
3. msm-dp-display keeps returning -EINVAL "invalid resource (null)" for both
   ae90000.displayport-controller and aea0000.edp (repeating, ~20 times).
   Unverified whether this is benign on this board or related to the hang.
4. NOT reached: usb-gadget, adbd, dwc3, udc, configfs gadget setup,
   any getty, any login prompt. Only modprobe@configfs / modprobe@drm ran.
5. The last messages before the silence are the q6v5_pas handover pair
   ("already happened" twice) and cdsp coming up. Boot does not recover.

Not claimed / not verified
--------------------------
- Cause of the freeze is not determined by this capture alone. The sequence
  (GMU firmware loaded -> cdsp up -> q6v5_pas handover -> silence) is
  consistent with a hang in the remoteproc/pas or GMU bring-up path, but a
  single console capture cannot separate that from any other blocking step.
  Needs a second boot with `initcall_debug` / `ignore_loglevel` and, if
  nothing appears, an SWI/jtag or pstore readback.
- The do_idle WARN at 3.54 s is a known-benign secondary-CPU idle warning;
  it was already present and is not shown here to be the hang trigger.

Reproduce
---------
  stty -F /dev/ttyUSB0 115200 raw -echo
  timeout 180 cat /dev/ttyUSB0 > serial-check.log     # power-cycle the board
  wc -c serial-check.log; tail -20 serial-check.log

================================================================================
2026-12-17  MIPI panel hang: root cause and fix
================================================================================

Status: FIXED and VERIFIED on hardware (2026-12-17). The section above is the
original symptom capture (task #8); this section is the root-cause write-up for
the same hang (tasks #11, #17, #18, #21).


1. Symptom
-----------
Panel attached, boots cleanly up to the DRM device being registered, then the
whole console goes silent, both kernel and userspace, with no Oops, no BUG, no
panic and no reboot:

  [   10.877757] [drm] Initialized msm 1.13.0 for ae01000.display-controller on minor 0
  ...  ~150 ms later ...
  [   31.427885] [drm:msm_fbdev_driver_fbdev_probe [msm]] allocated 1280x800 fb
  <-- console silent from here on, forever

serial-check.log (no drm.debug): last line at 11.029759, i.e. 152 ms after
"Initialized msm". boot-debug.log (drm.debug=0x16): last line is the fbdev
"allocated 1280x800 fb" at 31.427885, 398 ms after "Initialized msm" at
31.029634. Either way the console stops inside the first fbdev modeset, before
any DSI register is touched (no "DSI PLL lock failed" / "dsi_wait4video_done").
adb never comes up (adbd is started later in boot); the board looks dead.

With the panel absent the same image boots to a login shell and adb works, so
the hang is specific to the panel-attached DSI modeset path.


2. Evidence files (this directory)
-----------------------------------
  serial-check.log     hang boot A (panel attached), 11.03 s, then 170 s silence
  boot-1.log           hang boot B, same image, same 152 ms / silence shape
  boot-debug.log       hang boot with drm.debug=0x16; ends on
                        "allocated 1280x800 fb" (the fbdev first commit)
  msm-6.6-vs-7.2.md    vendor 6.6 vs our 7.2 port, line by line; see 5.2
  panel-hang-analysis.md  hang timeline, per-line driver walk, ruled-out list
  adbboot-*.txt        panel attached + video=DSI-1:d: board boots fine, adb up
                        (adbboot-boot.log reaches "debian login:",
                         adbboot-adb.txt collects uname/cmdline/connectors)
  panelfix-build.txt   full build after the fix (rc=0)
  panelfix-modbuild.txt  module-only rebuild of panel-waveshare-dsi.ko (48 s)
  panelfix-qdl.txt     qdl flash of efi+system (rc=0)
  panelfix-boot.log    post-fix boot; reaches "Debian GNU/Linux 13 ... debian login:"
  panelfix-adb.txt     post-fix adb collection (uname, connectors, gdm/gnome-shell)
  exp1-abort.txt       dead end: DSI data-lanes 4->2 experiment, aborted


3. Root cause
--------------
The 7.2 kernel made drm_panel_init() static (O7.2 drivers/gpu/drm/drm_panel.c:59-72,
no EXPORT_SYMBOL). Our panel driver's 7.2 port replaced the vendor 6.6 call

      drm_panel_init(&ts->base, dev, &ws_panel_funcs, DRM_MODE_CONNECTOR_DSI);

with three hand assignments in ws_panel_probe():

      ts->base.funcs = &ws_panel_funcs;
      ts->base.dev = dev;
      ts->base.connector_type = DRM_MODE_CONNECTOR_DSI;

but drm_panel_init() also does

      INIT_LIST_HEAD(&panel->list);
      INIT_LIST_HEAD(&panel->followers);      /* :67 */
      mutex_init(&panel->follower_lock);      /* :68 */

and ts comes from devm_kzalloc(), so panel->followers was left zeroed, not a
valid empty list. On the first commit, drm_panel_prepare() (O7.2 drm_panel.c:
138-173) takes follower_lock, then list_for_each_entry(follower, &panel->followers,
list) with followers.next == NULL: list_first_entry() yields 0xfffffffffffffff8
and the loop body dereferences it -> NULL-pointer oops. The same loop repeats in
drm_panel_enable()/disable()/unprepare(), four fault sites, first two on exactly
the fbdev-modeset path.

Why nothing was printed: in 7.2 the fault happens while the caller holds
encoder->bridge_chain_mutex (O7.2 drm_bridge.c:970). The oopsing context dies with
that mutex held, so every later bridge-chain/attach operation on that encoder
blocks forever -- the "no further output at all, not even userspace" shape. The
oops text itself was never observed (unverified; most likely the print is stuck on
the console). CONFIG_DEBUG_MUTEXES / DEBUG_LIST / lockup detectors are all off in
this config, so nothing warned before the fault.

Vendor 6.6 calls the real drm_panel_init() (panel-waveshare-dsi.c:631-632) and is
immune; the defect exists only in our 7.2 tree. Full derivation:
msm-6.6-vs-7.2.md 5.2 and panel-hang-analysis.md 0-1.


4. Fix
-------
Allocate the panel through devm_drm_panel_alloc(), which runs drm_panel_init()
internally (O7.2 drm_panel.c:425-455) and also sets container/refcount -- the
pattern every in-tree 7.2 panel driver uses. One hunk in
boards/quectel-pi-h1/kernel/drivers/panel-waveshare/panel-waveshare-dsi.c:

  -   ts = devm_kzalloc(dev, sizeof(*ts), GFP_KERNEL);
  -   if (!ts)
  -       return ws_panel_no_panel(-ENOMEM);
  +   /* 7.2's drm_panel_init() is static; this allocator also inits followers/lock. */
  +   ts = devm_drm_panel_alloc(dev, struct ws_panel, base, &ws_panel_funcs,
  +                             DRM_MODE_CONNECTOR_DSI);
  +   if (IS_ERR(ts))
  +       return ws_panel_no_panel(PTR_ERR(ts));

and the three hand assignments are deleted. Module-only rebuild:
panelfix-modbuild.txt (RC=0, 48 s, vermagic 7.2.0-qcom-next-20260826 SMP preempt
mod_unload aarch64; no new warning from the change).


5. Verification (measured 2026-12-17)
---------------------------------------
  panelfix-boot.log   reaches "Debian GNU/Linux 13 debian ttyMSM0" and
                      "debian login:" at ~19 s; keeps printing (no silence).
  panelfix-adb.txt    adb up (collected over adb at 15:26:58, uid=0):
                        /sys/class/drm/card0-DSI-1  connected enabled
                        mode 1280x800
                        gdm.service / display-manager.service  active
                        graphical.target
                        gdm3, gdm-session-wor, gdm-wayland-ses, gnome-shell running
  User confirm        the panel shows the image (2026-12-17, user-confirmed;
                      not a machine-readable criterion).

So: first modeset now completes, DSI-1 comes up connected/enabled at 1280x800,
GNOME runs, and the picture is on the panel.


6. Dead end (recorded so it is not retried)
---------------------------------------------
Experiment: DSI data-lanes 4 -> 2 in the board DTS, on the theory that the panel
wants 2 lanes. ABORTED before any flash (exp1-abort.txt): vendor 1.7 DTS already
uses data-lanes = <0 1 2 3> for the panel, so 2 lanes was never a candidate. The
DTB really did pick up 2 lanes during the experiment (dtc on the deb's DTB), and
the experiment build exited rc=1 on an unrelated upstream false negative
(rootfs.tar "missing boot/vmlinuz..." caused by `grep -q` + pipefail SIGPIPE).
The DTS was restored; the fix above is unrelated to lane count.


7. How to reproduce (verify the fix from scratch)
--------------------------------------------------
  ./build-firmware.sh quectel-pi-h1            # or the module-only loop below
  tools/make-uki.sh quectel-pi-h1
  tools/make-flash-image.sh quectel-pi-h1
  # power-cycle into EDL, then:
  tools/qdl-flash.sh 2>&1 | tee panelfix-qdl.txt   # efi + system only
  stty -F /dev/ttyUSB0 115200 raw -echo
  timeout 180 cat /dev/ttyUSB0 > panelfix-boot.log  # expect "debian login:"
  adb shell 'cat /sys/class/drm/card0-DSI-1/status' # connected

Fast loop: skills/kernel-driver-debug 2 (~45 s module-only rebuild of
panel-waveshare-dsi.ko), then deb + rootfs + UKI + flash for the board test.


8. Open items (not caused by this fix, not investigated)
---------------------------------------------------------
  - Timing porches differ from the vendor DT: our mode table has h front porch
    156 / h sync 20 / h back porch 40 and v front porch 40 / v sync 48 / v back
    porch 40, which is not the vendor mdss panel DT's values. The panel displays
    at 1280x800 regardless; NOT changed (picture-quality bug, not the hang).
  - Bluetooth: "hci0: command 0xfc00 tx timeout" / "Reading QCA version
    information failed (-110)" repeats every few seconds in panelfix-boot.log.
    Unrelated to display, not investigated here.
  - The drm.debug=0x16 and video=DSI-1:d debug boots (boot-debug.log,
    adbboot-*) were diagnostic; the shipped image uses neither.

