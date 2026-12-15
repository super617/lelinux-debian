# Quectel Pi H1 (QCS6490)

Everything specific to this board. Chip-level notes live in
`skills/display/SKILL.md`; if something here contradicts that file, this one
wins for this board.

## Identity

| | |
|---|---|
| Marketing name | **Quectel Pi H1** (formerly "QuecPi Alpha") |
| SoC | Qualcomm QCS6490 |
| `model` | `Quectel Pi H1` |
| `compatible` | `quectel,pi-h1`, `qcom,qcs6490-idp`, `qcom,qcm6490`, `qcom,qcs6490` |
| DTS source | `firmware/qcs6490-quectel-pi-h1.dts` (copied into the kernel tree by `fetch-upstream.sh`) |
| DTB | `firmware/qcs6490-quectel-pi-h1.dtb` (generated, not committed) |
| UKI | `linux-quectel-pi-h1.efi` |

`qcom,qcm6490` must stay in the compatible list: the 7.2 `ubwc_config` table has
an entry for qcm6490 but not for qcs6490, and without it the display driver
fails with `Couldn't find UBWC config data for this platform!`.

## Display wiring

LT9611UXD (HDMI) and an optional waveshare MIPI panel share the single MDSS DSI
controller. The board muxes the DSI lines with a GPIO.

| Signal | GPIO | Notes |
|---|---|---|
| DSI mux `switch-gpio` | `tlmm 6` | **high = LT9611/HDMI, low = MIPI panel** |
| panel `power-gpio` | `tlmm 54` | panel side only |
| panel `dsi-gpio` | `tlmm 15` | panel side only |
| LT9611 `reset-gpios` | `tlmm 158` | |
| LT9611 `enable-gpios` | `tlmm 7` | 5V rail for HDMI TX |
| LT9611 `interrupts-extended` | `tlmm 44` | |
| LT9611 3v3 rail | `tlmm 46` | |
| LT9611 1v2 rail | `tlmm 121` | |

The mux polarity is the opposite of what the names suggest. Verify it from
userspace rather than reading the source:

```bash
awk '/gpiochip4/,/gpiochip5/' /sys/kernel/debug/gpio | grep '^ gpio6 '
# expect: gpio6 : out high          (HDMI side)
```

With no MIPI panel fitted the panel driver must leave all three GPIOs alone and
return `-ENODEV`; the mux is already parked on the HDMI side.

## I2C devices

| Device | Bus | Address |
|---|---|---|
| LT9611UXD (this board) | i2c0 | `0x41` |
| LT9611UXC (not fitted) | i2c0 | `0x2b` |
| waveshare panel | i2c3 | `0x45` |

`lt9611uxc` must stay disabled (`CONFIG_DRM_LONTIUM_LT9611C=n`): it also matches
`lontium,lt9611uxd` and will grab 0x41 first, then fail with
`failed to attach dsi to host`.

## Firmware

`/lib/firmware/LT9611UXD.bin` (34697 bytes) is **mandatory** — the LT9611UXD MCU
cannot drive TMDS without it. Installed by
`recipes-quectel/gpu-drm/lontium-lt9611uxd-firmware_1.0.bb`.

The absence is silent: the driver only calls `request_firmware` when the chip
reports version `0`, and this board reports `0x0101`, so probe succeeds anyway.

## Ethernet

| | |
|---|---|
| Controller | YT6801SH (Motorcomm), PCIe0 |
| `perst-gpios` | `tlmm 87 GPIO_ACTIVE_LOW` |
| 3v3 rail | `rtl8111h_3v3_vreg`, enabled by `tlmm 116` (name is historical) |
| M.2 slot | PCIe1, NVMe or 5G (one at a time), pinned to Gen1 |
| MAC address | factory value in `persist`, restored by `quectel-pi-h1-restore-mac.service` |
| Driver needs | `persist` mounted at `/var/persist` (the driver checks `dir_exists`) |

## Known-good state

Captured after the display work landed:

```
panel not connected (-6), DSI stays on LT9611
 gpio6   : out high
 card0-HDMI-A-1  connected  enabled
 mode            2560x1440
 gnome-shell     3 processes, gdm active
```

## Flashing

Board enters EDL via `adb shell 'sudo -n /sbin/reboot edl'` (shows up as
`05c6:9008`). Use `qdl -s ufs`, not `adb push` — a 3.1G tar over adb exec-in
hangs.

EFI partition starts at sector 6, system at 138758. Do not flash `patch*.xml`;
it touches GPT and `persist`.
