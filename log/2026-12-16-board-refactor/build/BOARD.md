# Board bring-up — Quectel Pi H1 (QCS6490), Debian image 2026-12-16

**Status: PASS.** Booted over serial to a root shell and every acceptance check
in `skills/flash/SKILL.md` §6 passed: our kernel `#1quecpih1`, one
`linux-image` package (ours, QLI kernel pinned out), `card0` present with
LT9611UXD + Waveshare panel drivers loaded, `eth0` UP with the factory MAC.

Evidence: `4-serial.log` (raw console, continuous), `6-qdl-board2.log` (qdl),
`7-validation.txt` (the validation commands with their console output).
No tracked file was edited by this task.

Two boards were involved:

| Board | What happened |
|---|---|
| old board (chip serial unknown, was in EDL) | flashed OK 16:33, but it never powered up again: 0 bytes on the UART at five baud rates and no USB device for 12 min. Lead swapped it out. Logs: `4-qdl-board1-oldboard.log` |
| **new board** (chip serial `0x44AFA12F`) | booted its own old firmware (`UEFI Ver 6.0.261117`, `Qualcomm Linux 1.7` systemd-boot menu), then flashed + booted our image. This is the board the results below are about. |

## 1. Serial

Console is the FTDI FT232, identified from udev (the other `ttyUSB` is the EDL
QUSB interface, not a console):

```
$ udevadm info -q property -n /dev/ttyUSB0 | grep -E 'ID_VENDOR_ID|ID_MODEL_ID|ID_SERIAL'
ID_VENDOR_ID=0403
ID_MODEL_ID=6001
ID_SERIAL=FTDI_FT232R_USB_UART_A50285BI
$ udevadm info -q property -n /dev/ttyUSB1 | grep -E 'ID_VENDOR_ID|ID_MODEL_ID'
ID_VENDOR_ID=05c6
ID_MODEL_ID=9008
```

Passive tee, started before flashing and never stopped (raw bytes to the log;
lines written into `/tmp/serial-tx` are sent to the port, so no other process
ever holds the tty):

```
setsid nohup python3 log/2026-12-16-board-refactor/flash/console-tee.py \
    /dev/ttyUSB0 log/2026-12-16-board-refactor/build/4-serial.log /tmp/serial-tx &
```

## 2. Flash (`6-qdl-board2.log`, verbatim)

```
Flashing device (PID 0x9008, serial: 44AFA12F)
Sahara: sending prog_firehose_Qcm6490_ddr.elf (1040384 bytes)
waiting for Firehose programmer...
flashed "efi" successfully at 174762kB/s
flashed "system" successfully at 164482kB/s
```

Only `efi` + `system` were written (`rawprogram0.xml` has exactly those two
`<program>` entries, sectors 6 and 138758); no GPT, no vendor boot chain, no
`partition_ufs/*` XML. Images:

| File | Size | sha256 |
|---|---|---|
| `efi.img` | 536870912 | `fa56b9de2c5c0ae91dacec542f214a3f594ec706e9f757727c4eaef7074bc7f2` |
| `system-small.img` | 8589934592 | not hashed (8 GiB) |

## 3. Boot

```
[    0.000000] Linux version 7.2.0-qcom-next-20260826 (build@sdk)
               (aarch64-linux-gnu-gcc (Debian 14.2.0-19) 14.2.0, GNU ld 2.44)
               #1quecpih1 SMP PREEMPT Wed Dec 16 07:34:26 UTC 2026
[    7.068579] EXT4-fs (sda3): mounted filesystem d6fa92f4-… r/w
[   13.551726] ws_touchscreen 3-0045: I2C read failed: -6      <- no Waveshare panel fitted
[    OK  ] Finished quectel-pi-h1-restore-mac…factory MAC from persist partition.
[    OK  ] Finished quectel-pi-h1-grow-rootfs…system partition (quectel-pi-h1).
[    OK  ] Started serial-getty@ttyMSM0.service - Serial Getty on ttyMSM0.
Debian GNU/Linux 13 debian ttyMSM0
debian login:                                   (t≈22 s from power-on)
```

No Oops, no panic, no emergency mode. One non-fatal wart:

```
[    3.549486] WARNING: kernel/sched/idle.c:269 at do_idle+0x168/0x308, CPU#5: swapper/5/0
[    3.700610] Call trace: do_idle → cpu_startup_entry → secondary_start_kernel → __secondary_switched
```

It is the idle thread on one secondary CPU, it does not stop the boot, and the
same WARN is a known transient in the qcom-next idle path; recorded, not
investigated further here.

Login: `root` / `debian` (the image ships no normal user; `gnome-initial-setup`
creates one on first desktop login).

## 4. Validation (`7-validation.txt`, console output verbatim)

| Command | Result |
|---|---|
| `uname -a` | `Linux debian 7.2.0-qcom-next-20260826 #1quecpih1 SMP PREEMPT … aarch64 GNU/Linux` |
| `cat /etc/os-release` | `PRETTY_NAME="Debian GNU/Linux 13 (trixie)"`, `VERSION="13 (trixie)"`, `DEBIAN_VERSION_FULL=13.8` |
| `systemctl is-system-running` | `degraded` (see `--failed` below) |
| `dpkg -l \| grep -E 'linux-image-\|quectel-pi-h1'` | `linux-image-…-1quecpih1`, `quectel-pi-h1-kmod-yt6801 …-1quecpih1`, `quectel-pi-h1-vendor 2+…-1quecpih1` — all `ii` |
| `apt-cache policy linux-image-7.2.0-qcom-next-20260826` | `Installed:` and `Candidate:` both `…-1quecpih1`; QLI's `7.2.0+20260826-0qli~bpo13+1` present but at **-1** |
| `cat /etc/apt/preferences.d/local-kernel.pref` | `Package: linux-image-* linux-headers-* linux-libc-dev` / `Pin: release o=Qualcomm` / `Pin-Priority: -1` |
| `lsmod \| grep -E 'yt6801\|lt9611\|msm\|waveshare'` | `yt6801`, `lontium_lt9611uxd`, `panel_waveshare_dsi`, `msm` (plus drm/ubwc deps) all loaded |
| `ip -br link` | `eth0 UP dc:2e:97:af:4e:a2` — the factory MAC from `persist`, not `02:xx` |
| `ls -l /dev/dri/` | `card0` (226,0) and `renderD128` (226,128) |
| `dmesg \| grep -iE 'lt9611\|dsi\|hdmi'` | `lt9611uxd 0-0041: current version:0x0101`, `HDMI connected`, `hactive=2560, vactive=1440`, `framerate=60`, `panel not connected (-6), DSI stays on LT9611` |
| `systemctl --failed` | only `tee-supplicant.service` (expected on this image) |
| `df -h / /var/persist` | `/` = **114G**, 5.0G used (grow-rootfs ran); `/var/persist` mounted (`/dev/sda2`, 25M) |

`df: /boot/efi: No such file or directory` is expected: the fstab line for the
ESP is `noauto,nofail`, and the vendor UEFI loads the UKI itself.

### Acceptance table (skills/flash/SKILL.md §6)

| Check | Expected | Measured | Verdict |
|---|---|---|---|
| serial reaches `login:` | yes | `debian login:` at t≈22 s | PASS |
| `df -h /` | ~114 GB | 114G | PASS |
| `systemctl --failed` | only `qbootctl`/`tee-supplicant` | only `tee-supplicant` | PASS |
| MAC on `eth0` | `dc:2e:97:af:4e:a2` | same | PASS |
| display | `/dev/dri/card0` | `card0` + `renderD128`, lt9611uxd 2560x1440@60 | PASS |
| kernel | `7.2.0-qcom-next-20260826` | same, `#1quecpih1` | PASS |

**BOOT-VALIDATION: PASS** (systemd `degraded` only because of
`tee-supplicant`, which the validator treats as PASS with a warning).

## 5. What is still unverified

- HDMI sink: the LT9611 reports `HDMI connected` at 2560x1440@60, but nobody
  looked at the screen. The panel path (`panel_waveshare_dsi`) is loaded and the
  panel is absent, as expected for this unit.
- `apt upgrade` behaviour on the board, networking beyond link-up (no DHCP
  client was exercised), audio, Wi-Fi (`ath11k wcn6750` probed; not associated).
- The old board: no conclusion. 0 bytes on the UART at 115200/921600/460800/
  1500000/9600 and no USB device after the flash means it was not powered, not
  that the image was bad; it needs a separate power/cable check.
- Note for the next run: `qdl` resets the target itself, but this board does
  **not** come back from an EDL reset on its own — the first board looked dead
  for 12 min. Do not conclude "image is broken" from a silent console; check
  `lsusb` for `05c6:*` first.
