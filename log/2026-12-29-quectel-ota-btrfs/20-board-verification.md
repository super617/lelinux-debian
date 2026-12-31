# 20 — On-board flash and Stage 2 verification (FAIL, blocked at first-boot conversion)

- Date: 2026-12-31 (UTC)
- Role: teammate `boardrun` (task #22).
- Verdict: **FAIL / BLOCKED** during Stage A first boot. The images flashed
  cleanly and the kernel booted, but `quectel-ota-init.service` failed on the
  first boot, so Stage 2 did not convert the rootfs. Stage B tests B0–B5 were
  not completed and **no commit was made** (per task rule: stop on failure,
  keep evidence, do not commit).
- Raw serial/diagnostic logs: `log/2026-12-29-quectel-ota-btrfs/board-run/`.

## 1. Stage A — board control and flash (PASS)

1. Pre-existing `/dev/ttyUSB1` owner was an old capture
   (`PID 2605240 python3 /tmp/serial_capture_usb1.py`); it was killed.
2. Board was powered through HA entity
   `switch.cuco_cn_269115563_cp1_on_p_2_1`: state was `on`; turned `off`,
   verified `off`, waited ~15 s, turned `on`, verified `on`.
3. Serial boot captured (`board-run/serial-01-boot.log`, 15 KB). The pre-flash
   system was an older image with `console=ttynull` in cmdline, so serial had
   no post-UEFI output; adb (`44afa12f`) was present and worked.
4. Pre-flash state via adb:
   - `uname -a`: `Linux quectelpi 6.6.116-qli-1.7-ver.1.1 ... aarch64`
   - `/proc/cmdline`: `root=/dev/disk/by-partlabel/system rw rootwait console=ttynull ...`
   - `findmnt -no FSTYPE,OPTIONS /`: `btrfs rw,relatime,ssd,discard=async,space_cache=v2,subvolid=5,subvol=/`
5. Entered EDL from adb root (`uid=0`):
   `adb shell '/sbin/reboot edl'`; `lsusb` showed
   `05c6:9008 Qualcomm, Inc. Gobi Wireless Modem (QDL mode)`.
6. Flash from `out/quectel-pi-h1/flash/` as non-root (USB node
   `crw-rw-rw- root plugdev`), full output saved in `board-run/qdl-flash.log`:

```
Flashing device (PID 0x9008, serial: 44AFA12F)
Sahara: sending prog_firehose_Qcm6490_ddr.elf (1040384 bytes)
waiting for Firehose programmer...
flashed "efi" successfully at 174762kB/s
flashed "system" successfully at 167772kB/s
QDL_RC=0
```

Only `efi` + `system` were written (rawprogram0.xml); no GPT/patch write.
qdl budget used: 1 of 2.

7. New UKI booted and produced full serial console output
   (`board-run/serial-02-edl-boot.log`, 143 KB), cmdline includes
   `console=tty0 console=ttyMSM0,115200n8 earlycon ...` from the new UKI.

## 2. Stage A result — first boot FAILED at `quectel-ota-init.service`

Serial log key lines (`board-run/serial-02-edl-boot.log`):

```
[    0.000000] Linux version 7.2.0-qcom-next-20260826 (build@sdk) ... #26quecpih1 SMP PREEMPT Thu Dec 31 12:31:05 UTC 2026
[    7.858632] quectel-ota: no current_vol on top-level (first boot); leaving stock mount untouched
[   15.782412] FAT-fs (sda1): logical sector size too small for device (logical sector size = 512)
...
[FAILED] Failed to start quectel-ota-init.service - Initialize quectel OTA btrfs subvolumes on first boot.
...
[  OK  ] Finished quectel-ota-boot.service - Confirm quectel OTA boot or restore from backup subvolume.
...
Debian GNU/Linux 13 debian ttyMSM0
debian login:
```

The initramfs selector worked as designed on first boot (no `current_vol`, left
top-level mounted), systemd came up on the top-level root, then the init
service failed mounting the ESP.

### 2.1 Primary failure: vfat cannot mount a 512-byte-sector ESP on 4K-logical-block UFS

`journalctl -b -u quectel-ota-init --no-pager -l` (board, `serial-03-diagnose.log`):

```
Apr 13 19:38:11 debian systemd[1]: Starting quectel-ota-init.service - Initialize quectel OTA btrfs subvolumes on first boot...
Apr 13 19:38:11 debian ota_run[893]: mount: /boot/efi: can't read superblock on /dev/sda1.
Apr 13 19:38:11 debian ota_run[893]:        dmesg(1) may have more information after failed mount system call.
Apr 13 19:38:11 debian ota_run[786]: ota_run: error: failed to mount ESP /dev/disk/by-partlabel/efi at /boot/efi
Apr 13 19:38:11 debian systemd[1]: quectel-ota-init.service: Main process exited, code=exited, status=1/FAILURE
```

Comparison and root cause:

- `cat /sys/block/sda/queue/logical_block_size` = **4096**;
  `physical_block_size` = 4096.
- `blkid /dev/sda1`: `LABEL_FATBOOT="efi" ... TYPE="vfat"`, so the partition is
  valid FAT32.
- Host `fsck.vfat -vn out/quectel-pi-h1/flash/efi.img`:
  `512 bytes per logical sector`, `4096 bytes per cluster` (mkfs.vfat default
  in `tools/make-flash-image.sh:148`: `mkfs.vfat -F 32 -n efi "$EFI_IMG"`).
- Kernel source `out/quectel-pi-h1/kernel/src/fs/fat/inode.c:1630-1634`:

```c
if (logical_sector_size < sb->s_blocksize) {
        fat_msg(sb, KERN_ERR, "logical sector size too small for device"
               " (logical sector size = %u)", logical_sector_size);
        goto out_fail;
}
```

  `sb_min_blocksize(sb, 512)` is raised to the 4096-byte device logical block
  size, so a FAT BPB with 512-byte logical sectors is rejected. This is a new
  kernel 7.2 behavior on this UFS setup; the previous 6.6 vendor kernel image
  never mounted `/boot/efi` in this test.

- Control experiment on the same booted board (`serial-04-fat4k-test.log`):
  create a 40 MiB image, `mkfs.vfat -F 32 -S 4096`, then
  `mount -t vfat -o loop /tmp/tfat.img /mnt/tfat` -> `mkfs_rc=0`, `mount_rc=0`,
  `findmnt`: `vfat rw,...`. So the running kernel can mount a 4K-sector FAT.

### 2.2 Secondary finding: failed init leaves `@system` behind and no `init_failed` marker

Observed state after the failed boot (`serial-03-diagnose.log`):

- `findmnt -no FSTYPE,OPTIONS /`:
  `btrfs rw,noatime,ssd,discard=async,space_cache=v2,subvolid=5,subvol=/`
  (still top-level, as expected because conversion did not finish).
- `btrfs subvolume list /`: `ID 256 gen 14 top level 5 path @system` —
  the partially created `@system` subvolume was left behind.
- `ls -la /ota-meta`: empty; no `init_failed` file.
- `ota_run current` -> `/`; `ota_run list` ->
  `current_vol: <none>` and `@system` only (no `@backup`).
- `journalctl -b -u quectel-ota-boot`:
  `ota_run[978]: ota_run: root is btrfs top-level; leaving first-boot init to quectel-ota-init`.

Cause in `boards/quectel-pi-h1/rootfs/usr/sbin/ota_run`: `sync_esp_uki_to_state_dir`
calls `mount_esp`, which calls `die` (`exit 1`) on mount failure. Because the
`exit 1` terminates the script before returning, the caller's
`sync_esp_uki_to_state_dir ... || init_mark_failed ...` never runs; therefore
`/ota-meta/init_failed` is not written and the `@system` subvolume is not
cleaned up. On subsequent boots the same failure would repeat (no marker to
suppress it).

## 3. Stage B — B0..B5 status

Only partial B0 evidence could be collected on the unconverted top-level boot:

| Item | Observed | Result |
|---|---|---|
| `uname -a` | `Linux debian 7.2.0-qcom-next-20260826 #26quecpih1 SMP PREEMPT Thu Dec 31 12:31:05 UTC 2026 aarch64 GNU/Linux` | PASS |
| `/etc/os-release` | `PRETTY_NAME="Debian GNU/Linux 13 (trixie)"` | PASS |
| `/boot/vmlinuz-7.2.0-qcom-next-20260826` | present, 16978432 bytes | PASS |
| `/sys/class/drm` | `card0 card0-DP-1 card0-HDMI-A-1 card0-Writeback-1 renderD128 version` | PASS |
| `findmnt -no FSTYPE,OPTIONS /` | `btrfs ... subvolid=5,subvol=/` | FAIL (expected `subvol=/@system`; conversion failed) |
| `ota_run current` | `/` | FAIL (expected `/@system`) |
| `ota_run list` | `current_vol: <none>`, `@system` | FAIL (no `@backup`) |
| `ls /ota-meta` | exists, empty | FAIL for post-conversion state (expected absent after conversion) |
| `systemctl --failed` | `quectel-ota-init.service` failed + `tee-supplicant.service` failed | FAIL (only `tee-supplicant` expected) |
| `quectel-ota-boot` | finished, no-op on top-level | INFO |
| B1 boot confirmation | blocked (never reached `@system`) | NOT RUN |
| B2 restore_flag injection | blocked | NOT RUN |
| B3 3-failure threshold | blocked | NOT RUN |
| B4 manual rollback | blocked | NOT RUN |
| B5 test subvolume cleanup | blocked | NOT RUN |

The ESP mount blocks not only first-boot conversion but also every Stage 2
operation that reads/writes the UKI on ESP (`sync_esp_uki_to_state_dir`,
restore, rollback).

## 4. Violation of the "must succeed on hardware" gate

- Stage A flash itself: PASS (both partitions flashed, new 7.2 kernel booted).
- Stage A first-boot conversion: FAIL.
- Stage B: blocked at B0.
- Stage C commit: **not performed** (task rule). Working tree was not modified
  by this task; `git status --porcelain` before/after is unchanged.

## 5. Candidate directions (for lead / follow-up task; not implemented here)

1. **Format ESP with 4096-byte logical sectors**: add `-S 4096` to
   `mkfs.vfat -F 32` in `tools/make-flash-image.sh` (confirmed the 7.2 kernel
   mounts such an image on this board via loop in `serial-04-fat4k-test.log`).
   UEFI compatibility of a 4096-sector FAT32 ESP on this board is **unverified**
   and would need a flash + boot test.
2. **Patch the kernel FAT driver** to tolerate FAT logical sector size smaller
   than the block device logical block size (or use another compatible path),
   then rebuild the kernel deb + UKI + images. Design/side effects unverified.
3. **Fix `ota_run init` error path** so that `mount_esp` failures do not exit
   before `init_mark_failed`, and so a failed init removes the partially created
   `@system` (or records `init_failed`), avoiding silent stale state.

## 6. Board current state / recovery notes

- Board is powered on and reachable on serial `/dev/ttyUSB1` (115200 8N1);
  login root/debian works. Root is the btrfs top-level from the freshly flashed
  image (kernel 7.2 #26quecpih1). adb was not re-checked after this boot (no
  05c6:902d enumeration seen in `lsusb` at diagnosis time; serial is available).
- A leftover `@system` subvolume exists on top-level; `/ota-meta` is empty.
- The original images remain in `out/quectel-pi-h1/flash/`; a reflash can be
  done from EDL with qdl (one qdl invocation used so far).
