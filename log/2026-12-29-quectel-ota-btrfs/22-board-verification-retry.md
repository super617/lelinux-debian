# 22 — On-board reflash and Stage 2 verification retry (PASS)

- Date: 2026-12-31 (UTC)
- Role: teammate `boardrun2` (task #24).
- Verdict: **PASS** — flash clean, first-boot conversion succeeded on hardware
  (`quectel-ota-init`), Stage 2 B0–B5 all PASS, commit performed (not pushed).
- Evidence: `log/2026-12-29-quectel-ota-btrfs/board-run2/` (all commands,
  outputs, and serial captures listed below).

## 0. Pre-flight

- Board was powered and reachable on serial `/dev/ttyUSB1` and adb `44afa12f`.
  It ran the previous image from task #22 (kernel `7.2.0-qcom-next-20260826
  #26quecpih1`, still on btrfs top-level with stale `@system`, root UA).
- No stale serial capture held the port; the old `/tmp/serial_capture*` files
  were dead pid files only.
- Flash assets (`out/quectel-pi-h1/flash/`, built by task #23):
  `efi.img` 536870912 B (FAT32, 4096-byte sectors), `system-small.img`
  12884901888 B (12 GiB btrfs), `rawprogram0.xml` identical to
  `boards/quectel-pi-h1/flash/rawprogram0.xml`.
- Pre-flash state: `board-run2/preflash-state.txt`.

## Stage A — reflash

1. Entered EDL via `adb shell '/sbin/reboot edl'`; `lsusb` showed
   `05c6:9008` within 8 s.
2. Flash from `out/quectel-pi-h1/flash`:
   `qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml`
   (`board-run2/qdl-flash.log`): `efi` and `system` flashed, `QDL_RC=0`
   (qdl invocation 1 of 2; only efi+system written, no GPT/patch).
3. First boot (`board-run2/serial-01-boot1.log`, lines 1..~2100):
   - kernel `#26quecpih1`, cmdline from new UKI correct;
   - initramfs: `quectel-ota: no current_vol on top-level (first boot); leaving
     stock mount untouched`;
   - `quectel-ota-init.service` ran, staged the ESP UKI (4K FAT mounted OK),
     created `@system` + `@backup`, wrote `current_vol=@system`, and rebooted
     (`reboot: Restarting system`).

**Anomaly observed on the auto-reboot immediately after first-boot init**
(recorded, root cause not established): the second kernel boot received a
garbled kernel command line (kernel printed `Unknown kernel command line
parameters`; initramfs dropped to `No root device specified` → `(initramfs)`
shell). The ESP UKI on board was verified intact (md5
`edc833fdf33bbf877889c80f7e7e93b6`, identical to host UKI, with the correct
`root=/dev/disk/by-partlabel/system` cmdline). Running `reboot -f` at the
initramfs prompt produced a correct boot: selector logged
`booting subvolume @system (attempt 2/3)`, mounted `@system`, and
`quectel-ota-boot.service` confirmed the boot and cleared attempts. All later
reboots in B1–B5 (5 further boots, including graceful `reboot` from systemd)
had the correct command line and did not reproduce the anomaly.

## Stage B — on-board acceptance (B0–B5)

| Item | Result | Key evidence |
|---|---|---|
| B0 baseline | **PASS** | `findmnt /` = `btrfs ... subvol=/@system`; `ota_run current` = `/@system`; `ota_run list` = `@system (current)`, `@backup (backup)`; `btrfs subvolume list /` = IDs 256 `@system`, 257 `@backup`; `/ota-meta` absent inside subvol; `uname -a` / `/proc/version` = `#26quecpih1`; `os-release` Debian 13 trixie; `df -h /` = 116G size / 109G avail; `systemctl --failed` only `tee-supplicant.service`; `quectel-ota-init` no-op + `quectel-ota-boot` `boot confirmed for @system`; `/sys/class/drm` has `card0-HDMI-A-1`. Files: `board-run2/b0-baseline.txt`, `b0-journal-top.txt`, `b0-early-state.txt`. |
| B1 boot confirmation | **PASS** | Rebooted once (`adb shell 'sync; reboot'`); kernel cmdline correct, `quectel-ota-boot` logged `boot confirmed for @system`; top-level `ota-meta` contains only `current_vol=@system`, no `boot_attempts` / `boot_fail_vol`. Files: `board-run2/b1-after-reboot.txt`, `b1-topmeta.txt`, `serial-03-b1-reboot.log` (partial: two capture readers raced during this boot; board state evidence is complete). |
| B2 restore_flag injection | **PASS** | `ota_run backup` refreshed `@backup`; `@vtest` snapshot of `@system` with `restore_flag`, atomic `current_vol=@vtest` (`b2-setup.txt`). Serial: `restore_flag present in @vtest; selecting recovery subvolume` → `selected subvolume @backup` → boot from `@backup`, boot-confirm restored `@vtest`, rebooted → `booting subvolume @vtest (attempt 1/3)` → login. Verify (`b2-verify.txt`): `current=/@vtest`, `ota_run list` has `@backup`, `@system`, `@vtest (current)`, no `/restore_flag`, `tee-supplicant` only failed unit, DRM OK, top-level `ota-meta` only `current_vol=@vtest`. File: `serial-04-b2-restore.log`. |
| B3 3-attempt threshold | **PASS** | Created `@vtest2` snapshot of `@system`, removed only `@vtest2/sbin/init`, set `current_vol=@vtest2` (`b3-setup.txt`). Serial (`serial-05-b3-threshold.log`): boot attempt 1/3 → run-init failed → dropped to shell on broken root (`attempts=1`); manual `reboot -f` → attempt 2/3 → shell (`attempts=2`); manual `reboot -f` → `boot attempts threshold reached for @vtest2 (attempts=2 threshold=3); marking failed` → `fallback: boot attempts exceeded for @vtest2` → `selected subvolume @backup`; boot-confirm rebuilt `@vtest2` from `@backup` and rebooted (`reboot: Restarting system`) → `booting subvolume @vtest2 (attempt 1/3)` → login. Verify (`b3-verify.txt`): `current=/@vtest2`, `/sbin/init` symlink restored, no `/restore_flag`, `tee-supplicant` only failed unit, `ota-meta` only `current_vol=@vtest2` (no `boot_attempts` / `boot_fail_vol`). |
| B4 manual rollback | **PASS** | `ota_run rollback @system` wrote ESP UKI md5 `edc833fdf33bbf877889c80f7e7e93b6` (same as `@system/var/lib/quectel-ota/current.efi` and `.md5`), set `current_vol=@system` (`b4-setup.txt`). Reboot (`serial-06-b4-rollback.log`): `booting subvolume @system (attempt 1/3)` → login; `boot confirmed for @system`; verify (`b4-verify.txt`): `current=/@system`, DRM present, `tee-supplicant` only failed unit. |
| B5 cleanup | **PASS** | `ota_run delete @vtest` and `@vtest2` succeeded (`b5-cleanup.txt`). Final: `@system` mounted (`subvol=/@system`), subvolumes exactly `@system` (ID 256) and `@backup` (ID 258), `current_vol=@system`, no `boot_attempts` / `boot_fail_vol`, `systemctl --failed` only `tee-supplicant.service`. |

## Stage C — commit

- `git status --porcelain` and `git diff --stat` before commit saved to
  `board-run2/git-before-commit.txt`; core/other diffs saved to
  `board-run2/git-diff-core.txt` / `git-diff-other.txt`.
- Pre-existing changes kept in files committed here (not introduced by this
  task): `board.env` `VENDOR_VER` context 19→23 includes earlier increments
  19→21, 21→22 (task #13), 22→23 (task #23); `PREBUILT_DEBS_REQUIRE_KERNEL`
  comment update; `BOARD_KERNEL_REV=25→26`, `SYSTEM_GIB=8→12`.
- Excluded from the commit (left untouched in the working tree): LED files
  (`rootfs/etc/systemd/system/quectel-led.service`, its wants symlink,
  `rootfs/usr/sbin/quectel-led-init.sh`), `rootfs/usr/sbin/quectel-wifi-country`,
  `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`,
  `boards/quectel-pi-h1/sources/atcid/{atcid.c,TODO.md}`, unrelated `log/*`
  directories/files, `out/`, and `quectel_build/QSM565DWFPARL1A01_.../`.
- All `board-run2/` serial logs are below 1 MB (largest
  `serial-05-b3-threshold.log` ~497 KB), so all text evidence is committed;
  `serial-preprobe.bin` and `serial-probe.txt` are empty placeholder probes.
- Commit hash/stat and post-commit status are recorded in `23-commit.md`
  (written after the commit; remains an untracked log record).

## Unverified / notes

- Root cause of the one-off garbled kernel command line on the first
  auto-reboot after first-boot init is not established; the UKI/ESP was intact
  and 5 subsequent reboots (B1–B4, including graceful systemd reboots) were
  normal. Worth monitoring on future cold-flash/first-boot runs.
- Camera function with the rebuilt `camera_qcm6490.ko` was not exercised in
  this task (module metadata was verified in `17-camx26-full-build.md`).
- Board clock in journal shows stale date (Apr 2026) while host date is
  2026-12-31; not a Stage 2 issue.
