# Prebuilt debs for Quectel Pi H1

`tools/build-vendor-debs.sh` validates and publishes every `*.deb` in this
directory into `out/quectel-pi-h1/local-repo/` via `repo_put`, so the rootfs
build installs it through the local apt repository.

| File | Package / version | SHA-256 |
|---|---|---|
| `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1_arm64.deb` | `camx-camera` `1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1` (`arm64`) | `ed6cc437314f632d6e337e36a542bfefba4c9087540c5ef3b4f962a8131351a6` |

- Origin: `/home/igni/Downloads/camx-standalone/debs/`, repackaged from the
  Quectel Pi QCLinux 1.7 rootfs for the QCS6490 Debian 13 image.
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
