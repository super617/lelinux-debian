# Plan: CamX dual deb (Debian + Ubuntu 26.04) and Ubuntu integration

## Goal
- `H1-QCS6490-CAMX/build-debs.sh` emits both:
  - Debian deb unchanged: `camx-camera_${CAMERA_PKG_VER}_arm64.deb` (Depends libxml2/libcamera0.4 etc.)
  - Ubuntu 26.04 deb: `camx-camera_${CAMERA_PKG_VER}+ubuntu26.04_arm64.deb`, same payload plus bundled compat libs needed on Ubuntu resolute.
- SDK Ubuntu 26.04 build installs the Ubuntu deb from an isolated Ubuntu local apt repo; Debian path/artifacts untouched.

## Compatibility facts (measured)
- Debian CamX needs `libxml2.so.2` (47 files), `libcamera.so.0.4`+`libcamera-base.so.0.4` (only `/usr/bin/qmmf-cam`), `libOpenCL.so.1` (6 libs), `libcdsprpc.so.1` (2 libs).
- Ubuntu 26.04 rootfs has `libxml2.so.16` (not .2), `libcamera0.7` (not .4), lacks libOpenCL/libcdsprpc; has libdw1t64/libgnutls30t64/liblttng-ust1t64/libyuv0/libudev1/libyaml-0-2/libevent-2.1-7t64/libevent-pthreads-2.1-7t64.
- Sources in 1.7 rootfs `$R`: `/usr/lib/aarch64-linux-gnu/libxml2.so.2.9.14`, `libcamera.so.0.4.0`, `libcamera-base.so.0.4.0`, `libcdsprpc.so.1.0.0`.
- Compat libs will be bundled into the Ubuntu camx deb under `/usr/lib/aarch64-linux-gnu/` (plus `/usr/lib/<bn>` mirror symlinks if needed), so no cross-distro package names needed; add Ubuntu runtime package `ocl-icd-libopencl1` to rootfs.

## Worker A (camx-dual-deb) — owns H1 repo only + copies Ubuntu deb into SDK ubuntu/debs/
- Files read first: `README.md`, `VERIFICATION.md`, `build-debs.sh`, `skills/camx-build/SKILL.md`.
- Edit `H1-QCS6490-CAMX/build-debs.sh`:
  - Keep existing Debian stage/control/payload exactly (Depends includes `libxml2, libcamera0.4`; filename/version unchanged).
  - Add Ubuntu combined stage (`cp -a` Debian stage; version `${CAMERA_PKG_VER}+ubuntu26.04`; description says Ubuntu 26.04 resolute; Depends must pin exact `linux-image-$KVER (= $KDEBVER)` and use Ubuntu package names: `libc6, libgcc-s1, libstdc++6, libglib2.0-0t64, ocl-icd-libopencl1, libevent-2.1-7t64, libevent-pthreads-2.1-7t64, libyaml-0-2, libdw1t64, libgnutls30t64, liblttng-ust1t64, libyuv0, libudev1, libbsd0, zlib1g, liblzma5`; verify each package name exists in Ubuntu resolute before finalizing).
  - Add compat libs from `$R` to Ubuntu stage: libxml2.so.2(.9.14), libcamera.so.0.4(.0), libcamera-base.so.0.4(.0), libcdsprpc.so.1(.0.0) with soname symlinks; create `/usr/lib/<bn>` mirrors consistent with verification; keep `99-camx-qti.conf`, modules, services, postinst.
  - Build both debs in parallel (run two dpkg-deb jobs concurrently, wait both; die if either fails).
  - Verification: Debian control unchanged; Ubuntu control version/depends; Ubuntu unpack contains compat libs and all required files; no Debian filename/content drift; `SHA256SUMS` has both; README/VERIFICATION/skill mention dual build.
  - Run `./build-debs.sh` with existing env (R=1.7 rootfs, S=SDK flash rootfs, BOARD_KERNEL_REV=20quecpih1; standalone defaults fetch/build kernels if needed; use existing env like previous builds) and confirm 2 debs.
  - Copy ONLY Ubuntu deb to `/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK/ubuntu/debs/camx-camera_${CAMERA_PKG_VER}+ubuntu26.04_arm64.deb`; do not modify SDK scripts. Report artifact sizes/sha and commands.
- No git commit/push.

## Worker B (ubuntu-camx-integrate) — owns SDK `ubuntu/` scripts only (+ `ubuntu/debs/README.md`)
- Read: `AGENTS.md`, `log/2026-12-24-ubuntu-rootfs-feasibility/PLAN.md`, `ubuntu/build-rootfs.sh`, `ubuntu/build-rootfs-inner.sh`, current `build-firmware-ubuntu.sh`, `boards/quectel-pi-h1/board.env`, existing `ubuntu/debs/` convention (new). Do NOT edit `build-firmware.sh`, `debian/recipes/*`, `tools/*.sh`, `board.env`, `quectel_build/compile/build.sh`, or Debian out/artifacts.
- `ubuntu/build-rootfs.sh`:
  - Require Ubuntu camx deb at `$SDK/ubuntu/debs/camx-camera_*+ubuntu26.04_arm64.deb` (glob, exactly one; derive version via `dpkg-deb -f`).
  - Build isolated generated repo under `$UBUNTU_OUT/apt-repo` (or similar outside rootfs): symlink all `*.deb` from shared `$UBUNTU_DEB_REPO` EXCEPT `camx-camera_*.deb`, plus the Ubuntu camx deb; regenerate `Packages`/`Packages.gz` with `dpkg-scanpackages`; mount this repo read-only as `/repo` (keep `$UBUNTU_DEB_REPO` untouched). Do not modify Debian `out/quectel-pi-h1/local-repo`.
  - Pass `CAMX_UBUNTU_VERSION` env to inner script.
- `ubuntu/build-rootfs-inner.sh`:
  - Add `ocl-icd-libopencl1` to PKGS.
  - Add `"camx-camera=${CAMX_UBUNTU_VERSION}"` to PKGS; apt install picks Ubuntu version from `/repo`.
  - Replace old `camx-camera must not be installed` assertion with installed-version check (`dpkg-query ... camx-camera == CAMX_UBUNTU_VERSION`), verify key files (`usr/bin/qmmf-cam`, `usr/bin/cam-server`, `usr/bin/camx-v4l2-bridge`, `etc/systemd/system/cam-server.service`, `lib/modules/$KVER/updates/camera/camera_qcm6490.ko`, `lib/modules/$KVER/extra/v4l2loopback.ko`, `usr/lib/aarch64-linux-gnu/libxml2.so.2`, `libcamera.so.0.4`, `libcamera-base.so.0.4`), and no Debian camx version present in `/repo`.
  - Keep all existing fixes: no precreated user, 00-msm.conf, firmware, locale, timesyncd, qbootctl mask; do NOT add GIS masks (reverted per user).
  - Add `ubuntu/debs/README.md` for the Ubuntu deb origin/hash/rebuild.
- Wait for Ubuntu deb to exist (Worker A copies it); then run `./build-firmware-ubuntu.sh quectel-pi-h1`, verify rootfs.tar contains camx files/packages, update `log/2026-12-24-ubuntu-rootfs-feasibility/impl.md`; do not flash.
- No git commit/push; report concise summary and log path.
- Lead later reviews both diffs, re-runs cheap checks, flashes board and verifies camera.

## Rules
- English files/comments, comments <=2 lines, surgical edit, preserve Debian behavior/artifacts, explicitly mark unverified.
