# Goodix touch: tolerate an absent or detached touch panel (contract)

User requirement (2026-12-18): the touch panel is detachable (Raspberry-Pi style
DSI panel). The driver must not assume it is present: bounded detection with a
timeout, no endless retries/log spam, and sane behaviour when the panel is removed
at runtime or the controller is unreachable after resume.

Driver: boards/quectel-pi-h1/kmods/src/goodix/goodix.c (polling mode, no IRQ:
irq_pin_access_method == IRQ_PIN_ACCESS_NONE; timer -> work -> goodix_process_events,
GOODIX_POLL_INTERVAL_MS). Shipped by kmods/goodix.conf (KMOD_AUTOLOAD=yes).

## Current behaviour (read the code, confirm)
- probe: goodix_i2c_test fails -> GOODIX_PROBE_RETRIES x msleep -> -EPROBE_DEFER,
  so an absent panel is re-probed on every deferred-probe pass, forever.
- poll work: every GOODIX_POLL_INTERVAL_MS it reads and writes I2C, errors ignored;
  a removed panel (or one still powered down after resume) spams -6 (ENXIO) errors.
- resume (polling mode): only restarts the timer; no check that the chip answers.

## Required behaviour
1. Probe timeout: total detection bounded (e.g. <= ~1 s); if the chip never ACKs,
   log ONE dev_info "no touch controller at 0x.., not present" and return -ENODEV
   (no deferral loop). Keep -EPROBE_DEFER only for real dependencies (regulator,
   GPIO, adapter) -- those come before the I2C test.
2. Runtime loss: count consecutive I2C failures in the poll work; after N (e.g. 10
   polls) log ONE dev_warn "touch controller lost" (dev_*_ratelimited for the rest),
   release any active contacts (report all slots up + input_sync so no stuck touch),
   and back off to a slow presence check (e.g. 1 s) instead of the fast poll.
3. Recovery: when the slow check gets an ACK again, reset + resend config as
   goodix_resume does (goodix_reset + goodix_send_cfg when config version differs),
   log ONE dev_info "touch controller back", return to the fast poll.
4. Suspend/resume in polling mode: resume goes through the same "verify, else
   slow-check" path; no -6 spam after resume (seen 2026-12-18 by susp).
5. Hot-attach of a panel that was absent at boot is NOT required (probe already
   returned -ENODEV); document that `modprobe -r goodix_ts; modprobe goodix_ts` or a
   reboot picks it up. Say so in the README; do not build a hotplug framework.
Constants as #defines near GOODIX_POLL_INTERVAL_MS. Comments <=2 lines. Debug prints
stay (pr_info/dev_info allowed). Edit tool only, English, no board names in shared
code, no version bump, no commit.

## Verification (board, after the lead's GO; susp currently owns the board)
Fast loop per skills/kernel-driver-debug (build the kmod, push the .ko, rmmod/insmod):
V1 panel attached: touch works (evtest/libinput events), no new log lines.
V2 simulate loss without unplugging: unbind the panel power or use
   `echo <addr> > /sys/bus/i2c/devices/i2c-N/delete_device`? -- not equivalent; prefer
   asking the user to unplug the touch FPC/panel while running (lead coordinates),
   expect one "lost" line, no spam (count lines over 60 s), no stuck contact.
V3 replug: one "back" line, touch works again.
V4 boot with the panel removed (user): one "not present" line, module loaded/unbound,
   no deferred-probe spam (`cat /sys/kernel/debug/devices_deferred`), boot not delayed.
V5 systemctl suspend -> wake: no -6 spam, touch works.
Evidence + README.txt in this directory.
