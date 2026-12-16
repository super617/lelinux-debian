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
| DTS source | `boards/quectel-pi-h1/qcs6490-quectel-pi-h1.dts` (copied into the kernel tree by `fetch-upstream.sh`) |
| DTB | built from that DTS at image build time (not committed) |
| UKI | `linux-quectel-pi-h1.efi` |
| Schematic | `boards/quectel-pi-h1/docs/Quectel-Pi-H1_SCH_V1.3_20251128.pdf` (v1.3, 2025-11-28, 25 sheets) |

When a signal's owner is unclear, read the schematic rather than guessing from
the DTS. Sheet numbers below are from the v1.3 PDF:

| Sheet | Contents |
|---|---|
| 2 | module pinout part 1, `GPIO39_HUBRST`, `FORCE_USB_BOOT` |
| 3 | module pinout part 2, `USB0_*` superspeed pairs, `USB1_DP/DM`, USB GPIOs |
| 16 | **USB 2.0 hub `U1701 CH334F`** (upstream on `USB1_DP/DM`, 4 downstream ports) |
| 17 | VBUS switch `U1702 SGM2594` (`PWREN`), `VBUS_5V` |
| 20 | USB0 (Type-C) ESD/AC coupling, `USB_CC1/2` |
| 21 | Type-C PD/charge front end (`USB_IN1..6`, `CC_OUT`) |
| 22 | `USB_OPTION`, `FORCE_USB_BOOT` strapping |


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

## USB

Two USB controllers, two very different jobs (schematic sheets 3, 16, 17):

| SoC node | Address | Role here | What hangs off it |
|---|---|---|---|
| `usb_1` | `usb@a600000` | OTG / device | Type-C J1501 (this is how `adb` works) |
| `usb_2` | `usb@8c00000` | **host**, USB 2.0 only | hub `U1701 CH334F` → 4 downstream ports `DSP1..DSP4` |

The hub's upstream pair is `USB1_DP/DM` on the module pinout, i.e. the *second*
controller, not `USB0`. `usb_2` is `status = "disabled"` in `kodiak.dtsi`, so a
plain rb3gen2-derived tree never probes it and the four USB-A ports look dead
even though everything downstream of the hub is wired and powered.

Hub-related signals:

| Signal | Where | Notes |
|---|---|---|
| `GPIO39_HUBRST` | `tlmm 39` → `Q1701` → `CH334F` `RESET#/CDP` | transistor inverts: GPIO **high** pulls reset low. `R1711` (pull-up) is not fitted |
| downstream VBUS | `U1702 SGM2594`, `EN = PWREN` (sheet 17) | one switch feeds all four ports' `VBUS_5V` |
| hub supply | `VDD33` (3V3), self-powered | `V5` pin for the internal regulator |
| hub clock | `X1701` 12 MHz crystal (`XI`/`XO`) | not a SoC clock |

What the vendor DTB (factory `dtb_a` image, extracted 2026-12-15) does for
`usb@8c00000`, which is the ground truth to copy:

```
status = "okay";  dr_mode = "host";  maximum-speed = "high-speed";
phys = <&usb_2_hsphy>;  phy-names = "usb2-phy";
snps,dis_u2_susphy_quirk;  snps,dis_enblslpm_quirk;
snps,dis-u2-entry-quirk;   snps,dis-u1-entry-quirk;
phy supplies: vdda-pll = vreg_l10c_0p88, vdda18 = vreg_l1c_1p8,
              vdda33 = vreg_l2b_3p072
```

That block is now in `boards/quectel-pi-h1/qcs6490-quectel-pi-h1.dts`. Expected boot log
once it is applied (`usb_2` was disabled before, so none of this appeared):

```
xhci-hcd xhci-hcd.0.auto: new USB bus registered, assigned bus number 1
hub 1-1:1.0: USB hub found
hub 1-1:1.0: 4 ports detected        <- CH334F, 480 Mbps (idVendor 1a86)
usb 1-1.1: new full-speed USB device  <- keyboard/mouse enumerate here
```

Note the hub itself needs no GPIO handling in Linux: `RESET#` is released by the
vendor UEFI before handoff. Driving `tlmm 39` from the kernel would assert reset
unless the polarity is right, so leave it alone unless a future board rev moves
that net.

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
