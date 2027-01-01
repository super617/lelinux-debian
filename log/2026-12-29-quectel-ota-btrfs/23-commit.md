# 23 — Commit record (task #24)

- Date: 2026-12-31 (UTC)
- Commit: `9b44f801ac1e06f3e6d167c100d1762ab178efb9` (`main`), not pushed.
- Title: `debian-sdk: btrfs default rootfs, Stage 2 snapshot OTA, 4K ESP and flexible camx kernel dependency`
- Stat: 81 files changed, 25710 insertions(+), 53 deletions(-)
  (summary: `git show --stat HEAD` or `git show --stat 9b44f80`).

## What was committed

- Rootfs selection and btrfs support: `config.env`, `tools/lib.sh`,
  `build-firmware.sh`, `tools/make-flash-image.sh`, `tools/update-rootfs.sh`,
  `tools/build-vendor-debs.sh`, `debian/recipes/rootfs.yaml`,
  `quectel_build/compile/build.sh`, `boards/quectel-pi-h1/kernel/board.config`,
  `boards/quectel-pi-h1/board.env`, `boards/quectel-pi-h1/flash/rawprogram0.xml`,
  `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service`,
  `boards/quectel-pi-h1/rootfs/usr/sbin/quectel-pi-h1-grow-rootfs`.
- Stage 2 snapshot OTA: `boards/quectel-pi-h1/rootfs/etc/default/quectel-ota`,
  `boards/quectel-pi-h1/rootfs/etc/initramfs-tools/hooks/quectel-ota`,
  `boards/quectel-pi-h1/rootfs/etc/initramfs-tools/scripts/local-top/quectel-ota`,
  `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-ota-{init,boot}.service`
  + wants symlinks, `boards/quectel-pi-h1/rootfs/usr/lib/quectel-ota/ota-initramfs`,
  `boards/quectel-pi-h1/rootfs/usr/sbin/ota_run`.
- Kernel-dependent prebuilt deb: `boards/quectel-pi-h1/debs/` (25 deb removed,
  26 deb added — git recorded as rename, 95%; README updated),
  `boards/quectel-pi-h1/sources/atcid/build.sh` (fallback revision only).
- Skills: `skills/vendor-packaging/SKILL.md`, `skills/atci-factory-debug/SKILL.md`.
- Logs: `log/2026-12-29-quectel-ota-btrfs/` 01..22, `board-run/` and
  `board-run2/` evidence (all files < 1 MB; `.log` files force-added past the
  `*.log` ignore rule).

## Pre-existing changes kept inside committed files

- `boards/quectel-pi-h1/board.env`: `VENDOR_VER` 19 -> 23 bundles earlier
  task increments 19 -> 21, 21 -> 22, 22 -> 23; `BOARD_KERNEL_REV` 25 -> 26;
  `SYSTEM_GIB` 8 -> 12; `PREBUILT_DEBS_REQUIRE_KERNEL` comment update.
- `boards/quectel-pi-h1/rootfs/usr/sbin/quectel-pi-h1-grow-rootfs` and the grow
  unit come from the Stage 1 btrfs rootfs work.

## Excluded from the commit (untouched, still in working tree)

- `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-led.service`,
  `.../multi-user.target.wants/quectel-led.service`,
  `.../usr/sbin/quectel-led-init.sh`
- `boards/quectel-pi-h1/rootfs/usr/sbin/quectel-wifi-country`
- `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`
- `boards/quectel-pi-h1/sources/atcid/{atcid.c,TODO.md}`
- other `log/*` directories/files, `out/`,
  `quectel_build/QSM565DWFPARL1A01_BP01.001_Linux6.6.38_V01/`

Post-commit `git status --porcelain` shows exactly the excluded items above
(verified after commit). This `23-commit.md` is the only post-commit log
addition; it remains untracked so it can record the final hash.
