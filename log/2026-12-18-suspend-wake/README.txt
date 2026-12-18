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

## Final implementation and verification (11quecpih1)

- DTS: `&usb_2 { wakeup-source; }` added; redundant `&usb_1`/`&pon_pwrkey`
  hunks dropped (both already default-enabled). udev rule
  `boards/quectel-pi-h1/rootfs/etc/udev/rules.d/70-quectel-usb2-wakeup.rules`
  enables power/wakeup only for the chain under `8c00000.usb` with wildcard
  `xhci-hcd.*.auto` (xhci index changes across boots).
- DPU -119 backport: `0004-drm-dpu-split-modes-single-lm-clock.patch`
  (`1ef6b3a4`), `0005-drm-dpu-no-assume-merged-datapath.patch` (`e5746062`),
  `0006-drm-dpu-check-mode-pingpong-dsc-width.patch` (`062db350`) added to
  `boards/quectel-pi-h1/kernel/patches/`; `BOARD_KERNEL_REV=11quecpih1`.
  Why: 1920x1080 > old `MAX_HDISPLAY_SPLIT` (1080) selected 2 LMs; with
  CTM/gamma_lut that asked for 2 DSPPs, but only LM_0 has DSPP -> -ENAVAIL.
  New pingpong threshold 5120 selects 1 LM -> 1 DSPP works. Full build/flash
  verified `msm.ko` md5 matches 11quecpih1 deb; blank/unblank cycle harness
  (`/tmp/cyc.sh` PowerSaveMode 3/0, 43 cycles) saw display off=disabled/
  on=enabled with 0 x -119 (E7-leak.txt). enc35 timeout x4 in dmesg
  (`dpu_encoder_phys_disable:1426`, 12:23:57-12:24:14) is the DSI/LT9611->
  HDMI-A-1 encoder frame-done timeout, inside the PowerSaveMode cycle window
  (E9-enc35-analysis.txt).
- E4-s2idle2 PASS: USB input woke s2idle via PDC `dp_hs_phy_irq` (irq142 +
  kprobe `irq_set_irq_type irq=142 type=2`), wakeup sources `usb1/1-1/1-1.1`;
  adb returned in ~3s, display enabled, 0 new DPU errors.
- E8 real-path deep PASS (shipped default `deep`, 60s RTC armed but unused):
  USB wake `irq136 dp_hs_phy_irq +1`, display enabled/On, 0 new DPU errors,
  adb returned automatically. wlan0 was down/disconnected before and after
  (not connected profile), but `nmcli device wifi list` / `wpa_cli scan`
  after resume listed APs -> WiFi scan PASS. BT active, hci0 UP RUNNING.
  Touch panel is not attached on this setup; Goodix "not present" is expected.
- E9 cycle A deep power-key wake PASS: `irq145 pmic_pwrkey +1`, RTC
  unchanged, display enabled, 0 new DPU errors, adb auto-returned.
- E9 cycle B deep keyboard-only FAILED to wake in two attempts; RTC fallback
  woke both. B1 (12:32:33->12:33:35) adbd restarted OK. B2
  (12:33:51->12:34:54) system resumed, but adbd restart failed:
  `udc a600000.usb: failed to start g1: -19`, generic
  `UDC core: g1: couldn't find an available UDC or it's busy`,
  `adbd-usb-gadget:71 echo I/O error`, `adbd.service: Failed to start`,
  `/usr/lib/systemd/system-sleep/50-adbd-usb-resume failed with exit status 1`.
  KERNEL ANALYSIS: `-19` (-ENODEV) comes from
  `ffs_do_functionfs_bind()` (`drivers/usb/gadget/function/f_fs.c:3532`)
  when `ffs_opts->dev->desc_ready == false`, i.e. `adbd-usb-gadget activate`
  wrote the UDC before the restarted adbd finished publishing FunctionFS
  descriptors. The later `couldn't find an available UDC or it's busy` is the
  generic `usb_gadget_probe_driver()` warning after bind failed (`is_bound`
  false), not proof of missing/busy UDC; the kernel error names
  `udc a600000.usb`, so the UDC was present at that moment. The board was NOT
  hung: system stayed up 12:34:54-12:36:50 without adb; then a short power-key
  press at 12:36:50 triggered `systemd-logind: The system will suspend now!`
  because GNOME `power-button-action=suspend`, entering deep suspend again
  (12:36:51) with no wake; user then cold-booted.
- Previous-boot journal was persistent and summarized in
  `E10-prevjournal-extract.txt` (raw full journal not committed); pstore empty.
  Full detail of E10 recovery in `E10-recovery-collect.txt`.
- Open reliability issues: (1) deep keyboard-only wake did not wake in B1/B2
  (RTC fallback did); needs a keyboard-only trace test; (2) `50-adbd-usb-resume`
  restarting adbd can lose the FunctionFS descriptor race (ENODEV -19) after
  resume; needs A/B hook test; (3) a power-key press on an awake board starts
  a new suspend (power-button-action=suspend), so it is not a safe wake/unblank
  action when adb/display are unavailable.

## E11 Arm A RTC-only diagnostic (current hook, 20 s RTC fallback, max 2 cycles)
- Serial shell verified root login (`root`/`debian`) and continuous capture in
  `E11-serial.log`; printk 8 during test; kprobes on `ffs_func_bind`,
  `ffs_ep0_write`, `gadget_bind_driver` + power suspend events. Knobs restored
  after test (printk `4 4 1 7`, tracing off, kprobe_events empty).
- A1 (05:47:01->05:47:24 UTC): PASS. Trace: `ffs_ep0w` writes completed at
  557.557/.586 (ret 228,32) BEFORE `gadget_bind`/`ffs_bind` at 557.594 ->
  `ffs_bind_ret ret=0`; adbd restarted, UDC a600000.usb + role=device, g1 UDC
  set, ep0 present.
- A2 (05:47:40->05:48:02 UTC): REPRODUCED failure. Serial capture before any
  recovery: `/sys/class/udc/a600000.usb` present, role=device (UDC/role healthy);
  `adbd.service` failed (ExecStartPost activate status=1, ExecStopPost reset
  status=0; after reset g1/UDC and /dev/usb-ffs/adb/ep0 already removed). dmesg:
  `udc a600000.usb: failed to start g1: -19` at 577.155540,
  `UDC core: g1: couldn't find an available UDC or it's busy` at 577.168541.
  Trace proves descriptor race: `ffs_ep0w` entry 577.134365; `gadget_bind`
  577.155521 -> `ffs_bind` 577.155531 -> `ffs_bind_ret ret=-19` 577.155533;
  `ffs_ep0w_ret ret=228` only at 577.163449 (7.9 ms AFTER failed bind), second
  write ret=32 at 577.171146; `gadget_bind_ret ret=-19` at 577.168502.
- Conclusion: -19 is `ffs_do_functionfs_bind()` ENODEV because `desc_ready` was
  false when `ExecStartPost=adbd-usb-gadget activate` wrote UDC; UDC present,
  role device, no UDC removal; generic busy message is secondary/misleading.
  Not a kernel suspend hang. Board left awake with adbd failed/no adb, serial
  shell available; no B or keyboard test run, no recovery attempted.

## E11 Arm B runtime-only activation retry wrapper (same 2 RTC cycles, 20s/16s gap)
- Installed via serial into /run: /run/adbd-activate-retry + drop-in
  /run/systemd/system/adbd.service.d/10-activate-retry.conf overriding ExecStartPost.
  First recovery attempt failed because /run is mounted noexec
  (`tmpfs (rw,nosuid,nodev,noexec...)`); fixed drop-in to
  `ExecStartPost=/bin/sh /run/adbd-activate-retry activate`. Recovery then passed
  with `ADBD_ACT_RETRY ok attempt=1` (recovery recorded separately, not counted).
- B1 (entry 05:52:24 -> exit 05:52:47 UTC): PASS. Trace ffs_ep0w writes completed
  at 843.157/.160 before gadget_bind at 843.169 -> ffs_bind_ret ret=0;
  `ADBD_ACT_RETRY ok attempt=1`; adb back, display enabled, UDC/role ok.
- B2 (entry 05:53:04 -> exit 05:53:27 UTC, 16s after B1): PASS. Same ordering:
  ffs_ep0w completed 863.946/.949 before gadget_bind 863.955 -> ffs_bind_ret
  ret=0; `ADBD_ACT_RETRY ok attempt=1`; adb back.
- Result: wrapper inert in both cycles; no early bind failure occurred, so the
  retry-after-ENODEV recovery path was NOT exercised/proven in Arm B (A1 pass/A2
  fail; B1/B2 pass with attempt=1). Code path analysis: on failed bind
  udc_bind_to_driver clears driver->is_bound and usb_gadget_register_driver
  unregisters the driver, UDC_store clears udc_name, so a repeat activate
  re-registers an unbound gadget; not empirically hit here.
- Rollback done: removed exactly /run/adbd-activate-retry and
  /run/systemd/system/adbd.service.d/10-activate-retry.conf (empty drop-in dir
  left; no rm -rf), `systemctl daemon-reload`; original ExecStartPost restored;
  adbd active, adb up. Trace knobs restored: printk 4 4 1 7, tracing_on 0,
  0 kprobe events, trace cleared. Serial capture active/root shell logged in;
  no keyboard test run, no source changes/builds.

## E13 single deep keyboard-only cycle (user-assisted, 60s RTC fallback)
- 06:05:23 UTC PM: suspend entry (deep) -> 06:05:46 UTC PM: suspend exit (~23s,
  well before 60s RTC fallback). User confirms keyboard key only woke it.
- Trace (serial-captured, E13-keyboard-trace-extract.txt): at resume
  1582.658529 `irq_handler_entry irq=162 name=dp_hs_phy_irq` (usb_2 PDC12),
  1582.658618 `qcom_dwc3_resume_irq`, then `xhci_resume`, `hub_resume`,
  `usb_port_resume`, wakeup_source_activate `usb1`, `1-1`, `1-1.2`
  (Logitech keyboard; mouse 1-1.1 not activated), before PM exit at 1583.523.
  RTC `c440000...rtc@6100` wakeup source activated only later at 1599.006
  (armed alarm fired after resume), so keyboard woke the system. (An earlier
  irq162 at 1579.952 occurred during suspend entry; actual wake was 1582.658.)
- Result: keyboard-only wake PASS for this cycle, NOT reliability (B1/B2
  keyboard-only failed to wake; single pass only).
- On resume adbd failed again with the same desc_ready race:
  `udc a600000.usb: failed to start g1: -19` at 1583.736749 and generic
  `UDC core: g1: couldn't find an available UDC or it's busy` at 1583.750128;
  ExecStartPost activate status=1, adbd failed, no adb. Serial capture before
  recovery showed UDC a600000.usb present and role=device; g1/UDC and ep0
  already removed by reset.
- Restored knobs via serial: printk 4 4 1 7, tracing_on=0, current_tracer=nop,
  ftrace filter cleared, kprobe_events=0, trace cleared, RTC wakealarm cleared.
- Recovery: exactly one `systemctl restart adbd.service` via serial -> rc=0,
  active, FFS_BIND/ENABLE, adb back (ebaf82c6); no reboot, no second suspend.
  Post-recovery: HDMI-A-1 enabled=enabled dpms=On, 0 -119/DPU errors, wakeup
  chain all enabled, serial capture alive. No code edits/builds.
