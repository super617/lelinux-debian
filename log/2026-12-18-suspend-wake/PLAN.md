# Real suspend with USB (adb) and power-key wake on quectel-pi-h1 (contract)

User decision (2026-12-18): do NOT mask suspend. The board must suspend (GNOME idle
or `systemctl suspend`) and wake from USB (adb/host activity on the Type-C usb_1)
and from the power key, with adb, display, Wi-Fi, BT and touch working after resume.

## Known facts (skills/known-issues I7 row, uncommitted)
- GNOME idle-suspends after 900 s; then the board hangs: black screen, adb/USB gone,
  power key ignored, only a power cycle recovers.
- `systemctl suspend` with mem_sleep=s2idle lost USB after 4 s and never returned.
- /sys/power/mem_sleep defaults to `deep`; a600000.usb and usb1 have power/wakeup=disabled.
- Kernel 7.2.0-qcom-next-20260826, board DTS boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts.

## Tree state to fix first (step 0, host only)
- The DTS worktree carries a stale older copy (reverted QCA1023 comments, moved
  usb_2 block) plus the new `wakeup-source` hunks; saved in dts-worktree-before.diff.
  `git checkout -- <dts>` then re-add ONLY:
    &usb_1 { wakeup-source; };  &pon_pwrkey { wakeup-source; };   (<=2-line comment)
- Delete the untracked masks boards/quectel-pi-h1/rootfs/etc/systemd/system/
  {suspend,hibernate,hybrid-sleep,suspend-then-hibernate}.target (symlinks to /dev/null).
  Hibernate has no swap/resume target: masking only hibernate + hybrid-sleep +
  suspend-then-hibernate is allowed if you show it is needed; suspend.target stays.
- Keep usr/lib/systemd/system-sleep/50-adbd-usb-resume only if measured necessary.
- Remove the I7 "masked" wording in skills/known-issues/SKILL.md; final text states
  what was measured.

## Experiments (one variable each; record cmd + raw output in this dir)
Use runtime switches before rebuilding:
E1 baseline on the current image: cat /sys/power/mem_sleep, /sys/power/state,
   dmesg | grep -i psci (SYSTEM_SUSPEND supported?), wakeup sources
   (/sys/kernel/debug/wakeup_sources, power/wakeup of a600000.usb, usb1, pwrkey).
E2 timed self-wake first (no USB dependence, safe): `rtcwake -m mem -s 20` with
   mem_sleep=s2idle, then deep. Does it come back? Serial /dev/ttyUSB0 115200 logs
   the whole cycle (adb dies during suspend). Gives the working sleep state.
E3 enable wakeups at runtime (echo enabled > .../power/wakeup for the dwc3/xhci
   and pwrkey devices), suspend in the working state, wake by power key; then by
   USB (host plugs/unplugs or issues adb). Only then make it permanent (DTS
   wakeup-source / udev rule), whichever is the smaller correct change.
E4 after resume: adb back (if not, test 50-adbd-usb-resume), display on, wlan0
   scan, hci0 up, touch events, no hang across 3 cycles; GNOME idle path once
   (set idle delay short via gsettings for user p, revert afterwards).
If deep (PSCI) is unsupported by the firmware, use s2idle and say so; do not touch
UEFI/TZ/boot chain. If the kernel hangs in a driver's suspend, find the driver from
serial (no_console_suspend, initcall_debug / pm_debug_messages as runtime knobs)
and report before patching it.

## Board rules
Board is shared; the lead gives GO. A hang needs the user to power-cycle: message
the lead and wait, do not loop. Push files with adb; a full build + flash only after
the lead approves the final diff. adb serial 44afa12f; flash per skills/flash.
English, comments <=2 lines, edit tool for tracked files, no board names in shared
code, no version bumps, no commits. Report to the lead after E1+E2, then after E3/E4.
