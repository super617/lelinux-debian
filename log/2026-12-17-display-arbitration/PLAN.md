# Display arbitration: panel -> UXD -> UXC — contract (2026-12-17)

## Required behaviour (user rule)
- MIPI panel connected: the panel driver owns DSI; LT9611UXD and LT9611UXC do
  **not probe at all** (no I2C access to 0x41 / 0x2b).
- No panel: UXD probes first; only if UXD is absent/fails does UXC probe.
  If UXD binds, UXC does not probe.

## Evidence of the bug (log/2026-12-17-incremental-rootfs/boot-serial.log)
```
 9.285  lt9611uxd 0-0041: Failed to write unlock register: -6   (before panel)
10.817  panel detected number:1
10.823  lt9611uxc 0-002b: LT9611 revision ...                   (after panel=1!)
```
Causes: `lcd_info.detected` starts at 2 (owned by the UXD module to avoid a
symbol/defer deadlock), so UXD never waits; UXC passes its check while the
value is not yet 1 (race).

## State machine (lcd_panel_info.h, rewrite its comment to match)
| value | meaning | panel | UXD | UXC |
|---|---|---|---|---|
| -1 | panel not decided (initial) | decides | -EPROBE_DEFER | -EPROBE_DEFER |
|  1 | panel present | owns DSI | -ENODEV, no I2C | -ENODEV, no I2C |
|  2 | no panel | - | probes | -EPROBE_DEFER |
|  3 | UXD failed/absent | - | - | probes |
|  4 | UXD bound | - | - | -ENODEV, no I2C |

## Ownership of the symbol
`lcd_info` is defined + EXPORT_SYMBOL_GPL in **panel-waveshare-dsi.c** with
`.detected = -1`. UXD and UXC use it, so depmod makes modprobe load the panel
module first (no deadlock: the provider is the decider).
Panel driver rules:
- every probe exit that is not -EPROBE_DEFER and happens before the decision
  must set 2 (no panel) — including I2C read failure;
- set 1 only when the panel is confirmed;
- if the panel DT node is absent or disabled (`of_find_compatible_node` +
  `of_device_is_available` in module init), set 2 at module init, so HDMI
  never waits for a panel that cannot probe.
UXD: check the state as the **first** statement of probe (before any I2C,
regulator, GPIO or firmware access). On chip-id/any probe failure after the
check: set 3, return error. On success: set 4.
UXC (patch 0002): same first-statement check per the table.

## Files (single owner: worker `disp`)
- boards/quectel-pi-h1/kernel/drivers/lt9611uxd/lcd_panel_info.h
- boards/quectel-pi-h1/kernel/drivers/lt9611uxd/lontium-lt9611uxd.c
- boards/quectel-pi-h1/kernel/drivers/panel-waveshare/panel-waveshare-dsi.c
- boards/quectel-pi-h1/kernel/patches/0002-lt9611uxc-respect-panel-arbitration.patch
- boards/quectel-pi-h1/board.env: BOARD_KERNEL_REV 6quecpih1 -> 7quecpih1
- skills/display/SKILL.md §1d table
Check: if the panel .c needs to see lcd_panel_info.h, how KERNEL_FILES in
board.env places the files in the tree (include path must still resolve).

## Rules
edit tool only; English; new comments <= 2 lines; keep existing debug prints.
Allowed: the module-only build from skills/kernel-driver-debug §2 (~45 s).
Not allowed: full kernel deb, build-firmware.sh, flashing.

## Acceptance (lead runs on hardware)
Serial log order: panel decision line before any lt9611uxd/lt9611uxc line.
- panel connected: panel line, no "lt9611uxd 0-0041"/"lt9611uxc 0-002b"
  I2C traffic, only "not probing" info lines.
- no panel: "panel not connected", UXD tries, then UXC binds; HDMI lights.
