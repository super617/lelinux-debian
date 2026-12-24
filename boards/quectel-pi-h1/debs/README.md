# Prebuilt debs for Quectel Pi H1

`tools/build-vendor-debs.sh` publishes every `*.deb` in this directory into
`out/quectel-pi-h1/local-repo/` via `repo_put`, so the rootfs build installs it
through the local apt repository.

| File | Package / version | SHA-256 |
|---|---|---|
| `camx-camera_1.7.0+1.0.13_arm64.deb` | `camx-camera` `1.7.0+1.0.13` (`arm64`) | `c1fecd11db653733c1f71695ec7f0ce173b94ae4bf259a7335b29b5b91063c50` |

- Origin: `/home/igni/Downloads/camx-standalone/debs/`, repackaged from the
  Quectel Pi QCLinux 1.7 rootfs for the QCS6490 Debian 13 image.
- This is a temporary drop until a private apt repository for the CamX/Camera
  stack exists. When that repository is available, remove this directory entry
  and stop setting `PREBUILT_DEBS_DIR` in `boards/quectel-pi-h1/board.env`.
- A future fixed version should ship as the same package name with a higher
  Debian version, so `apt upgrade` on the board moves to it normally.
