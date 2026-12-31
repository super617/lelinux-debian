# Prebuilt debs for Quectel Pi H1

`tools/build-vendor-debs.sh` validates and publishes every `*.deb` in this
directory into `out/quectel-pi-h1/local-repo/` via `repo_put`, so the rootfs
build installs it through the local apt repository.

## Current 26quecpih1 revision

`BOARD_KERNEL_REV=26quecpih1` keeps every 25quecpih1 change; the `camx-camera`
prebuilt deb was rebuilt for `26quecpih1` from the unchanged CamX 1.0.13 driver
source (`camera_qcm6490.ko` srcversion `CB82F67930E138A19CCEC40`, vermagic
`7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64`) and then repacked at
the same version without rebuilding the module to relax its kernel dependency
from `=` to `>=`; the 25 deb was removed from this directory.

| Artifact path | Size (bytes) | SHA-256 |
|---|---:|---|
| `boards/quectel-pi-h1/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb` | 92738440 | `83e651f6f18fce9c503a0b26887268b5564cbb54132f94f4fdf48941ff932fa3` |

Kernel dependency: `linux-image-7.2.0-qcom-next-20260826 (>=
7.2.0-qcom-next-20260826-26quecpih1)`. The flexible floor means bumping
`BOARD_KERNEL_REV` alone no longer requires rebuilding this deb; rebuild only
when `KVER` changes or the kernel ABI breaks `camera_qcm6490.ko`. Evidence:
`log/2026-12-29-quectel-ota-btrfs/17-camx26-full-build.md` and
`log/2026-12-29-quectel-ota-btrfs/18-flexible-kernel-dep.md`. The 25/24/23quecpih1
sections below are historical; the `quectel-pi-h1-atci` fallback default in
`boards/quectel-pi-h1/sources/atcid/build.sh` is `1.0.0+26quecpih1`.

## Previous 25quecpih1 revision (superseded)

`BOARD_KERNEL_REV=25quecpih1` keeps every 24quecpih1 change and adds the qcacld
regulatory-domain log suppression for the bogus AP Country IE `"XX"`:
- `boards/quectel-pi-h1/kmods/src/qcacld/CORE/SERVICES/WMA/regdomain.c`:
  `regdmn_map_country_to_vos_regdmn()` returns `REGDOMAIN_COUNT` unchanged; the
  unknown-country failure line uses `WMA_LOGW` trace instead of `adf_os_print`;
- camera deb rebuilt for `25quecpih1` from the unchanged CamX 1.0.13 driver
  source (`camera_qcm6490.ko` srcversion `CB82F67930E138A19CCEC40`, vermagic
  `7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64`); the 24 deb was
  removed from this directory.

| Artifact path | Size (bytes) | SHA-256 |
|---|---:|---|
| `boards/quectel-pi-h1/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-25quecpih1_arm64.deb` | 92740222 | `631ed85b71e339e77caa030b9b7eb72521fd38644bdfc5a51ce8cd0a43c8248e` |

Exact kernel dependency: `linux-image-7.2.0-qcom-next-20260826 (=
7.2.0-qcom-next-20260826-25quecpih1)`. Evidence and on-board status:
`log/2026-12-29-regdmn-1.7-port/README.txt`. The 24/23quecpih1 sections below
are historical; the `quectel-pi-h1-atci` fallback default in
`boards/quectel-pi-h1/sources/atcid/build.sh` is `1.0.0+25quecpih1`.

## Previous 24quecpih1 revision (superseded)

`BOARD_KERNEL_REV=24quecpih1` keeps every 23quecpih1 change and adds the WiFi
regulatory-domain fix ported from QCLinux 1.7 commit `d9a6d1dc53`:
- `boards/quectel-pi-h1/kernel/firmware/regulatory.db` (6192 bytes, md5
  `3fa1cfccf9d124208c61fe0a1aa7c948`) and `regulatory.db.p7s` (1085 bytes, md5
  `b7a38b75bec3993d22881087eeda908d`) copied verbatim from 1.7 into the kernel
  tree and embedded with `CONFIG_EXTRA_FIRMWARE="regulatory.db regulatory.db.p7s"`,
  `CONFIG_EXTRA_FIRMWARE_DIR="firmware"`;
- `CONFIG_CFG80211_REQUIRE_SIGNED_REGDB=n` and
  `CONFIG_CFG80211_USE_KERNEL_REGDB_KEYS=n` in `boards/quectel-pi-h1/kernel/board.config`.
  Evidence and on-board status: `log/2026-12-29-regdmn-1.7-port/README.txt`.
- camera deb rebuilt for `24quecpih1` from the unchanged CamX 1.0.13 driver
  source (`camera_qcm6490.ko` srcversion `CB82F67930E138A19CCEC40`, vermagic
  `7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64`; module sha256
  `035a62fde64dcd926a42f02297b6072eb9686481ececac0def7035e9987bec53`);
  the 23 deb was removed from this directory.

| Artifact path | Size (bytes) | SHA-256 |
|---|---:|---|
| `boards/quectel-pi-h1/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-24quecpih1_arm64.deb` | 92739436 | `5d9c844c126a925f6d1785ec664dfc8110ae3d6bbd43885b28776fa528e871a9` |

Exact kernel dependency: `linux-image-7.2.0-qcom-next-20260826 (=
7.2.0-qcom-next-20260826-24quecpih1)`. The 23quecpih1 tables below are
historical; the `quectel-pi-h1-atci` fallback default in
`boards/quectel-pi-h1/sources/atcid/build.sh` is `1.0.0+24quecpih1`.

## Previous 23quecpih1 revision (superseded)

`BOARD_KERNEL_REV=23quecpih1` includes:
- kernel patch `boards/quectel-pi-h1/kernel/patches/0022-usb-typec-ucsi-add-fct-client-mode.patch`
  (adds the `fct_client` bool module parameter to `typec_ucsi`, forcing
  `USB_ROLE_DEVICE` for factory test mode; verified in
  `linux-image-...-23quecpih1` payload `typec_ucsi.ko` modinfo parms);
- board DTS pwm-fan node (`pwm-fan`, `pwm1`, `cooling-levels`, status okay;
  verified by `dtc` decompile of the 23 kernel deb DTB);
- kernel patch `0021-mmc-reject-request-when-host-suspended.patch`
  (SDHCI/MMC suspended-host guard, retained from 22; SHA-256
  `4b8e3e6921c408d1c9949ce5ba36c168d2d6a1aa9d1b4b07f8a12285a8ff4fdb`);
- qcacld production suspend/resume hardening in 9 files (`hif.h`, `hif.c`,
  `hif_internal.h`, `hif_scatter.c`, `wlan_hdd_cfg80211.c`, `wma.c`, `wma.h`,
  `vos_sched.h`, `vos_sched.c`), retained from 22;
- rootfs sleep drop-in
  `boards/quectel-pi-h1/rootfs/etc/systemd/sleep.conf.d/10-deep-only.conf`
  (`[Sleep] SuspendState=mem`, sha256
  `f2e8aa0a03c1e5a619ed3d6b480d1f9f86e92e6072e1c10f0abd387e7017fea6`);
- board source package `boards/quectel-pi-h1/sources/atcid` built as
  `quectel-pi-h1-atci` `1.0.0+23quecpih1` (AT daemon, factory USB ACM client,
  `fct_done_flag` service gating, adbd gadget wrapper, pwmfan control);
- camera deb rebuilt for `23quecpih1` from the unchanged CamX 1.0.13 driver
  source (`camera_qcm6490.ko` srcversion `CB82F67930E138A19CCEC40`, vermagic
  `7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64`; binary sha256
  `a0bdac758b9a608c0e69034a3de0f58021b9fdc7d6028ca9a0e91f8755c665bb`,
  differs from the 22 build because of the embedded `CAMERA_COMPILE_TIME`).

### Published artifacts (exact paths and SHA-256)

| Artifact path | Size (bytes) | SHA-256 |
|---|---:|---|
| `out/quectel-pi-h1/local-repo/linux-image-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-23quecpih1_arm64.deb` | 32749940 | `d43b404fcdd2ca262c2c017035fafef25548d5a32ee13dd2c232a555bb8d6bec` |
| `out/quectel-pi-h1/local-repo/linux-headers-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-23quecpih1_arm64.deb` | 10081232 | `e919ff95edfb74ab1e14681a955bf245eb37488415c6e8779805dcb61c63d21b` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-kmod-wlan_7.2.0-qcom-next-20260826-23quecpih1_arm64.deb` | 24439984 | `e8aae0c79fae2b09bb66a1e021f34dd07806962bf6cd33741b1e7107cccee1e6` |
| `out/quectel-pi-h1/local-repo/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-23quecpih1_arm64.deb` | 92740308 | `1e5140c9943eb2166993a74842acfa30a06f09e1c0eab0df9494608f829f0afe` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-kmod-goodix-ts_7.2.0-qcom-next-20260826-23quecpih1_arm64.deb` | 228868 | `71c43a84cf02f52a16b85d7a7a8ee35f770d45b55c1b5c39b7b1f8f2bfd8cffc` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-kmod-hdmi-codec-alias_7.2.0-qcom-next-20260826-23quecpih1_arm64.deb` | 92654 | `bdd6f4cf1dec236a22129dfe969af48eb26c8f6f8fe2def82b1af958b1c97e55` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-kmod-yt6801_7.2.0-qcom-next-20260826-23quecpih1_arm64.deb` | 1302926 | `be8e295d62845df71cb0c4138f1c9cd0d3d1f92a8eb6e435317cd20e22cea479` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-vendor_18+7.2.0-qcom-next-20260826-23quecpih1_arm64.deb` | 549148 | `cf84e1b17ebd0f648ff11af76b018d9b11cd155d15a5817d5531f532fbbeaf33` |
| `out/quectel-pi-h1/local-repo/quectel-pi-h1-atci_1.0.0+23quecpih1_arm64.deb` | 13980 | `4769b90366fcb5593be870c8f88695e1ea8c5b939d44740052ee4469ff91e01b` |
| `boards/quectel-pi-h1/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-23quecpih1_arm64.deb` | 92740308 | `1e5140c9943eb2166993a74842acfa30a06f09e1c0eab0df9494608f829f0afe` |

Images from the same build (see `log/2026-12-28-flash-atci-fan-test/build/artifacts.txt`):
- `out/quectel-pi-h1/rootfs.tar` sha256 `a5d1d00ad6a59218fe3c393972e09dcca296095ba2b84f1c33216ddeaf5f0277`
- `out/quectel-pi-h1/linux-quectel-pi-h1.efi` sha256 `6f3ebc4f0501bdd7bfe99c529c19db13d50243411a6fcfde2ac00518f3b3061d`
- `out/quectel-pi-h1/flash/efi.img` sha256 `9405b000fa38d3b61cd82ea488f2e9517f76456a6be046c776d922e975569f22`
- `out/quectel-pi-h1/flash/system-small.img` sha256 `6a321fc27ca06396bc02f98f113db99086370f87d19fda0dcd3b540c3a3baa75`

`rootfs.tar` dpkg status contains `quectel-pi-h1-atci` `1.0.0+23quecpih1`,
`camx-camera` `1.7.0+1.0.13+7.2.0-qcom-next-20260826-23quecpih1`,
`linux-image-7.2.0-qcom-next-20260826` `7.2.0-qcom-next-20260826-23quecpih1`,
all four kmods and `quectel-pi-h1-vendor` at `23quecpih1`.
Not yet board-validated for 23 (unverified; requires flash/test).

| File | Package / version | SHA-256 |
|---|---|---|
| `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-23quecpih1_arm64.deb` | `camx-camera` `1.7.0+1.0.13+7.2.0-qcom-next-20260826-23quecpih1` (`arm64`) | `1e5140c9943eb2166993a74842acfa30a06f09e1c0eab0df9494608f829f0afe` |

- Previous revision (superseded, do not cite as current):
  `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-22quecpih1_arm64.deb`
  sha256 `1557514189eb803fd236778d4165801179cc9b02892fd4383e38d8021e1a1a36`.
- Origin: built by `H1-QCS6490-CAMX` `build-debs.sh` from the Quectel Pi
  QCLinux 1.7 rootfs for the QCS6490 Debian 13 image; this revision
  (`23quecpih1`) repackages the unchanged camera module (1.0.13, same
  `srcversion` and vermagic) for the 23 kernel revision. Module:
  `camera_qcm6490.ko` sha256
  `a0bdac758b9a608c0e69034a3de0f58021b9fdc7d6028ca9a0e91f8755c665bb`,
  srcversion `CB82F67930E138A19CCEC40`, vermagic
  `7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64`, version `1.0.13`.
- Camera fixes retained from 22: close-path fix `cam_mem_mgr_deinit()` no
  longer calls `cam_mem_mgr_close()` / `__cam_mem_mgr_release()` (verified over
  3 stop-after-frame cycles with no refcount underflow WARN); CDM/CPAS/LRME
  teardown fix in `cam_lrme_hw_dev.c`, `cam_lrme_hw_soc.c`,
  `cam_cdm_virtual_core.c`, `cam_cdm_intf.c`, `cam_cpas_hw.c`,
  `cam_cpas_intf.c`. Residual: intermittent CAM-SYNC `accessing an
  uninitialized sync obj`.
- 22 production board validation (historical, untested on 23): 3-frame
  `/dev/video10` capture valid; WLAN scan_results after 150+ deep resume
  cycles; soak `real_deep_ok=154`, `real_deep_fail=0`, 0 SError/panic/Oops.
  Diagnostic features still in image: ramoops at `0xb0000000` (1 MiB),
  `CONFIG_PSTORE_RAM/CONSOLE/PMSG/FTRACE`, `CONFIG_PM_DEBUG`, CMDLINE
  `pm_debug_messages no_console_suspend`; pstore archives at
  `/var/lib/systemd/pstore/console-ramoops-0`.
- Residuals (do not claim clean): PSCI `-EOPNOTSUPP (-95)` mechanism not fixed
  (loglevel 4 mitigation); CAM-SYNC `accessing an uninitialized sync obj`
  intermittent; four non-draining group-2 libudev listener sockets (~14 MB
  bounded); `gnome-shell` growth over A2 cycles unproven; Ubuntu camera deb is
  not updated/shipped in this SDK revision.
- Exact kernel dependency at the time: `linux-image-7.2.0-qcom-next-20260826
  (= 7.2.0-qcom-next-20260826-23quecpih1)`. The validator rule was relaxed to
  a satisfied `linux-image-$KVER` constraint in the 26quecpih1 revision (see
  above); the 23 deb itself was not repacked.
- Rebuild and re-copy this deb whenever the kernel version (`KVER`) changes or
  the kernel ABI breaks the module; a wrong `KVER` or unsatisfied constraint is
  rejected by `tools/build-vendor-debs.sh`.
- This is a temporary drop until a private apt repository for the CamX/Camera
  stack exists. When that repository is available, remove this directory entry
  and stop setting `PREBUILT_DEBS_DIR` in `boards/quectel-pi-h1/board.env`.
- A future fixed version should ship as the same package name with a higher
  Debian version, so `apt upgrade` on the board moves to it normally.
