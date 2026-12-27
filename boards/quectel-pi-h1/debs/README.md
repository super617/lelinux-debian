# Prebuilt debs for Quectel Pi H1

`tools/build-vendor-debs.sh` validates and publishes every `*.deb` in this
directory into `out/quectel-pi-h1/local-repo/` via `repo_put`, so the rootfs
build installs it through the local apt repository.

## Current 22quecpih1 revision

`BOARD_KERNEL_REV=22quecpih1` includes:
- kernel patch `boards/quectel-pi-h1/kernel/patches/0021-mmc-reject-request-when-host-suspended.patch`
  (SDHCI/MMC suspended-host guard: core/SDHCI reject requests with `-ESHUTDOWN`
  before MMIO/retry while the host is runtime-suspended; SHA-256
  `4b8e3e6921c408d1c9949ce5ba36c168d2d6a1aa9d1b4b07f8a12285a8ff4fdb`);
- qcacld production suspend/resume hardening in 9 files (`hif.h`, `hif.c`,
  `hif_internal.h`, `hif_scatter.c`, `wlan_hdd_cfg80211.c`, `wma.c`, `wma.h`,
  `vos_sched.h`, `vos_sched.c`): full non-WoW HDD/WMA PDEV suspend/resume path,
  TLSHIM/MC generation/lock suspend-resume handshake, suspend gate/inflight
  accounting for all SDIO/MMC paths, `HIFSetMboxSleep` error propagation, and
  `io_fault` recovery;
- rootfs sleep drop-in
  `boards/quectel-pi-h1/rootfs/etc/systemd/sleep.conf.d/10-deep-only.conf`
  (`[Sleep] SuspendState=mem`, sha256
  `f2e8aa0a03c1e5a619ed3d6b480d1f9f86e92e6072e1c10f0abd387e7017fea6`);
- camera debs rebuilt for `22quecpih1` with the unchanged camera module
  `8b29a45dfa81dac4085a7f81b4852a70f5cb21f379b990acf090bcfe0d575e54`
  (camera source/module unchanged from H1 `e94d18c`).

### Published artifacts (exact paths and SHA-256)

| Artifact path | Size (bytes) | SHA-256 |
|---|---:|---|
| `out/quectel-pi-h1/local-repo/linux-image-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-22quecpih1_arm64.deb` | 32747668 | `648cac6a4357b9cd1cf062a586f7e07aba703b51e54b7a20d311cdc8777cb770` |
| `out/quectel-pi-h1/local-repo/linux-headers-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-22quecpih1_arm64.deb` | 10082376 | `2c820d6ba3e56fd2a13b1753486feeb5abb4de155acf7e46f909466ad6d77a96` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-kmod-wlan_7.2.0-qcom-next-20260826-22quecpih1_arm64.deb` | 24439978 | `3d75b70a86329f7243831c2905a1ce1af96054677ff6f4c0c7ea5a5fbc30900b` |
| `out/quectel-pi-h1/local-repo/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-22quecpih1_arm64.deb` | 92662916 | `1557514189eb803fd236778d4165801179cc9b02892fd4383e38d8021e1a1a36` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-kmod-goodix-ts_7.2.0-qcom-next-20260826-22quecpih1_arm64.deb` | 228850 | `c219146b1386c4368e9d6ad31b5d60e1f49b974149ba61a7b21338cfae60c0ba` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-kmod-hdmi-codec-alias_7.2.0-qcom-next-20260826-22quecpih1_arm64.deb` | 92562 | `27917b22e12d11c8ea4797159f52ab63dfdc2c31d849a41564a5ccd7e27499ea` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-kmod-yt6801_7.2.0-qcom-next-20260826-22quecpih1_arm64.deb` | 1302942 | `b55a4e51058c65b7ea9e95fb4374788715b83eb64e550df9976d8072a599ba5d` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-vendor_18+7.2.0-qcom-next-20260826-22quecpih1_arm64.deb` | 549146 | `f4f77eab6fe127a428695efd356358a9598c61417d53545ceb9ac8ec658a2e66` |
| `boards/quectel-pi-h1/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-22quecpih1_arm64.deb` | 92662916 | `1557514189eb803fd236778d4165801179cc9b02892fd4383e38d8021e1a1a36` |
| `ubuntu/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-22quecpih1+ubuntu26.04_arm64.deb` | 94192388 | `6c10a7cb22572cb0e3dfa89a9d5a171f28e6a695598bcd5af7f7fbebf129b09e` |

Module hashes in the 22 artifacts: `wlan.ko`
`b2861fc388adf7875fcd3ad4db97fdee1d3d70dd2f732fdee28991b433395e44` (built,
staged, in-deb, and in `flash/rootfs` identical); `camera_qcm6490.ko`
`8b29a45dfa81dac4085a7f81b4852a70f5cb21f379b990acf090bcfe0d575e54`.

| File | Package / version | SHA-256 |
|---|---|---|
| `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-22quecpih1_arm64.deb` | `camx-camera` `1.7.0+1.0.13+7.2.0-qcom-next-20260826-22quecpih1` (`arm64`) | `1557514189eb803fd236778d4165801179cc9b02892fd4383e38d8021e1a1a36` |

- Previous revision (superseded, do not cite as current):
  `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-21quecpih1_arm64.deb`
  sha256 `dd8ca8b9f76bc8b41503935bb86b134b9229e461c8d22c958f1bdd9bfd86c9ba`.
- Origin: built by `H1-QCS6490-CAMX` `build-debs.sh` from the Quectel Pi
  QCLinux 1.7 rootfs for the QCS6490 Debian 13 image; this revision
  (`22quecpih1`) repackages the unchanged camera module for the 22 kernel
  revision (close-path fix and CDM/CPAS/LRME teardown fix from 21 retained).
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
- Production board validation (2026-12-27, Debian `22quecpih1` image):
  - production image flashed (`out/quectel-pi-h1/flash/efi.img` and
    `system-small.img`); booted kernel `7.2.0-qcom-next-20260826 #22quecpih1`;
  - 3-frame `/dev/video10` capture valid: `f0` black (expected bridge initial
    frame), `f1` mean `139.1` / `253` unique values, `f2` mean `146.9` / `254`
    unique values;
  - WLAN loaded; `wpa_cli -i wlan0 scan_results` returned APs after 150+ deep
    resume cycles;
  - production stress run `prod_long2` (loglevel 4, `SuspendState=mem`) reached
    at 2026-12-27 07:28 UTC `real_deep_ok=154`, `real_deep_fail=0`,
    `suspend_stats` success `161` / fail `0`, with `0` SError/panic/Oops and
    `0` A2 suspend/reject/drain-timeout/recovery errors; the 4 h soak was still
    running at report time;
  - earlier diagnostic runs with loglevel 8 / `no_console_suspend` showed
    ~35% PSCI `-EOPNOTSUPP (-95)` aborts; at loglevel 4 production currently
    shows `0`. The PSCI `-95` mechanism is not fixed; loglevel 4 is a
    mitigation.
- Real-deep-cycle counting harness (documented fix): the old
  `board_campaign.sh` treated `RESUME_OK`/`systemctl suspend` success as a deep
  cycle even when systemd-sleep failed with PSCI `-95` (old A2 arm: 125 logged
  cycles were only 80 real deep + 45 aborts, despite `FAIL=0`). The corrected
  harness reads kernel `/sys/power/suspend_stats/{success,fail,last_failed_errno}`
  before and after actual resume, counts `REAL_DEEP_OK`/`REAL_DEEP_FAIL` from
  kernel deltas, writes per-cycle `deep_result.txt` and `metrics.csv`, marks
  invalid cycles (`invalid_cycles.txt`), and supports `STRICT_DEEP=1` to stop
  on the first non-deep/invalid cycle.
- Diagnostic kernel features still built into the image: ramoops at
  `0xb0000000` (1 MiB), `CONFIG_PSTORE_RAM/CONSOLE/PMSG/FTRACE`,
  `CONFIG_PM_DEBUG`, CMDLINE `pm_debug_messages no_console_suspend`; pstore
  archives at `/var/lib/systemd/pstore/console-ramoops-0`. Earlier 21-build
  evidence: deep `-EBUSY` fell back to s2idle and reset during that path
  (`Reset by PSHOLD`, no panic/Oops, pstore 219793 bytes); the deep-only
  drop-in now prevents that fallback.
- Memory residual: four non-draining group-2 libudev listener sockets
  (`gnome-software`, `localsearch-3`, `gvfs-udisks2-volume-monitor`,
  `gvfsd-metadata`), each ~8 MiB cap, bounded ~14 MB; 60 reload rounds after a
  clean udev restart showed flat `SUnreclaim`. Not a camera driver leak;
  listener-close/drain A/B remains unverified.
- Residuals (do not claim clean): the 4 h `prod_long2` soak had not finished
  / 24 h soak not completed at report time; `gnome-shell` grew ~+50 MiB
  private anonymous over 125 A2 cycles vs A0 +4 MiB (leading hypothesis:
  WLAN/NM D-Bus churn, unproven; `kmalloc-rcl-96` slab growth confounded by an
  `adsprpcd` restart storm after cycle 85); PSCI `-95` mechanism not fixed;
  CAM-SYNC `accessing an uninitialized sync obj` intermittent residual;
  Ubuntu deb not board-validated; a single camera frame appearing black is
  expected (bridge initial frame, need 3-frame capture to validate); listener
  close/drain A/B unverified.
- Exact kernel dependency: `linux-image-7.2.0-qcom-next-20260826 (=
  7.2.0-qcom-next-20260826-22quecpih1)`. `PREBUILT_DEBS_REQUIRE_KERNEL=yes`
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
