# Flash -> 05c6:900e crashdump: reproduction attempt and what was measured

Task: task #33, read PLAN.md. Goal: reproduce the 900e state after a qdl
flash, capture the dump with `qdl ramdump`, and decide whether the qdl reset
path or a real crash put the board there.

Result in one line: the symptom did NOT reproduce. Four reset paths were
exercised (2x full flash, 1x efi-only flash, 1x plain Linux reboot); every one
ended in a clean Debian boot (login prompt, 18d1:0100 gadget). No 05c6:900e
was seen during 0.15 s USB polling. No ramdump was captured (there was no
device in 900e to capture from).

## Environment
- Board: Quectel Pi H1 (QCS6490), adb serial 44afa12f, /dev/ttyUSB0 UART
- qdl: /usr/local/bin/qdl  v2.7-44-ga00d81b
- Flash dir: out/quectel-pi-h1/flash
  - efi.img            md5 14d4d9eebaf28dcf6af2f408a129f529 (512 MiB)
  - system-small.img   md5 c2502c983b0ff4396f1af5ef2422073b (8 GiB)
  - rawprogram0.xml    efi + system
  - rawprogram-efi.xml efi only
  - prog_firehose_Qcm6490_ddr.elf
- Host clock times below are local (CST), 2026-12-18.

## Runs

### Run 1 - full flash (efi + system), default qdl reset
Commands:
  adb shell 'sh -c "/sbin/reboot edl"'
  cd out/quectel-pi-h1/flash
  qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml
Serial capture: serial-1.txt. qdl output: flash-1.txt.
qdl: "flashed efi ... / flashed system ...", rc=0.
Serial (serial-1.txt):
  line 160  S - Boot Interface: USB          (PBL -> DeviceProg programmer)
  line 225  S - Boot Interface: UFS          (boot after qdl reset)
  line 290  B - 525850 - PM: Reset by PSHOLD
  line 291  B - 528931 - PM: Reset Type: Hard Reset
  line 1954 debian login:                    (normal userspace boot)
No 900e. Board back in adb (18d1:0100) within ~40 s of qdl returning.

### Run 2 - full flash (efi + system), default qdl reset
USB state monitor polling /sys/bus/usb/devices every 0.15 s: state-2.log.
  state-2.log:
    10:04:37 4-2.2:18d1:0100:44afa12f
    10:04:42 (gone)
    10:04:46 4-2.2:05c6:9008:
    10:05:56 (gone)
    10:06:23 4-2.2:18d1:0100:44afa12f
  No 05c6:900e at any poll.
Serial: serial-2.txt; qdl output: flash-2.txt.
  line 166  Boot Interface: USB
  line 231  Boot Interface: UFS
  line 296  PM: Reset by PSHOLD
  line 297  PM: Reset Type: Hard Reset
  line 1950 debian login:

### Run 3 - efi-only flash, default qdl reset
Matches the earlier incident (wifi-qca1023 exp.txt B1a was after an efi-only
flash). Commands:
  adb shell 'sh -c "/sbin/reboot edl"'
  qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram-efi.xml
Serial: serial-3.txt; qdl output: flash-3-efi.txt; state: state-3.log.
  state-3.log:
    10:09:54 4-2.2:18d1:0100:44afa12f
    10:09:57 (gone)
    10:10:01 4-2.2:05c6:9008:
    10:10:22 (gone)
    10:10:48 4-2.2:18d1:0100:44afa12f
  serial-3.txt:
    line 150  Boot Interface: USB
    line 215  Boot Interface: UFS
    line 280  PM: Reset by PSHOLD
    line 281  PM: Reset Type: Hard Reset
    debian login: (1 match)
No 900e.

### Run 4 - plain /sbin/reboot (no flash): reset-reason control
  adb shell 'sh -c "/sbin/reboot"'
Serial: serial-4.txt; state: state-4.log.
  serial-4.txt:
    line 153  Boot Interface: UFS
    line 218  PM: Reset by PSHOLD
    line 219  PM: Reset Type: Hard Reset
    line 1868 debian login:
  state-4.log:
    10:14:09 4-2.2:18d1:0100:44afa12f
    10:14:10 (gone)
    10:14:40 4-2.2:18d1:0100:44afa12f
A normal Linux reboot produces the same PON reason as the qdl reset: PSHOLD
Hard Reset.

## Read-only dump of on-board persistent record partitions
Checked whether an earlier crash record survived on the board (read-only dd
over adb):
  /dev/disk/by-partlabel/logdump    -> sde47 (512 MiB) : all zero (verified
                                       whole partition via tr -d '\0' | wc -c = 0)
  /dev/disk/by-partlabel/logfs      -> sde45 (8 MiB)   : all zero (logfs.img)
  /dev/disk/by-partlabel/devinfo    -> sde37            : all zero (devinfo.img)
  /dev/disk/by-partlabel/recoveryinfo -> sde36          : nonzero metadata only
                                       (recoveryinfo.img, no crash text)
xbl_ramdump_a has the normal xbl ramdump image (10535 non-NUL bytes in first
16 KiB); no crash payload.

## Analysis (measured vs open)
Measured:
1. The qdl default reset path (firehose "<power value=reset DelayInSeconds=10>")
   on this board is a PMIC PSHOLD Hard Reset: the post-flash SBL1 boot prints
   "PM: Reset by PSHOLD" and "PM: Reset Type: Hard Reset", then boots from UFS
   to Debian login. Reproduced 3/3 flashes (2 full + 1 efi-only), and a plain
   Linux reboot gives the identical PON reset type (run 4).
2. USB enumeration never showed 05c6:900e in 0.15 s polling in runs 2-4.
3. No on-board persistent log/devinfo carries a previous crash record.
Conclusion supported by these measurements: the default qdl reset path is NOT
treated by the boot chain as a crash/dload reset, and the "dload cookie left
set by the firehose reset" hypothesis is not supported for these runs. If the
two 2026-12-17 900e events were real, the board's boot chain must have seen an
abnormal reset reason from something else (a real kernel/boot-chain crash of
the image running at that moment), not the firehose reset itself.

NOT measured / open:
- The actual trigger of the two earlier 900e events is unknown: no 900e dump
  was available and both earlier incidents were already power-cycled before
  this task started (DDR is lost; pstore was empty per wifi-qca1023 exp.txt).
- Why those two events happened only after flashing (if that correlation is
  real) was not reproduced with the current 22:54 image.
- The `qdl -R` (skip reset) + manual power-cycle arm of the PLAN step 3 was
  not run: it needs a manual power cycle and the board session was shut down
  by the lead before it could be scheduled.
- Board state at the end of this task (10:15:33 onward): USB gadget
  re-enumerated as 18d1:0100 at 10:15:55 but adb has been "offline" since
  (serial silent, /dev/ttyUSB0 was re-enumerated on the host at 10:17).
  No 900e; the board may need a power cycle / serial login to recover adb.

## Files in this directory
- PLAN.md            task contract (read-only)
- serial-1..4.txt    serial console captures (115200 raw)
- flash-1.txt, flash-2.txt, flash-3-efi.txt   qdl outputs
- state-2..4.log     USB state transitions (0.15 s poll of /sys/bus/usb/devices)
- logfs.img, devinfo.img, recoveryinfo.img    read-only partition dumps
