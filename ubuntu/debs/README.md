# Ubuntu 26.04 camx-camera deb

`ubuntu/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-22quecpih1+ubuntu26.04_arm64.deb`
(size 94192388 bytes) is the Ubuntu 26.04 (resolute) build of the Qualcomm
CamX camera stack.

- Origin: `H1-QCS6490-CAMX/build-debs.sh` Ubuntu stage (same repo as the Debian
  camx-camera deb). It bundles compatibility libraries required on resolute:
  `libxml2.so.2`, `libcamera.so.0.4`, `libcamera-base.so.0.4`, `libcdsprpc.so.1`.
- SHA256: `6c10a7cb22572cb0e3dfa89a9d5a171f28e6a695598bcd5af7f7fbebf129b09e`
  (same module payload as Debian deb: `camera_qcm6490.ko` sha256
  `8b29a45dfa81dac4085a7f81b4852a70f5cb21f379b990acf090bcfe0d575e54`,
  srcversion `CB82F67930E138A19CCEC40`), unchanged from H1 repo commit
  `e94d18c`; the `22quecpih1` deb only repackages it for kernel revision 22.
  Not board-validated; Debian-payload validation and residuals apply.
  The WLAN suspend fix lives in the SDK (kernel patch `0021`, qcacld hardening,
  `10-deep-only.conf` drop-in), not in this camera deb. Debian 22 production
  validation on 2026-12-27: image flashed, kernel `#22quecpih1`, 3-frame
  `/dev/video10` capture valid (f0 black expected, f1 mean 139.1 uniq 253, f2
  mean 146.9 uniq 254), WLAN `wpa_cli scan_results` shows APs after 150+ deep
  cycles, `prod_long2` at 2026-12-27 07:28 UTC reached `real_deep_ok=154` /
  `real_deep_fail=0` (`suspend_stats` success 161 / fail 0, 0 SError/panic/Oops,
  0 A2 errors) with 4 h soak still running. Residuals: 4 h soak unfinished /
  24 h soak not completed; `gnome-shell` +~50 MiB over 125 A2 cycles vs A0
  +4 MiB (WLAN/NM D-Bus churn leading hypothesis, unproven; `adsprpcd`
  `kmalloc-rcl-96` storm confounder); PSCI `-95` mechanism not fixed
  (loglevel 4 showed 0 vs ~35% earlier at loglevel 8/no_console); CAM-SYNC
  uninitialized sync obj intermittent; listener-close/drain A/B unverified;
  a single black camera frame is expected bridge init.
- Previous revision (superseded, do not cite as current):
  `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-21quecpih1+ubuntu26.04_arm64.deb`
  sha256 `6473336db3b9af902d73e0d99abc8121e76a527ef8f3b4e77db5728a8f78b9be`.
- Version (from `dpkg-deb -f`): `1.7.0+1.0.13+7.2.0-qcom-next-20260826-22quecpih1+ubuntu26.04`
- Exact kernel dependency: `linux-image-7.2.0-qcom-next-20260826 (=
  7.2.0-qcom-next-20260826-22quecpih1)`, matching the Debian deb.

`ubuntu/build-rootfs.sh` requires exactly one matching deb here, derives the
version from its control file, and stages an isolated apt repo under
`out/<board>-ubuntu26.04/apt-repo` (shared `UBUNTU_DEB_REPO` debs except
`camx-camera_*.deb`, plus this deb). The Debian `out/<board>/local-repo` is
never modified.

Rebuild in the CamX repo with the same environment used for the Debian deb
(`R=<1.7 rootfs> S=<SDK flash rootfs> BOARD_KERNEL_REV=22quecpih1
./build-debs.sh`), then copy only the `+ubuntu26.04` deb here.
