# Kernel audio analysis (2026-12-22)

Scope: source read of `out/quectel-pi-h1/kernel/src/` plus
`boards/quectel-pi-h1/kernel/patches/0007..0010` and the board DTS/UCM.
No board access, no build, no tracked-file modifications. Runtime facts are
from `log/2026-12-22-audio-rootcause/live-state.txt` and PLAN.md only.

## 1. Headphones: left silent, right plays left-channel audio

### What is correct in the source (do not patch these first)
- Board DTS lines 538-548 match the QCM6490-IDP reference exactly:
  `qcom,rx-port-mapping = <1 2 3 4 5>` and
  `qcom,rx-channel-mapping = <1 2 1 1 2 1 1 2>`.
  `wcd937x-sdw.c:22-24` defines HPH_L = port 1 ch bit 0 and HPH_R = port 1
  ch bit 1; `wcd937x-sdw.c:1027-1045` loads the master channel masks from
  DT (`HPH_L -> BIT(0)`, `HPH_R -> BIT(1)`).
- `wcd937x.c:1210-1229` (`wcd937x_connect_port`) builds
  `master_channel_map[m_port_map[1]] |= (BIT(0)|BIT(1))` (master port 1
  mask 0x3). `wcd937x.c:2785-2803` exports that array as rx_slot[0..14],
  so rx_slot[1] = 0x3 for the HPH port.
- WCD937x DAPM is stereo and separate: `wcd937x.c:2505-2517`
  IN1_HPHL -> RX1 -> RDAC1 -> HPHL_RDAC -> HPHL PGA -> HPHL, and
  IN2_HPHR -> RX2 -> RDAC2 -> HPHR_RDAC -> HPHR PGA -> HPHR.
  UCM's included `codecs/qcom-lpass/rx-macro/HeadphoneEnableSeq.conf`
  sets RX0/RX1 -> AIF1_PB, INT0_1 <- RX0, INT1_1 <- RX1.
  `live-state.txt:177-205` confirms that exact stereo state is present.

### Actual kernel defect found (LPASS RX macro channel-map bookkeeping)
File: `sound/soc/codecs/lpass-rx-macro.c`.
- `rx_macro_mux_put()` lines 2485-2515 increments
  `rx->active_ch_cnt[dai_id]` on **every** write of a non-zero enum value,
  with no comparison against the previous `rx_port_value[widget->shift]`.
  Repeated UCM `cset` of the same `AIF1_PB` selection therefore inflates
  `active_ch_cnt` while `active_ch_mask` still has only RX0/RX1 bits set.
- `rx_macro_get_channel_map()` lines 1844-1882 computes the mask from the
  bit count (lines 1857-1872), writes only the scalar `*rx_slot = mask`
  (line 1877, i.e. rx_slot[0]), and sets `*rx_num = active_ch_cnt` (line
  1878). It does not fill the per-port array indexed by SoundWire master
  port the way `wcd937x_get_channel_map()` does.
- `sound/soc/qcom/sdw.c:79-110` (`qcom_snd_sdw_startup`) iterates all codec
  DAIs in the link, collects one shared `rx_ch[]`/`rx_ch_cnt`, and passes
  it to every codec DAI's `set_channel_map`. In the DTS link order
  (`qcs6490-quectel-pi-h1.dts:608-614`) `lpass_rx_macro` is last, so its
  `rx_macro_get_channel_map()` overwrites `rx_ch[0]` and `rx_ch_cnt`
  (previously filled by `wcd937x_get_channel_map()`).
- `drivers/soundwire/qcom.c:1390-1418` (`qcom_swrm_set_channel_map`) then
  configures master `pconfig[i].rx_ch_mask = rx_slot[i]` only for
  `i < rx_num` (loop starts at i=1). With `active_ch_cnt == 1` the master
  port 1 mask is never written; with an inflated count > 2 stale/zero entries
  from `rx_ch[2..]` are marked valid. `qcom_swrm_port_enable()`
  (`drivers/soundwire/qcom.c:1157-1174`) applies that mask to the hardware
  port.

Causal chain: repeated/conditional UCM writes make `active_ch_cnt` disagree
with `hweight(active_ch_mask)` -> `rx_macro_get_channel_map()` returns a
wrong `rx_num` and overwrites the codec channel map -> SoundWire master port
1 channel mask is wrong or absent -> channel-to-HPH misroute (observed:
right ear receives channel 0, left silent). The exact live `active_ch_cnt`
and `pconfig[1].rx_ch_mask` were not dumped, so the final L/R swap step is
inferred, not directly measured.

Minimal patch proposal:
1. In `rx_macro_mux_put()` before line 2494, return 0 when
   `rx_port_value == aif_rst` (idempotent writes must not change counters).
2. In `rx_macro_get_channel_map()` use `hweight_long(rx->active_ch_mask[dai->id])`
   for `*rx_num` (or only accept/channel-map from the WCD codec in the
   sc8280xp/q6apm link path; do not let lpass-rx-macro overwrite
   `rx_ch[0]`/`rx_ch_cnt` in `qcom_snd_sdw_startup`).
3. UCM side (worker 2): board `HiFi.conf:84` clears `RX_MACRO RX1 MUX`
   to ZERO in Headphones' local sequence while the included
   `HeadphoneEnableSeq.conf` sets it to AIF1_PB; execution order is
   order-dependent (live state ended at AIF1_PB). Remove the conflicting
   local clear or make it the last write so the intended route is explicit.

## 2. Jack: `Impedance detect ramp error, c1=2, x1=0x0`, Headphone/Mic Jack off

### Source chain
- Poll fallback (patch 0008, in-tree `wcd937x.c:1978-2009`):
  `wcd937x_mbhc_plug_state()` reads `0x305b` bit 4
  (`WCD937X_MBHC_MOISTURE_DET_STATUS_PLUG`, `wcd937x.h`), returning 1 for
  the measured `0x305b=0x30`.
- `wcd_mbhc_plug_poll_fn()` (`wcd-mbhc-v2.c:1700-1765`) debounces 3 x 200 ms
  and calls `wcd_mbhc_plug_poll_report(true)` (lines 1673-1700). That sets
  `insert_pending=true`, clears `current_plug`, biases MIC_BIAS_2 and calls
  `wcd_mbhc_adc_detect_plug_type()` (lines 566-590), which schedules
  `correct_plug_swch`.
- `wcd_correct_swch_plug()` (`wcd-mbhc-v2.c:1244-1440`) unconditionally runs
  `wcd_mbhc_compute_impedance()` when HPH PA is off and `linein_th != 0`
  (lines 1285-1288; helper lines 381-396). That calls
  `wcd937x_wcd_mbhc_calc_impedance()` -> `wcd937x_mbhc_zdet_ramp()` ->
  `wcd937x_mbhc_get_result_params()` (`wcd937x.c:1561-1615`).
  The Z-det read gets `c1=2, x1=0x0`; `if (!c1 || !x1)` at
  `wcd937x.c:1576-1586` logs `Impedance detect ramp error, c1=2, x1=0x0`
  and jumps to `ramp_down` without setting `*zdet`, so the caller writes
  `zl=zr=0`.
- After that the ADC read (`wcd_measure_adc_once(MUX_CTL_IN2P)`,
  `wcd-mbhc-v2.c:1289-1315`) decides `plug_type` and should report via
  `wcd_mbhc_find_plug_and_report()` (`wcd-mbhc-v2.c:526-550`). If the ADC
  read fails (returns <0), lines 1304-1311 treat it as retryable, call
  `wcd_mbhc_plug_poll_retry()` and return without reporting.
- `wcd_mbhc_plug_poll_retry()` (lines 173-181) resets `insert_pending=false`,
  `plug_poll_prev = reported_present` (false), dbnc=2. But on the normal
  poll path `wcd_mbhc_plug_poll_report(true)` lines 1679-1690 sets
  `insert_pending=true` and returns before any report; `wcd_mbhc_plug_poll_fn()`
  then unconditionally stores `plug_poll_prev = present` (line 1697-1700).
  Subsequent polls see `present == plug_poll_prev` and never retry while
  `insert_pending` remains true and `reported_present` is false. A single
  failed classification after replug therefore leaves both jack controls
  off even though `0x305b` bit 4 says plugged.
- The ramp read itself is also not a valid impedance measurement on this
  board/state: it is performed before the first ADC classification and
  produces zdet=0, so it cannot distinguish lineout (`zl,zr > linein_th`)
  and only adds a failure/log path; it should not gate jack reporting.

Minimal patch proposal:
1. In `wcd_correct_swch_plug()` skip `wcd_mbhc_compute_impedance()` when
   `mbhc_cb->mbhc_plug_state` is present (poll-mode classification is by
   ADC, not z-det); alternatively in `wcd_mbhc_report_plug_insertion()`
   ignore z-det results when `mbhc_plug_state` is set.
2. In `wcd_mbhc_plug_poll_fn()` / `plug_poll_report()` do not advance
   `plug_poll_prev` to `true` unless the insertion report actually completed
   (`reported_present == true`), and let a poll retry re-arm
   `wcd_mbhc_adc_detect_plug_type()` when `insert_pending` is still set
   without a report. This converts the permanent stuck-off state into
   bounded retries.
3. Nice-to-have in `wcd937x_mbhc_get_result_params()`: on `!x1` treat as
   measurement failure (-EAGAIN) and do not assign a 0-ohm zdet; but this is
   secondary once poll mode skips z-det.

## 3. Line Out: no sound under current state

- Kernel DAPM for AUX/LO is a single explicit path in `wcd937x.c:2519-2525`:
  `IN3_AUX -> RX3 -> RDAC4 -> AUX_RDAC(Switch) -> AUX PGA -> AUX`.
  `AUX_RDAC Switch` and `LO Switch` are the mixer/port gates
  (`wcd937x.c:2190-2208`, `wcd937x.c:2250-2260`); the machine route
  `"IN3_AUX" <- "AUX_OUT"` (`qcs6490-quectel-pi-h1.dts:576-582`) feeds the
  AW8010 PA.
- In the captured live state `live-state.txt:106-238`:
  `RX INT2_1 MIX1 INP0 = ZERO`, `RX INT2_2 MUX = ZERO`,
  `AUX_RDAC Switch = off`, `LO Switch = off`, while the enabled route is
  Headphones (`RX INT0_1 MIX1 INP0 = RX0`, `RX INT1_1 MIX1 INP0 = RX1`).
  Therefore the kernel AUX/LO DAPM path is intentionally unpowered in that
  state; the problem is not missing kernel AUX support but the UCM/profile
  route selection: profile 2 (`HiFi (DisplayPort, HDMI, Headset Mic, Line Out, Mic)`)
  has `[Out] Line Out` route marked `unknown`, `[Out] Headphones` `no`,
  while the residual running sink is the Headphones sink and
  `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia3` is the shared FE/BE route.
- UCM Line Out EnableSequence (`HiFi.conf:130-157`) sets `RX_MACRO RX0/RX1
  MUX=AIF1_PB`, `RX INT2_1 MIX1 INP0=RX0`, `RX INT2_2 MUX=RX1`,
  `AUX_RDAC Switch=1`, `LO Switch=1`; Headphones EnableSequence
  (`HiFi.conf:78-85`) clears `AUX_RDAC=0`, `LO Switch=0`, INT2 controls.
  These two devices share `PlaybackPCM hw:${CardId},2` and are declared
  `ConflictingDevice`. When WirePlumber routes to Line Out but does not
  execute its EnableSequence (route `unknown`), the kernel controls stay in
  the Headphones/off state, so Line Out is silent.

Minimal patch proposal (userspace/UCM, not kernel):
- Ensure the active profile exposes and activates the `[Out] Line Out` route
  (remove/fix the `ConflictingDevice` split; keep `PlaybackFormat S16_LE`).
- Make the Line Out device sequence the last writer of the shared controls
  and add an explicit `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia3` enable for
  that route only, with Headphones clearing it and vice versa; do not rely on
  an implicit profile route.
- Kernel side: no change needed for Line Out; verify by asserting
  `RX INT2_1 MIX1 INP0=RX0`, `RX INT2_2 MUX=RX1`, `AUX_RDAC Switch=1`,
  `LO Switch=1` and seeing `AUX_RDAC`/`LO Switch` on before blaming codec PA.

## Patch 0007..0010 review notes (scope of this task)
- 0007 only inserts 5 ms delays before class-H POST_PA in
  `wcd937x.c:635-640` and `706-711`; no channel/jack/LO effect.
- 0008/0009/0010 are present in the built tree (matches patch contents):
  poll fallback (`wcd-mbhc-v2.c:1700-1765`), ADC-first classification with
  retry (`wcd-mbhc-v2.c:1279-1315`), suspend/shutdown lifecycle
  (`wcd-mbhc-v2.c:1750-1810`, `wcd937x.c:2070-2135`). Their main defects
  relevant to the observed symptoms are the stuck `plug_poll_prev` /
  `insert_pending` retry gate and the unconditional z-det call in
  `wcd_correct_swch_plug()` described above.

Unverified items: no live register dump of `active_ch_cnt`, SWR master
`pconfig`, or `0x305b` paired unplug state was available to this worker;
those would confirm the final channel-mask and retry-state hypotheses.
