# Ubuntu 26.04 camx-camera deb

`camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-21quecpih1+ubuntu26.04_arm64.deb`
is the Ubuntu 26.04 (resolute) build of the Qualcomm CamX camera stack.

- Origin: `H1-QCS6490-CAMX/build-debs.sh` Ubuntu stage (same repo as the Debian
  camx-camera deb). It bundles compatibility libraries required on resolute:
  `libxml2.so.2`, `libcamera.so.0.4`, `libcamera-base.so.0.4`, `libcdsprpc.so.1`.
- SHA256: `6473336db3b9af902d73e0d99abc8121e76a527ef8f3b4e77db5728a8f78b9be`
  (same module payload as Debian deb: `camera_qcm6490.ko` sha256
  `8b29a45dfa81dac4085a7f81b4852a70f5cb21f379b990acf090bcfe0d575e54`,
  srcversion `CB82F67930E138A19CCEC40`). Not board-validated; Debian-payload
  validation and residuals apply (21quecpih1 dirty stop-after-frame + 2 reloads
  RM=0/LOAD=0 with no CPAS/CDM/duplicate/Oops and no CDM manager refcount log;
  close-path 3 cycles without refcount underflow but CAM-SYNC uninitialized
  sync obj remains intermittent; kernel diagnostic flags `ramoops@b0000000`
  1 MiB, `CONFIG_PSTORE_RAM/CONSOLE/PMSG/FTRACE`, `CONFIG_PM_DEBUG`, CMDLINE
  `pm_debug_messages no_console_suspend`; rootfs drop-in
  `boards/quectel-pi-h1/rootfs/etc/systemd/sleep.conf.d/10-deep-only.conf`
  sets `[Sleep] SuspendState=mem`; early wake/abort source unidentified,
  s2idle fallback masked by the drop-in, 24h soak not completed,
  listener-close/drain A/B unverified).
- Previous revision (superseded, do not cite as current):
  `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1+ubuntu26.04_arm64.deb`
  sha256 `edeeaf0e8757e7d7b9d090e97ec0df47049c009320b3ee760022133a6e244af4`.
- Version (from `dpkg-deb -f`): `1.7.0+1.0.13+7.2.0-qcom-next-20260826-21quecpih1+ubuntu26.04`
- Exact kernel dependency: `linux-image-7.2.0-qcom-next-20260826 (=
  7.2.0-qcom-next-20260826-21quecpih1)`, matching the Debian deb.

`ubuntu/build-rootfs.sh` requires exactly one matching deb here, derives the
version from its control file, and stages an isolated apt repo under
`out/<board>-ubuntu26.04/apt-repo` (shared `UBUNTU_DEB_REPO` debs except
`camx-camera_*.deb`, plus this deb). The Debian `out/<board>/local-repo` is
never modified.

Rebuild in the CamX repo with the same environment used for the Debian deb
(`R=<1.7 rootfs> S=<SDK flash rootfs> BOARD_KERNEL_REV=21quecpih1
./build-debs.sh`), then copy only the `+ubuntu26.04` deb here.
