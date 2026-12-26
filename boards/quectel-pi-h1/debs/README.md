# Prebuilt debs for Quectel Pi H1

`tools/build-vendor-debs.sh` validates and publishes every `*.deb` in this
directory into `out/quectel-pi-h1/local-repo/` via `repo_put`, so the rootfs
build installs it through the local apt repository.

| File | Package / version | SHA-256 |
|---|---|---|
| `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1_arm64.deb` | `camx-camera` `1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1` (`arm64`) | `2bffe0c4b98d9f66b0f3978c120fac382248a2d72e385b73fa7bcb85e28a592e` |

- Origin: built by `H1-QCS6490-CAMX` `build-debs.sh` from the Quectel Pi
  QCLinux 1.7 rootfs for the QCS6490 Debian 13 image; this revision includes
  the teardown/leak fixes (`camera_qcm6490.ko` sha256
  `599c0b03ae0dc9873f2a63eb08d5d3375fa803c909690582ea6736154228345b`,
  srcversion `4706076C493417774E2BCA1`) and service unit changes.
- Verified on board `44afa12f` 2026-12-26 (Debian deb): installed cleanly;
  module sha matches; functional 3-frame `/dev/video10` capture valid; debugfs
  camera paths present; 120 frames in ~3.96 s (1280x720 NV12 30/1 fps); ftrace
  53/53 camera >8KB allocations matched kfree on unload (0 unmatched); udev-off
  15 reloads SUnreclaim `117000 -> 117100 KB` (~0).
- Known residuals (not clean): udev-on initial 20-round reload loop grew
  SUnreclaim ~420 KB/round (skbuff/kmalloc/process caches; unexplained, not
  reproduced in shorter fresh checks after udev restart; do not claim udev-on
  zero); stopping cam-server after frame capture logs CAM-SYNC uninitialized
  sync obj errors and in one run a refcount underflow WARNING in
  `cam_mem_mgr_deinit`/`cam_req_mgr_close` (close path unmodified, not proven
  pre-existing, unresolved); suspend/resume still fails with PMIC warm reset
  after suspend entry (unresolved). Ubuntu deb not board-validated.
- Exact kernel dependency: `linux-image-7.2.0-qcom-next-20260826 (=
  7.2.0-qcom-next-20260826-20quecpih1)`. `PREBUILT_DEBS_REQUIRE_KERNEL=yes`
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
