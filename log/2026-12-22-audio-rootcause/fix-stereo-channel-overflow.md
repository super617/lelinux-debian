# WCD937x SoundWire channel-map OOB: stereo right-channel loss

## Root cause

The board DTS supplies more TX channel mapping entries than the WCD937x
static TX channel table holds:

- `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts:559`
  `qcom,tx-channel-mapping = /bits/ 8 <1 2 1 1 2 3 3 4 1 2 3 4>;` (12 entries)
- `wcd937x_sdw_tx_ch_info[]` in `sound/soc/codecs/wcd937x-sdw.c` has 11 entries.
- `wcd937x_sdw_rx_ch_info[]` has 8 entries; the RX DT mapping at DTS:548 has
  8 entries, so RX alone is in bounds.

`wcd9370_probe()` counted the DT array and looped
`for (i = 0; i < master_ch_mask_size; i++) wcd->ch_info[i].master_ch_mask = ...`
without bounding `master_ch_mask_size` to the selected table. The TX path
therefore wrote element 11 past the 11-entry TX table. In this build that
out-of-bounds `master_ch_mask` write landed on the adjacent
`wcd937x_sdw_rx_ch_info[0]` (HPH_L) entry, replacing its `ch_mask` with the
12th TX entry value `WCD937X_SWRM_CH_MASK(4) = BIT(3) = 0x8`.

Resulting corruption of output port 1 (HPH_L/HPH_R):
`rx_ch_info[0].ch_mask` (HPH_L) became `0x8` instead of `0x1`, while HPH_R kept
`0x2`. OR-ing both channels gave DP1 `ch_mask = 0xA` instead of the correct
`0x3`, so the SoundWire port did not enable the expected stereo channel mask
and the right PCM channel was effectively lost.

## Debug evidence (temporary `[dbg]` lines, now removed)

These temporary `dev_info` probes were added to observe the port mapping and
have been removed from the working tree, keeping only the clamp fix:

- `sound/soc/codecs/wcd937x.c` (`wcd937x_connect_port`):
  `[dbg] connect ch_id=%u port_idx=%u port_num=%u ch_mask=%#x enable=%d pc_mask=%#x mstr_map=%#x`
- `sound/soc/codecs/wcd937x-sdw.c` (`wcd937x_sdw_hw_params`):
  `[dbg] hw_params i=%d num=%u ch_mask=%#x ch_count=%d active_ports=%d`
- `drivers/soundwire/stream.c` (`sdw_enable_disable_slave_ports`):
  `[dbg] en_dis port num=%u ch_mask=%#x addr=%#x en=%d`

Measured port state with the corrupt mapping versus the clamped build:

- WCD937x slave DP1 port `ch_mask`: `0xA` -> `0x3`
- HPH_L master channel mask: `0x1`

The `0xA` (`0x8 | 0x2`) directly reflects the corrupted HPH_L channel bit,
while after the clamp it becomes the expected `0x3` (`0x1 | 0x2`).

## Fix

Clamp `master_ch_mask_size` to the selected static table size before each
mapping loop in `wcd9370_probe()`:

```c
if (wcd->is_tx) {
	...
	master_ch_mask_size = min(master_ch_mask_size,
				 (int)ARRAY_SIZE(wcd937x_sdw_tx_ch_info));
	for (i = 0; i < master_ch_mask_size; i++)
		...
} else {
	...
	master_ch_mask_size = min(master_ch_mask_size,
				 (int)ARRAY_SIZE(wcd937x_sdw_rx_ch_info));
	for (i = 0; i < master_ch_mask_size; i++)
		...
}
```

Formal patch:
`boards/quectel-pi-h1/kernel/patches/0019-sound-soc-wcd937x-sdw-clamp-channel-mapping-size.patch`

## Verification (no build, no adb)

- `patch -p1 --dry-run` against a temp tree populated from
  `git -C out/quectel-pi-h1/kernel/src show HEAD:sound/soc/codecs/wcd937x-sdw.c`
  succeeded (`dry-run rc=0`).
- Applying the patch to that pristine copy produced a file identical to the
  current working-tree `wcd937x-sdw.c` clamp changes
  (`diff -u` empty), confirming the patch contains only the two clamp hunks
  and no `[dbg]` lines.
- Confirmed `grep -n '\[dbg\]'` finds no remaining probes in
  `wcd937x.c`, `wcd937x-sdw.c`, or `drivers/soundwire/stream.c`.
- Runtime behavior (DP1 `0xA -> 0x3`, HPH_L `0x1`) is from the board debug
  evidence; no new build or flash was performed in this narrow task.
