# Board enters 05c6:900e (crashdump) after qdl flash (contract)

Symptom (measured twice, 2026-12-17): after `qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf
rawprogram0.xml` (efi + system flashed OK) the board re-enumerates as
05c6:900e "QUSB_BULK_SN:44AFA12F" and stays there; a manual power cycle boots fine
with the same image. Earlier full flashes the same day booted normally.

Goal: find which subsystem crashed and when (qdl reset path, early boot, kernel).

Steps:
1. Reproduce: `adb shell /sbin/reboot edl`; record serial for the whole run:
   `stty -F /dev/ttyUSB0 115200 raw -echo; setsid sh -c 'cat /dev/ttyUSB0 > serial-N.txt' &`
   (kill that cat by its own PID afterwards); flash as above; wait for 900e.
2. Capture: `qdl ramdump -o ramdump-N/` (filter segments if the full dump is too big:
   first list them with --debug; keep at least the crash-reason/TZ/RPM/AOP/kernel log
   style segments, e.g. OCIMEM, CODERAM, DATARAM, MSGRAM, and the ones with "log"/"diag").
   Check free disk space first; do not fill the disk.
3. Analyse on the host: serial tail before the reset; ASCII strings in small segments
   (strings -n 8 | grep -iE "err|fatal|panic|abort|wdog|watchdog|reason"); if a
   kernel log ring is in DDR, locate the "Linux version" / last "Kernel panic" text.
   Determine: was it a warm reset from firehose (qdl's reset command) that the boot
   chain treats as a dload/crash reset (dload cookie left set), or a real crash?
   Test that hypothesis with ONE variable: flash with `qdl -R` (skip reset) then
   power-cycle manually, vs default reset.
4. Recovery after each run: the user power-cycles the board (ask the lead).

Rules: no UEFI/boot-chain changes, no writes to the board's partitions other than
the normal efi/system flash, English, evidence + README.txt in this directory,
never claim unmeasured; no commits. Board is shared: lead gives GO.
