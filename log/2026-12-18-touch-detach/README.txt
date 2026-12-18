Goodix touch: detachable panel / bounded detection (working notes)

Contract: PLAN.md in this directory.

Summary of the touch change:
- boards/quectel-pi-h1/kmods/src/goodix/goodix.c + goodix.h (trimmed to
  measured scope; runtime loss/recovery/resume additions removed):
  - bounded probe detection (GOODIX_PROBE_TIMEOUT_MS=1000), one dev_info
    "no touch controller at 0x%02x, not present" then -ENODEV; no -EPROBE_DEFER
    loop for an absent chip (I2C test still runs before input registration,
    timer setup and request_irq; devm disables regulators/releases GPIOs).
  - i2c_quiet is used only during probe detection; low-level I2C read/write
    errors are dev_err_ratelimited when not quiet.
  - The unverified runtime-loss/recovery code (touch_lost/i2c_fail_count,
    release_touches/mark_lost/mark_present/verify_and_recover, slow poll,
    resume verify helper) was REMOVED from the shipped driver: touch FPC
    cannot be hotplugged and runtime recovery/resume were never measured.
- boards/quectel-pi-h1/kmods/goodix.conf:
  - KMOD_AUTOLOAD=no (no /etc/modules-load.d/goodix_ts.conf).
- boards/quectel-pi-h1/rootfs (board-only packaging):
  - etc/udev/rules.d/70-quectel-touch-load.rules: clears the Goodix i2c DT
    modalias before 80-drivers.rules, and on card0-DSI-1 add/coldplug pulls in
    quectel-touch-load.service.
  - etc/systemd/system/quectel-touch-load.service: oneshot,
    TimeoutStartSec=5, runs /usr/libexec/quectel-touch-load.
  - usr/libexec/quectel-touch-load: skips if module loaded or device bound;
    validates exact DT node .../i2c@98c000/goodix-ts@14 + compatible
    goodix,gt911, derives bus from the matching <bus>-0014 of_node, reads ID
    with i2ctransfer -y (no -f), accepts ASCII 9271, 10 x 0.1 s bounded retries,
    absent is exit 0, only modprobe failure exits 1.

Host evidence in this directory:
- build-goodix.log                kmod build against 10quecpih1 (earlier)
- packaging-kmod.log / packaging-vendor.log / packaging-verify.txt
                                  14:45 packaging for 11quecpih1, no version bump
- board-install-dpkg.log / board-install-verify-pre.txt
                                  install on 44afa12f before reboot
- packaging-kmod-trim.log / packaging-verify-trim.txt
                                  15:05 trimmed goodix kmod rebuild: artifact
                                  quectel-pi-h1-kmod-goodix-ts_7.2.0-qcom-next-20260826-11quecpih1_arm64.deb
                                  228832 B, sha256 98a4ff461c748e677a32111142c7693f8ce1c5f2afb28c0900c5d6b4f6ba3523
                                  only updates/goodix_ts.ko root/root, no
                                  modules-load.d; vermagic matches; strings show
                                  only "no touch controller at ..." (no lost/back).
                                  The 15:05 trimmed deb was installed on
                                  44afa12f and cold-booted (boot_id 1b9da478...):
                                  panel detected 8.49 s, Goodix ID 9271 11.59 s,
                                  service rc=0, module md5 70ee6954... matches
                                  the artifact, input event3; user confirmed touch
                                  worked. Runtime code is removed.

Board evidence:
- board-coldboot-present.txt      WITH screen cold boot: initial boot panel
                                  detected 8.89 s, Goodix ID 9271 at 10.95 s,
                                  card0-DSI-1 started quectel-touch-load (rc=0),
                                  module loaded once, input event3, user confirms
                                  touch works. Second present cold boot with the
                                  fixed 14:56 rule (boot_id 0c175125...): PASS,
                                  panel 8.80 s, service rc=0 05:12:50, ID 9271
                                  12.05 s, event3, user confirms normal touch.
- board-coldboot-absent.txt       whole panel removed cold boot with fixed 14:56
                                  vendor deb (boot_id 0bccf493...): PASS
                                  (OK_NO_GOODIX_MODULE; no module/service/input,
                                  no card0-DSI-1, no Goodix dmesg; only panel
                                  not connected -6).
- absent-panel-checklist.txt      cases A (whole panel; PASS) and B (touch FPC
                                  only removed with display present; pending).
- Defect found during first absent-panel retest: live udev MODALIAS is
  of:Ngoodix-tsT(null)Cgoodix,gt911. Rule fixed and vendor deb rebuilt 14:56
  (sha256 02d8f3e10aa65c08e5a2d7c8df7f2091206bf88f665b918f6e794b514fd70519);
  fixed deb passed the Case A cold boot above.
- CAVEAT: udevadm info still shows computed live E: MODALIAS, so cite cold-boot
  module/service/dmesg absence for suppression, not that query.

Still UNVERIFIED / OUT OF SCOPE: Case B touch-only-disconnected cold boot;
runtime touch-FPC disconnect/replug is skipped because the FPC cannot be
hotplugged; suspend/resume no-spam path is unverified and its runtime code was
removed from the shipped driver. Measured PASS scope: Case A whole-panel absent
cold boot, present cold boot with the fixed 14:56 rule, and the final trimmed
15:05 module on 44afa12f (md5 70ee6954..., user confirmed touch).

Known pre-existing baseline: rootfs systemd is degraded because
tee-supplicant.service failed; unrelated to touch.
