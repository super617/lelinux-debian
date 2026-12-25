# Prebuilt debs for Quectel Pi H1

`tools/build-vendor-debs.sh` validates and publishes every `*.deb` in this
directory into `out/quectel-pi-h1/local-repo/` via `repo_put`, so the rootfs
build installs it through the local apt repository.

| File | Package / version | SHA-256 |
|---|---|---|
| `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1_arm64.deb` | `camx-camera` `1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1` (`arm64`) | `38ac83a5e385465da13f8d8062f346bfa6d4e3b44b6cb6cb0b904812e076a014` |

- Origin: built by `H1-QCS6490-CAMX` `build-debs.sh` from the Quectel Pi
  QCLinux 1.7 rootfs for the QCS6490 Debian 13 image; this revision includes
  the OF reference-count fix (`camera_qcm6490.ko` sha256
  `983d1aa7...`) in addition to the suspend restart hook. Verified on board
  `44afa12f` 2026-12-25: 10 module reloads + 3 suspend/resume cycles with 0
  OF/refcount warnings, IMX477 probe 0x477 and real `/dev/video10` frames.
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
