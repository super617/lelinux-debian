2026-12-16 board refactor: kernel from meta-qcom, debs only, boards/<board>/
==========================================================================

What changed
  Design contract: PLAN.md. Kernel is built locally at the tag meta-qcom pins
  (tools/build-kernel-deb.sh), out-of-tree drivers and board files become debs
  (tools/build-kmods.sh, tools/build-vendor-debs.sh), everything installs from
  out/<board>/local-repo through the recipe's aptlocalrepo, and the QLI kernel
  packages are pinned to -1 (/etc/apt/preferences.d/local-kernel.pref).

Reproduce
  ./fetch-upstream.sh
  ./build-firmware.sh quectel-pi-h1          # kernel ~30 min cold, ~7 min warm
  cd out/quectel-pi-h1/flash && qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml

Build failures hit and fixed on the way
  1. bindeb-pkg: unmet build dependency libssl-dev  -> libssl-dev:arm64 in Dockerfile.kmod
  2. panel-waveshare-dsi.c: lcd_panel_info.h not found -> header also copied to drm/panel/
  3. headers deb: sys/types.h missing (scripts/ rebuilt for arm64) -> libc6-dev:arm64
  Every Dockerfile change bumps the qcs6490-kmod tag (now :4); kmod_image only
  builds a tag that does not exist yet.

Evidence (build/)
  RESULT.md, evidence/*.txt   deb contents, vermagic, rootfs dpkg status, UKI/ESP
  BOARD.md, 7-validation.txt  board 2 (44AFA12F), HDMI LT9611UXD 2560x1440:
    uname -r 7.2.0-qcom-next-20260826 #1quecpih1; linux-image, kmod-yt6801 and
    vendor at -1quecpih1; QLI kernel candidate pinned -1; eth0 up with factory
    MAC; /dev/dri/card0; lt9611uxd "HDMI connected"; GDM up.
  Raw serial/qdl/build *.log files are git-ignored and stay on the build host.
  Board 1 (EBAF82C6) flashed fine but never powered back on after qdl reset
  (no UART output at all); not an image problem.

Known open items
  - WARNING kernel/sched/idle.c:269 do_idle on CPU5 at 3.5 s, once, non-fatal.
    Not compared against the QLI prebuilt kernel yet.
  - systemctl --failed: tee-supplicant (not investigated).
  - /etc/machine-id is filled in rootfs.tar, so all boards share one id.
  - make-flash-image.sh has no default FW_SRC for the firehose programmer.
  - tools/run-debos.sh still defaults to debos-trixie:2, lib.sh says :3.
  - Board names remain in debian/recipes/rootfs.yaml (gis-session path) and
    tools/get-bootaa64.sh.
  - DEBIAN_MODE=pinned not built yet; DSI panel board validation in progress.
