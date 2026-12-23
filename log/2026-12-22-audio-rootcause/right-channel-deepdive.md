# Right-channel deep dive (2026-12-22, read-only, no adb/build/flash)

Symptom: left PCM channel drives both ears, right PCM channel is silent in both
ears (measured Headphones playback on Quectel Pi H1, WCD9370 + LPASS RX macro).
Sources read: `out/quectel-pi-h1/kernel/src/` (7.2 tree), vendor
`/home/igni/Downloads/qpi-h1-android16/kernel/qcom-6.6/`, board DTS, topology
`boards/quectel-pi-h1/topology/Quectel-Pi-H1.m4`, `live-state.txt`, TASKS.md.
No live logs for the already-built q6apm instrumentation were available in the
repo (only the two swrm/sdw lines quoted in TASKS.md).

## 1. Exact data path and channel numbering

Playback Headphones (stereo, 48 kHz S16_LE):

1. Userspace (PipeWire -> UCM `HiFi.conf` Headphones) opens the FE PCM
   (`MultiMedia3`, `hw:${CardId},0`), 2ch S16_LE.
2. FE q6apm-dai (`sound/soc/qcom/qdsp6/q6apm-dai.c`): `q6apm_dai_prepare()`
   sets `cfg.num_channels = runtime->channels` (2) and
   `audioreach_set_default_channel_mapping(cfg.channel_map, 2)` ->
   `channel_map = [PCM_CHANNEL_FL=1, PCM_CHANNEL_FR=2]`
   (`q6apm-dai.c:650-655`, `audioreach.c:317-331`).
   FE graph modules in `Quectel-Pi-H1.m4` (`subgraph-stream-vol-playback.m4`):
   `WR_SH -> PCM DEC -> PCM CONV -> LOG`; APM media format is pushed to every
   non-SHMEM module (`q6apm.c:454-481`).
3. DPCM BE `WCD Playback` (`wcd-playback-dai-link`, DTS):
   `sc8280xp_be_hw_params_fixup()` forces `channels->min = channels->max = 2`
   (`sc8280xp.c:220-249`, applied at `:328`), then
   `q6dma_hw_params()` (`q6apm-lpass-dais.c:192-206`) reads
   `hw_param_interval_c(CHANNELS)->max` (2), sets cfg 2ch + map [FL,FR].
   `q6apm_lpass_dai_prepare()` sends that cfg to the BE graph
   (`q6apm-lpass-dais.c:283-320`), device SG `RX_CODEC_DMA_RX_0`
   (codec-DMA playback). Codec DMA module sets `num_channels=2` and
   `active_channels_mask = (1<<2)-1 = 0x3` (`audioreach.c:752-774`).
4. Q6APM codec DMA port `RX_CODEC_DMA_RX_0` (LPASS CDC_DMA RX0) -> LPASS RX
   macro AIF1_PB. LPASS RX macro paths:
   RX0 -> INT0_1 -> HPHL_OUT (logical feed to WCD9370 IN1_HPHL),
   RX1 -> INT1_1 -> HPHR_OUT (logical feed to WCD9370 IN2_HPHR).
   Channel-to-path fixity is described in `lpass-rx-macro.c:1864-1873`:
   CDC_DMA_RX_0 drives RX0/RX1 (`ch_mask` 0x1/0x2/0x3), RX1/RX2 on
   CDC_DMA_RX_1, etc.
5. SoundWire master `swr0` port 1 carries channels 0 and 1
   (`pconfig[1].rx_ch_mask`), slave WCD9370 DP1 channels 0/1.
   - Master map built in `qcom_snd_sdw_startup()` (`sound/soc/qcom/sdw.c:79-125`):
     each codec DAI `get_channel_map()` is called in link order
     `<&wcd9370 0>, <&swr0 0>, <&lpass_rx_macro 0>`; the last result wins for
     `rx_ch[]`/`rx_ch_cnt`, then `swr0`'s `set_channel_map` writes
     `pconfig[]` (`drivers/soundwire/qcom.c:1386-1425`, loop `i=1..max_ports`,
     `if (i < rx_num)`).
   - `wcd937x_get_channel_map()` (`wcd937x.c:2785-2806`) copies
     `master_channel_map[0..14]` and sets `*rx_num = SDW_MAX_PORTS = 15`.
     `wcd937x_connect_port()` fills master mask (`wcd937x.c:1210-1229`) from
     DT `qcom,rx-channel-mapping = <1 2 1 1 2 1 1 2>`
     (`wcd937x-sdw.c:1027-1045`): HPH_L -> master bit0, HPH_R -> master bit1.
   - `rx_macro_get_channel_map()` (`lpass-rx-macro.c:1844-1880`) computes a
     port mask from `active_ch_mask` (bits RX0/RX1 -> 0x3), writes ONLY
     `*rx_slot = mask` (i.e. `rx_ch[0]`) and `*rx_num = active_ch_cnt`
     (`:1877-1878`).
6. WCD9370 input: DT audio-routing `IN1_HPHL <- HPHL_OUT`,
   `IN2_HPHR <- HPHR_OUT` (DTS ~576-582). WCD937x DAPM is separate per
   channel: IN1_HPHL -> RX1 -> RDAC1 -> HPHL_RDAC -> PGA -> HPHL;
   IN2_HPHR -> RX2 -> RDAC2 -> HPHR_RDAC -> PGA -> HPHR
   (`wcd937x.c:2505-2517`); HPHL/HPHR switches enable slave DP1 channel bits 0/1
   via `wcd937x_set_swr_port()` (`wcd937x.c:1348-1372`, controls at
   `:2177-2180`). Schematic confirms jack L=HPH_L, R=HPH_R (no swap).

Measured state consistent with correct transport: master `swrm-map p1=1/0x3`
(both channels), WCD master map `rx1=0x3`, UCM/DAPM mixer state
`RX_MACRO RX0/RX1 MUX=AIF1_PB`, `RX INT0_1<-RX0`, `RX INT1_1<-RX1`, HPHL/HPHR
switches and RDACs on. Therefore the failure is either (a) APM/BE media format
telling the DSP only one functional channel, or (b) an LPASS RX macro
`RX0/RX1` data-channel/port defect that still leaves the software mask 0x3, or
(c) WCD937x HPH path/mode configuration (vendor divergence). PipeWire/userspace
is a cross-check, not the primary suspect because even direct ALSA would use
the same kernel path.

## 2. Ranked root-cause candidates with evidence

### C1 (primary, needs log confirmation): APM/BE media-format channel layout
- `q6apm-lpass-dais.c:195-200` differs from vendor 6.6 (`q6dma_hw_params` vendor
  lines 141-151 uses `params_channels(params)`): 7.2 uses
  `hw_param_interval_c(params, CHANNELS)->max`. If this is not exactly 2 on the
  BE (fixup should make it 2, `sc8280xp.c:232-233`; unconfirmed in live log),
  `num_channels` and `channel_map` can diverge: `audioreach_set_default_channel_mapping()`
  only handles 1/2/4 and leaves zeros otherwise (`audioreach.c:317-331`),
  and the codec-DMA interface sets `active_channels_mask=(1<<num_channels)-1`
  (`audioreach.c:774`) while PCM/MFC packing uses the same `num_channels`
  (`audioreach.c:1202-1246`, `870-905`). A mismatch makes APM see fewer/zero
  mapped channels and duplicate FL to both outputs.
- Vendor 6.6 does not depend on a cfg channel-map at all: it hardcodes
  `channel_mapping[0]=L, [1]=R` in `audioreach_pcm_set_media_format()` /
  `audioreach_shmem_set_media_format()` (`vendor audioreach.c:1095-1101`,
  `1160-1165`). 7.2 relies on `cfg.channel_map` being exactly [1,2] at both FE
  and BE. Confirm with the already-built instrumentation:
  `dmesg | grep -E 'q6apm-fe|q6dma-be|q6apm-be'` must show
  `runtime_ch=2 cfg_ch=2 map=1,2` and
  `interval_ch=2 params_ch=2 cfg_ch=2 map=1,2`. If any differs (e.g.
  `interval_ch=8` or `map=0,0`), this is the root cause.

### C2 (secondary, real bug but not sufficient to explain L-in-both-ears): LPASS
RX macro channel-map bookkeeping corrupts the SoundWire handoff
- `rx_macro_mux_put()` (`lpass-rx-macro.c:2473-2516`) increments
  `active_ch_cnt[dai_id]` on every non-zero write without comparing the old
  value (`:2513-2515`). Repeated UCM `cset` writes inflate it; the observed
  `rx_cnt=15` in TASKS.md is ambiguous between WCD's fixed 15
  (`wcd937x.c:2800-2804`) and an inflated `active_ch_cnt` from LPASS RX macro
  being last in `qcom_snd_sdw_startup()`.
- `rx_macro_get_channel_map()` (`:1877-1878`) writes only `rx_slot[0]` and uses
  `active_ch_cnt` as `rx_num`. If `active_ch_cnt < 2`, `qcom_swrm_set_channel_map()`
  (`drivers/soundwire/qcom.c:1410-1421`, `if (i < rx_num)`) never programs port 1
  (both ears silent); if inflated, it marks ports 2..14 valid with stale/zero
  masks. In the measured state port 1 is `1/0x3`, so this bug is currently
  latent/benign for port 1 but must be fixed; it cannot by itself make channel 0
  appear on channel 1 while masking channel 1.
- Evidence needed: per-DAI line `sdw-map dai ... rx_cnt=...` (already added at
  `sdw.c:100-106`) shows whether `lpass_rx_macro` returned 15.

### C3 (configuration divergence): WCD9370 HPH class-H/compander mode
- Vendor mixer path uses `RX HPH Mode=CLS_AB_HIFI`, `RX_HPH PWR Mode=LOHIFI`,
  `RX_COMP1/2 Switch=1`; live state has `CLS_H_LOHIFI` and companders off
  (`vendor-analysis.md` §3-4; `live-state.txt`). `wcd937x` code accepts both
  (`wcd937x.c:1230-1262`). This can disable/attenuate an HPH path but does not
  by mechanism duplicate channel 0 to HPH_R; ranked below C1/C2 as an A/B test.

### C4 (low): WCD9370 static SoundWire channel map / slave DP1
- DT matches QCM6490-IDP reference and master `p1=1/0x3` was observed; slave
  `port_config[0].ch_mask` should be 0x3 after both HPH switches are on
  (`wcd937x-sdw.c:22-31`, `wcd937x.c:1348-1372`). Only if the slave port config
  lost the ch1 bit would channel 1 be dropped at the codec. Unverified because no
  slave DP1 register dump was captured.

### Non-candidate ruled out by source
- Topology `Quectel-Pi-H1.m4`: WCDRX playback is the plain codec-DMA device
  subgraph; stream graph has PCM DEC/CONV/LOG, no explicit channel duplicator in
  the m4 wrappers (included `subgraph-device-codec-dma-playback.m4` not read,
  marked unverified).
- Analog/DT L-R swap: ruled out by schematic and DT mapping.

## 3. Candidate patch

Not saved as `candidate-right-channel.patch`: confidence in a single kernel
root cause is below threshold without the already-instrumented dmesg lines.
Minimal candidate diffs to apply only after the tests below confirm:
1. If `interval_ch`/`params_ch` mismatch: change
   `q6apm-lpass-dais.c:195` to `params_channels(params)` (and `:164` for HDMI).
2. Independently, make `rx_macro_mux_put()` idempotent (return 0 when old
   `rx_port_value == rx_port_value`) and use
   `hweight_long(active_ch_mask[dai->id])` for `*rx_num` in
   `rx_macro_get_channel_map()`.
3. If C3 confirmed: UCM change only (vendor HPH mode + companders), no kernel
   patch.

## 4. On-board tests (one variable each, no rebuild needed except #1 logs)

Test 1 — capture the already-built q6apm instrumentation during Headphones
playback:
```
dmesg -w | grep -E 'q6dma-be|q6apm-fe|q6apm-be|sdw-map|swrm-map'
aplay -D plughw:0,2 -f S16_LE -r 48000 -c 2 left440_right0.wav
aplay -D plughw:0,2 -f S16_LE -r 48000 -c 2 left0_right880.wav
```
(use the actual card/device; UCM Headphones PlaybackPCM is `hw:${CardId},2`).
Distinguishes C1 vs C2: expected healthy lines are
`q6apm-fe runtime_ch=2 cfg_ch=2 map=1,2`,
`q6dma-be interval_ch=2 params_ch=2 cfg_ch=2 map=1,2`,
`q6apm-be ch=2 map=1,2`, `sdw-map dai lpass_rx_macro rx_cnt=2 rx0=0x3`,
`swrm-map p1=1/0x3`. If map/num_channels is wrong -> C1. If LPASS `rx_cnt=15`
but map is 1,2 and p1=0x3 -> C2 bookkeeping only, keep looking downstream.

Test 2 — bypass PipeWire and LPASS RX mixers on the board to localize the
duplication:
```
# A: direct ALSA stereo (rules out PipeWire/UCM channelmapper)
aplay -D plughw:0,2 left440_right0.wav ; aplay -D plughw:0,2 left0_right880.wav
# B: apply the already-pending manual LPASS swap, then replay both files
amixer -c 0 cset "name='RX INT0_1 MIX1 INP0' RX1"
amixer -c 0 cset "name='RX INT1_1 MIX1 INP0' RX0"
```
Expected: if direct ALSA still gives 440 in both ears, the bug is in kernel
path (C1/C2/C3/C4). With the mixer swap: (i) 440 only in right ear and 880
only in left ear => original RX0/RX1->INT paths were correct, duplication is
upstream (C1 APM/SWR); (ii) 440 still in both ears => both HPH paths are being
fed from RX0/ch0 or the switch has no effect (C1 APM duplicating, or LPASS RX
macro routing); (iii) left stays silent/right 440 only => RX1 path/ch1 is dead
downstream (C2/C4/WCD).

Test 3 — single-variable WCD9370 mode A/B (C3):
```
amixer -c 0 cset "name='RX HPH Mode' CLS_AB_HIFI"
amixer -c 0 cset "name='RX_HPH PWR Mode' LOHIFI"
amixer -c 0 cset "name='HPHL_COMP Switch' on"   # names per live-state: RX_COMP?
amixer -c 0 cset "name='HPHR_COMP Switch' on"
```
(use the exact card control names from `amixer -c 0 contents`; live-state lists
`HPHL_COMP Switch`/`HPHR_COMP Switch`.) Replay left-only/right-only. If channel
behavior changes, it is a codec mode issue, not transport.

Test 4 — codec slave DP1 check (C4): dump WCD937x registers via the SoundWire
debugfs/regmap if present and verify DP1 channel mask has both bits and RX1/RX2
paths; also try swapping DT `qcom,rx-channel-mapping` second pair (1<->2) as a
single-variable experiment only if Tests 1-3 rule out C1/C2/C3.

Unverified in this offline analysis: actual q6apm instrumentation values,
LPASS `active_ch_cnt` value/log line per codec DAI, slave DP1 register mask,
and the included topology `.m4` body.
