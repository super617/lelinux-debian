# 25 — On-board reflash and snapctl on-demand switch verification (PASS)

- Date: 2027-01-01 (UTC)
- Role: teammate `snapverify` (task #28).
- Verdict: **PASS** — reflashed the task #27 image (`VENDOR_VER=24`,
  `snapctl/snap` naming, no first-boot auto conversion), first boot stayed on
  the stock btrfs top-level, `snapctl init` converted on demand, and
  backup/snapshot/rollback/delete all worked on hardware. Committed (not
  pushed).
- Evidence: `log/2026-12-29-quectel-ota-btrfs/board-run3/`.

## Stage A — reflash

### Pre-flight

- Serial `/dev/ttyUSB1` was idle (no capture holding it). The board did not
  answer on serial at first (powered socket `on` per HA, no adb, no 05c6 USB
  device). Power-cycled via HA entity
  `switch.cuco_cn_269115563_cp1_on_p_2_1`: off -> verified `off` -> 16 s ->
  on -> verified `on`. Board booted and serial console became responsive
  (`board-run3/serial-01-powercycle.log`).
- Pre-flash state (`board-run3/preflash-state.txt`,
  `serial-02-preflash-session.log`): old image kernel
  `7.2.0-qcom-next-20260826 #26quecpih1`, root
  `subvol=/@system` (ID 256), `@backup` (ID 258), `/etc/default/quectel-ota`,
  `/usr/sbin/ota_run`, `quectel-ota-boot.service`,
  `quectel-ota-init.service`, `/var/lib/quectel-ota/current.efi`, no
  `/ota-meta` inside the subvol.
- Flash assets (`out/quectel-pi-h1/flash/`, built 2027-01-01 08:34):
  `efi.img` 536870912 B, `system-small.img` 12884901888 B, `rawprogram0.xml`
  with only `efi` and `system` entries (4096-byte sectors). No patch/GPT write.

### Flash

1. Entered EDL over serial: `/sbin/reboot edl`; `lsusb` showed
   `05c6:9008` within 8 s (`board-run3/serial-03-edl-command.log`).
2. `qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml` from
   `out/quectel-pi-h1/flash/` (`board-run3/qdl-flash.log`):
   `efi` and `system` flashed, `QDL_RC=0`. qdl invocations: 1 of 2.
3. First boot (`board-run3/serial-04-boot-b0.log`): kernel
   `7.2.0-qcom-next-20260826 #26quecpih1`; initramfs selector logged
   `snapctl: no current_vol on top-level (first boot); leaving stock mount
   untouched`; reached `debian login:` at ~25 s.

## Stage B — on-board acceptance

| Item | Result | Evidence |
|---|---|---|
| **B0** default first boot does NOT auto switch | **PASS** | `board-run3/b0.txt`, `serial-04-boot-b0.log`, `serial-05-b0-session.log`. At `/proc/uptime` 98.6 s: `findmnt -no FSTYPE,OPTIONS /` = `btrfs ... subvolid=5,subvol=/` (top-level); `snapctl current` = `/`; `snapctl list` = `current_vol: <none>`, `(no subvolumes)`; `btrfs subvolume list /` = empty; `/snap-meta` and `/var/lib/snapctl` do not exist; `command -v ota_run` absent, `snapctl -h` prints Usage; `quectel-ota-init.service could not be found`; `quectel-pi-h1-snap-boot.service` active (exited) with journal `snapctl: root is btrfs top-level; no-op (run 'snapctl init' on demand)`; `systemctl --failed` only `tee-supplicant.service`. Serial log (~100 s capture) contains a single `Linux version` line and no `reboot: Restarting system`: no auto reboot and no auto subvolume creation after >60 s idle. |
| **B1** manual `snapctl init` on demand | **PASS** | `board-run3/b1-init-output.txt`, `b2-verify...`, `serial-06-b1-init-reboot.log`, `serial-07-b1-verify.log`, `b1-verify.txt`. `snapctl init` printed `snapctl: initialized: current_vol=@system, backup=@backup`, `snapctl: rebooting into @system`, then `reboot: Restarting system`; ESP mounted OK (4K FAT). Next boot: `snapctl: booting subvolume @system (attempt 1/3)` / `selected subvolume @system`, reached login. After boot: `findmnt` = `btrfs ... subvolid=256,subvol=/@system`; `snapctl current` = `/@system`; `snapctl list` = `current_vol: @system`, `@backup (backup)`, `@system (current)`; `btrfs subvolume list /` = ID 256 `@system`, ID 257 `@backup`; `/snap-meta` absent inside subvol; `/var/lib/snapctl/current.efi` + `.md5` present; `systemctl --failed` only `tee-supplicant.service`; `/sys/class/drm` contains `card0-HDMI-A-1`; journal shows `snapctl: boot confirmed for @system`. The old garbled-cmdline auto-reboot anomaly from run 2 did not reproduce. |
| **B2** backup / snapshot / rollback / delete | **PASS** | `board-run3/b2-setup.txt`, `b2-verify-vtest.txt`, `b2-rollback-system-setup.txt`, `b2-verify-system-cleanup.txt`, `serial-09..14-*.log`. `snapctl backup` = `backup refreshed: @backup <- @system`. Snapshot `@vtest` created from `@system` via top-level mount. `snapctl rollback @vtest` wrote UKI to `/boot/efi/EFI/Linux/linux-qcm6490-idp.efi` (md5 `e3d6edf8c585e26193a6987259969d6c`), set `current_vol=@vtest`, and did NOT reboot (uptime 116.87 s -> 117.50 s). Manual reboot: `booting subvolume @vtest (attempt 1/3)`, `selected subvolume @vtest`; after boot `findmnt` = `subvol=/@vtest`, `snapctl current` = `/@vtest`, `snapctl list` = `@vtest (current)`, journal `boot confirmed for @vtest`. `snapctl rollback @system` (no auto reboot) -> reboot -> `subvol=/@system`, `snapctl current` = `/@system`, journal `boot confirmed for @system`. `snapctl delete @vtest` = `deleted @vtest`; final `snapctl list` only `@backup (backup)` / `@system (current)`; `btrfs subvolume list /` only ID 256 `@system` and ID 258 `@backup`. Top-level `snap-meta` contains only `current_vol` = `@system` (no `boot_attempts` / `boot_fail_vol`). `systemctl --failed` only `tee-supplicant.service`. |

Notes:
- Boot log prints `Unknown kernel command line parameters "rcu_nocbs=0-7
  kasan=off", will be passed to user space.` — a benign kernel 7.2 warning, not
  the run-2 garbled cmdline (the kernel still booted the requested subvolume).
- Device has no `adb`; all interaction was over serial root shell
  (`root`/`debian`).

## Stage C — commit

Performed only after B0/B1/B2 all PASS. See `26-commit.md` for the commit hash,
staged file list and post-commit status.
