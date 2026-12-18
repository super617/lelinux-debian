# suspend/wake investigation (board 44afa12f, /dev/ttyUSB0)

## Step 0 host-only tree fix (done)
- Restored `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts` from HEAD
  (dropping the stale older copy in `dts-worktree-before.diff`) and re-added only:
  `&usb_1 { wakeup-source; };` and `&pon_pwrkey { wakeup-source; };`
  (1-line comment). `git diff` shows +9 lines only.
- Deleted the untracked mask symlinks
  `boards/quectel-pi-h1/rootfs/etc/systemd/system/{suspend,hibernate,hybrid-sleep,suspend-then-hibernate}.target`.
- Removed the "masked" wording from known-issues I7; I7 now says open with a
  pointer to this directory. No commit.

## E1 baseline (current image, boot 7.2.0-qcom-next-20260826 #10quecpih1)
Captured in `E1-baseline.txt`, `E2-precheck.txt`.
- `/sys/power/mem_sleep`: `s2idle [deep]`
- `/sys/power/state`: `freeze mem disk`
- PSCI v1.1 in firmware; OSI mode supported (SYSTEM_SUSPEND needs a driver using
  it; no error in dmesg).
- `a600000.usb` power/wakeup=enabled; `usb1` power/wakeup=disabled;
  `pwrkey` has a wakeup source (`wakeup6`, pm8941-pwrkey) but no power/wakeup
  attribute on its platform device (check after DTS rebuild).
- User `p` does not exist on this image (`su: user p` fails); root shadow is `*`
  (locked), so serial login has no usable account.
- RTC: rtc0 = c440000.spmi:pmic@0:rtc@6100, wakealarm empty; board system time
  2026-12-18 03:46, rtcwake reported RTC at Thu Jan 1 00:18:08 1970.

## E2a: rtcwake -m mem -s 20 with mem_sleep=s2idle
Command and outputs: `E2-s2idle-adb.txt`, `E2-s2idle-serial.txt`.
- `echo s2idle > /sys/power/mem_sleep` gave `[s2idle] deep`.
- `rtcwake -m mem -s 20` printed:
  `rtcwake: wakeup from "mem" using /dev/rtc0 at Thu Jan  1 00:18:08 1970`
  and the adb shell command did not return within its 30 s timeout.
- On the host, adb disappeared during this and later came back as
  `44afa12f  offline`. The board serial console responded again: getty login
  prompt/`Password:` appeared after we cleared a stale host `cat /dev/ttyUSB0`
  (an old reader from 10:14 was holding the port and took the serial bytes).
- `50-adbd-usb-resume` IS present in `out/quectel-pi-h1/rootfs.tar`; direct
  `rtcwake` suspends the kernel without systemd-sleep hooks, so it did not run.
- No serial log survived because of the stale reader; E2 must be repeated with
  a clean serial capture after the board is rebooted/power-cycled.

## E2 repeat after lead reflash (board ebaf82c6, same 22:54 image)
- Runtime unmasked the 4 baked-in targets:
  `rm -f /etc/systemd/system/{suspend,hibernate,hybrid-sleep,suspend-then-hibernate}.target;
  systemctl daemon-reload` -> `ls` shows none, `systemctl status` loads all
  four from `/usr/lib/systemd/system/`. Evidence: `E2-unmask-runtime.txt`.
- Raised console loglevel to 8 (`echo "8 4 1 7" > /proc/sys/kernel/printk`);
  with default `4 4 1 7` kernel PM messages never reached the serial console.
- Scheduled a test-only board-side `sleep 5; systemctl restart adbd.service`
  before rtcwake because direct `rtcwake` bypasses systemd-sleep hooks (so
  `50-adbd-usb-resume` does not run).

### E2a: s2idle (`echo s2idle > /sys/power/mem_sleep; rtcwake -m mem -s 20`)
- dmesg (`E2-s2idle-evidence.txt`):
  `[69.607246] PM: suspend entry (s2idle)` -> `[72.873986] PM: suspend exit`.
- Board resumed, adb came back after the scheduled adbd restart; `rtcwake`
  exited (alarm wait was ~20 s wall time; dmesg timestamps exclude suspend).
- Wi-Fi suspend line `hifDeviceSuspend: enter`; after resume Goodix-TS logs
  repeated `Error reading 1 bytes from 0x8140: -6`.

### E2b: deep (`echo deep > /sys/power/mem_sleep; rtcwake -m mem -s 20`)
- Serial capture (`E2-deep-serial.txt`):
  `[104.730030] PM: suspend entry (deep)`,
  `psci: CPU7..CPU1 killed`, then CPUs re-enabled and
  `[108.684447] PM: suspend exit`; yt6801 eth0 resumed link.
- So PSCI deep suspend works and resumes; the platform does not hang in the
  kernel suspend path. adb stayed offline after this cycle only because no adbd
  post hook was scheduled for direct rtcwake (systemd-sleep hook not invoked).
- Recovered the board with serial SysRq `s`,`u`,`b` (reboot); adb returned
  with serial ebaf82c6. The runtime target-mask removal persisted across reboot
  (`ls /etc/systemd/system/*.target` absent).
- Next: E3 runtime wakeup enables (`usb_1`/`pwrkey` wakeup, USB/power-key wake)
  using `systemctl suspend` so systemd-sleep hooks run.

## E3 power-key and USB-A runtime wakeup tests (board ebaf82c6, s2idle)

### User-manual suspend (`E3-user-manual-*.txt`)
- User ran `systemctl suspend`: `PM: suspend entry (deep)` 88.76 -> exit 92.06;
  user confirms the power key woke it. USB keyboard/mouse did not wake it.
- `pwrkey` already had wakeup enabled on this image: `/sys/class/wakeup/wakeup7`
  is `c440000...pwrkey` with `power/wakeup=enabled`; `pm8941-pwrkey.c` sets
  `wakeup_source_default = true` for `qcom,pmk8350-pwrkey`. DTS `wakeup-source`
  for `&pon_pwrkey` is therefore redundant.
- `&usb_1` already has `wakeup-source` in `kodiak.dtsi` line 5004
  (`a600000.usb/power/wakeup=enabled`), so that DTS hunk is also redundant.
- `/sys/power/pm_wakeup_irq` is absent on this kernel (`CONFIG_PM_DEBUG` is not
  set). Evidence used instead: ftrace `power:suspend_resume`,
  `power:wakeup_source_activate/deactivate`, filtered `irq:irq_handler_entry`,
  `/proc/interrupts` deltas, and `/sys/kernel/debug/wakeup_sources`.

### USB-A wakeup chain facts (`E3-usb2-map.txt`)
- USB-A ports hang off CH334F hub `1-1` on usb_2 controller `8c00000.usb`:
  mouse `1-1.1` (17ef:61ac, wakeup disabled by default), keyboard `1-1.2`
  (046d:c345, wakeup enabled by default); hub `1-1` disabled; root hub `usb1`
  disabled; `xhci-hcd.0.auto` disabled.
- `8c00000.usb` has NO `power/wakeup` attribute: `dwc3-qcom.c` calls
  `device_init_wakeup(&pdev->dev, of_property_read_bool(..., "wakeup-source"))`,
  and `kodiak.dtsi`'s `&usb_2` lacks `wakeup-source`. Without it
  `dwc3_qcom_suspend(..., wakeup=false)` takes the else branch and calls
  `dev_pm_genpd_synced_poweroff()` on the usb_2 GDSC; its PHY wake IRQs are not
  armed either (`dp_hs_phy_irq` PDC12 -> irq135, `dm_hs_phy_irq` PDC13 -> irq136,
  both count 0).

### Runtime-knob suspend cycles (systemctl suspend, s2idle, 15 s RTC fallback)
Method validated in `cycle-U0b-*.txt`: wake is visible as `irq=176
pm8xxx_rtc_alarm` + `wakeup_source_activate rtc@6100` in the ftrace resume
window; adb returned after the systemd-sleep hook restarted adbd (systemctl
suspend runs `50-adbd-usb-resume`).

| Test | Runtime wakeup enabled | User USB input | Wake source | Result |
|---|---|---|---|---|
| U1 | HID `1-1.1` mouse (keyboard already) | keys/mouse pressed | irq176 rtc alarm | NEG |
| U2 | + hub `1-1` | keys/mouse pressed | irq176 rtc alarm | NEG |
| U3 | + root hub `usb1` + `xhci-hcd.0.auto` | keys/mouse pressed | irq176 rtc alarm | NEG |

- In all three, `irq135/136` (PDC dp/dm hs phy) stayed 0 during the wake
  event; `irq137` (xhci) only fired after resume during device resume; wake was
  the RTC alarm at ~15 s in every cycle (adb absent ~15 s).
- Conclusion: enabling every available runtime `power/wakeup` link still does
  not wake the board, because the usb_2 glue device is not wakeup-capable
  (`wakeup-source` absent) and is powered off in suspend. Next step needs a
  DTS edit: add `wakeup-source;` to `&usb_2` (and drop the two redundant hunks
  for `usb_1` and `pon_pwrkey`), plus a persistent runtime enable for the
  xHCI/root-hub/hub/HID wakeup chain. Reported to lead before editing DTS.
