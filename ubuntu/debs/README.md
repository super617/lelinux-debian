# Ubuntu 26.04 camx-camera deb

`camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1+ubuntu26.04_arm64.deb`
is the Ubuntu 26.04 (resolute) build of the Qualcomm CamX camera stack.

- Origin: `H1-QCS6490-CAMX/build-debs.sh` Ubuntu stage (same repo as the Debian
  camx-camera deb). It bundles compatibility libraries required on resolute:
  `libxml2.so.2`, `libcamera.so.0.4`, `libcamera-base.so.0.4`, `libcdsprpc.so.1`.
- SHA256: `eef4be56ea580e13b70dec9e2d22b0460d47cf5f8eabc41900e1f9484380c76b`
  (fixed `camera_qcm6490.ko` sha256 `983d1aa7...`, OF reference-count fix).
- Version (from `dpkg-deb -f`): `1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1+ubuntu26.04`

`ubuntu/build-rootfs.sh` requires exactly one matching deb here, derives the
version from its control file, and stages an isolated apt repo under
`out/<board>-ubuntu26.04/apt-repo` (shared `UBUNTU_DEB_REPO` debs except
`camx-camera_*.deb`, plus this deb). The Debian `out/<board>/local-repo` is
never modified.

Rebuild in the CamX repo with the same environment used for the Debian deb
(`R=<1.7 rootfs> S=<SDK flash rootfs> BOARD_KERNEL_REV=20quecpih1
./build-debs.sh`), then copy only the `+ubuntu26.04` deb here.
