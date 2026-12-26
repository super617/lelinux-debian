# Prebuilt debs for Quectel Pi H1

`tools/build-vendor-debs.sh` validates and publishes every `*.deb` in this
directory into `out/quectel-pi-h1/local-repo/` via `repo_put`, so the rootfs
build installs it through the local apt repository.

| File | Package / version | SHA-256 |
|---|---|---|
| `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-21quecpih1_arm64.deb` | `camx-camera` `1.7.0+1.0.13+7.2.0-qcom-next-20260826-21quecpih1` (`arm64`) | `dd8ca8b9f76bc8b41503935bb86b134b9229e461c8d22c958f1bdd9bfd86c9ba` |

- Previous revision (superseded, do not cite as current):
  `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1_arm64.deb`
  sha256 `2bffe0c4b98d9f66b0f3978c120fac382248a2d72e385b73fa7bcb85e28a592e`,
  module sha256 `599c0b03ae0dc9873f2a63eb08d5d3375fa803c909690582ea6736154228345b`
  (srcversion `4706076C493417774E2BCA1`).
- Origin: built by `H1-QCS6490-CAMX` `build-debs.sh` from the Quectel Pi
  QCLinux 1.7 rootfs for the QCS6490 Debian 13 image; this revision
  (`21quecpih1`) includes the close-path fix and CDM/CPAS/LRME teardown fix.
  Module: `camera_qcm6490.ko` sha256
  `8b29a45dfa81dac4085a7f81b4852a70f5cb21f379b990acf090bcfe0d575e54`,
  srcversion `CB82F67930E138A19CCEC40`, vermagic
  `7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64`, version `1.0.13`.
- Close-path fix: `cam_mem_mgr_deinit()` no longer calls
  `cam_mem_mgr_close()` / `__cam_mem_mgr_release()` (matches newer vendor);
  verified over 3 stop-after-frame cycles with no refcount underflow WARN.
  CAM-SYNC `accessing an uninitialized sync obj` remains as a separate
  intermittent residual (11 logs observed in that window).
- CDM/CPAS/LRME teardown fix: `cam_lrme_hw_dev.c`, `cam_lrme_hw_soc.c`,
  `cam_cdm_virtual_core.c`, `cam_cdm_intf.c`, `cam_cpas_hw.c`,
  `cam_cpas_intf.c`. On board 2026-12-26 with a dirty stop-after-frame plus 2
  reloads: RM=0/LOAD=0, `qcom,cam_virtual_cdm` sysfs and `camera_cpas`
  debugfs absent after unload and one present after load,
  `kworker/R-cam_cci_wq`=4, no CPAS/CDM/duplicate-name/Oops messages, and no
  `cdm manger refcount not zero` (restoring the extra put in
  `cam_cdm_release()` eliminated the previous `not zero 2/1` log; rechecked
  and agreed by task #77 and an independent refcount recheck). Reviewed
  independently by two static peer reviews.
- Kernel diagnostic build (`21quecpih1`): ramoops at `0xb0000000` (1 MiB),
  `CONFIG_PSTORE_RAM/CONSOLE/PMSG/FTRACE`, `CONFIG_PM_DEBUG`, CMDLINE
  `pm_debug_messages no_console_suspend`; raise loglevel to 8 during tests;
  pstore archives at `/var/lib/systemd/pstore/console-ramoops-0`.
- Suspend evidence (diagnostic build): full-mode deep cycles succeeded, then
  one deep suspend returned `-EBUSY` (`pm_wakeup_pending` during syscore;
  `Timekeeping suspended` 0.023 s; no `Triggering wakeup IRQ`) and systemd
  fell back to `freeze`/s2idle (`PM: suspend entry (s2idle)`). The board reset
  (`Reset by PSHOLD`, `Warm Reset count 0x1`) during that s2idle path before
  noirq suspend completed; no panic/Oops; pstore captured 219793 bytes.
  Rootfs drop-in `boards/quectel-pi-h1/rootfs/etc/systemd/sleep.conf.d/10-deep-only.conf`
  (`[Sleep] SuspendState=mem`, `VENDOR_VER` bumped 17->18) prevents fallback.
  Short deep-only run (5 cycles) and long run (>=16 cycles) passed at
  documentation time; early-wake/abort source is unidentified, s2idle-only
  causal proof is not established (dual reviews agree on mechanism, disagree
  on causal proof), and 24h soak was not completed.
- Memory residual: four non-draining group-2 libudev listener sockets
  (`gnome-software`, `localsearch-3`, `gvfs-udisks2-volume-monitor`,
  `gvfsd-metadata`), each ~8 MiB cap, bounded ~14 MB; 60 reload rounds after a
  clean udev restart showed flat `SUnreclaim`. Not a camera driver leak;
  listener-close/drain A/B remains unverified.
- Not board-validated: Ubuntu deb. Still unverified: early-wake source,
  CAM-SYNC residual, s2idle fallback (masked by the deep-only drop-in),
  listener-close A/B, 24h soak.
- Exact kernel dependency: `linux-image-7.2.0-qcom-next-20260826 (=
  7.2.0-qcom-next-20260826-21quecpih1)`. `PREBUILT_DEBS_REQUIRE_KERNEL=yes`
  in `board.env` makes the SDK fail if a prebuilt deb does not pin the exact
  `linux-image-$KVER (= $KDEBVER)` dependency.
- Rebuild and re-copy this deb whenever the kernel version (`KVER`) or
  `BOARD_KERNEL_REV` changes; a stale kernel pin is rejected by
  `tools/build-vendor-debs.sh`.
- This is a temporary drop until a private apt repository for the CamX/Camera
  stack exists. When that repository is available, remove this directory entry
  and stop setting `PREBUILT_DEBS_DIR` in `boards/quectel-pi-h1/board.env`.
- A future fixed version should ship as the same package name with a higher
  Debian version, so `apt upgrade` on the board moves to it normally.
