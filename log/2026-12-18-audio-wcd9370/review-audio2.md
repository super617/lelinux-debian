# Review audio2 — WCD937x 5 ms patch, DMIC DTS/UCM (read-only)

Scope: source, schematic, rootfs and log review only. No code edits, no build,
no board access. Paths are relative to the SDK root unless marked 1.7.

## 1. Patch 0007 — ordering vs. actual transient separation

Files:
- `boards/quectel-pi-h1/kernel/patches/0007-sound-soc-wcd937x-separate-hph-pa-off-from-clsh-collapse.patch`
- Applied source: `out/quectel-pi-h1/kernel/src/sound/soc/codecs/wcd937x.c`
  (`:632-642` HPHR, `:702-713` HPHL)

Verified ordering:
- HPHR POST_PMD does PDM WDOG clear (`:632-633`), clears `ANA_HPH BIT(4)`
  (`:634-635`), sleeps 5 ms (`:638`), then calls
  `wcd_clsh_ctrl_set_state(POST_PA)` (`:639-642`). HPHL is identical with
  `BIT(5)` (`:705-706`, sleep `:709`, POST_PA `:710-713`).
- `wcd_clsh_ctrl_set_state(POST_PA)` maps to
  `_wcd_clsh_ctrl_set_state(..., CLSH_REQ_DISABLE)` (`wcd-clsh-v2.c:844-868`);
  the v3 HPHR/HPHL disable path then calls flyback/buck disable
  (`wcd-clsh-v2.c:556-565` / `:646-655`). So the sleep does sit between the
  PA control write and the class-H buck/flyback collapse in the same callback.

But the claimed *mechanism* is not proven on 7.2:
1. **PA-bit ambiguity.** The event clears `BIT(4)`/`BIT(5)` (`wcd937x.c:634-635`,
   `:706`), while the DAPM PGA widgets use bit shifts 6/7 (`wcd937x.c:2241`,
   `:2245`) and the MBHC field table maps `HPHR/HPHL PA_EN` to masks
   `0x40`/`0x80` (`:155-157`). Which control is the actual HPH PA enable
   (bits 4/5 vs. 6/7) is not demonstrated by these sources; if BIT(4)/BIT(5)
   is not the PA unload, the new sleep does not separate the claimed PA
   transient at all. This is a pre-existing ambiguity, not introduced by
   patch 0007, but it blocks the patch's causal claim.
2. **The only reference is 1.7, not 7.2.** 1.7 has the same 5 ms at the same
   points (`1.7 .../qcom-6.6/sound/soc/codecs/wcd937x.c:655-676`,
   `:738-755`). The 1.7 commit `ab1072f7f0` also changed the GPU
   `disable_irq` path and LT9611 rail timing in the same change, so the 5 ms
   sleep was not isolated; no 7.2 reset/OCP or L17B current measurement exists
   in this task's logs (`board/jack-SUMMARY.txt:12` only says the WCD OCP
   counters stayed 0 during the jack checks, not at playback end).
3. **1.7's later OCP investigation contradicts the playback-end story.** The
   1.7 `log/LDO17-OCP/README.md` records OCP breakpoints at shutdown
   (`:143-152`), explicitly lists "播放结束瞬间 PA 关断瞬态" as an excluded
   hypothesis (`:161`), and records that increasing the PA-off-to-buck delay
   from 5 ms to 20 ms still hit OCP on round 9 (`:139`). The commit message's
   "headphone playback end with display" mechanism is therefore a hypothesis
   carried from 1.7, and 1.7's own later evidence did not confirm it.
4. There is already a 7–20 ms sleep before the PA-bit clear in POST_PMD
   (`wcd937x.c:623-629`, `:694-700`); 0007 adds a separate 5 ms after the
   clear, so it is additive, not a duplicate.

Verdict for 0007: structurally the sleep separates the two register writes,
but it does **not** prove separation of the physical PA/class-H transients,
and the OCP-fix claim is **hypothesis, not measured on 7.2**. Do not call OCP
fixed. Before relying on it, confirm the BIT(4)/BIT(5) control meaning and do a
repeated playback-end A/B on 7.2 with SBL/PMIC reset capture.

## 2. DMIC DTS — supply and pinctrl

Current board DTS:
- `&lpass_va_macro` enables the macro and narrows pinctrl to dmic01:
  `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts:526-530`.
- It does **not** contain the `vdd-micb-supply` that `dmic-design.md` claims
  (`dmic-design.md:147-150`, `:284-289`). The DAPM widget
  `SND_SOC_DAPM_REGULATOR_SUPPLY("vdd-micb", 0, 0)` is at
  `out/.../sound/soc/codecs/lpass-va-macro.c:1450`; with no DT supply,
  `snd_soc_dapm_new_control()` calls `devm_regulator_get()` (`soc-dapm.c:3785`),
  which gets the dummy regulator rather than L17B. The routing
  `"VA DMIC0/1", "vdd-micb"` (`dts:583-584`) therefore models a supply link but
  does not enable/model the real rail. Capture can still work only because
  L17B is already kept on by the always-on LT9611 child and/or boot state.
- The design doc's `vdd-micb-supply = <&vreg_l17b_1p7>` must either be applied
  or removed. If applied, note L17B is shared with WCD9370 `vdd-buck-supply`
  (`dts:494`) and `lt9611_1v2_vreg` `vin-supply` (`dts:161`; always-on at
  `:146`, `:156`) and is the OCP-sensitive rail. A real DAPM reference could
  enable/disable a rail that other devices expect on; check `regulator-always-on`
  and parent/child constraints before adding it.

Schematic/wiring:
- `dmic-design.md:33-44` traces U0701 `DMIC_POWER` to `LDO17B_1V8` through
  populated `R0703` 0R (`R0701` from LDO2C is NM). This matches the design
  claim, but it puts the DMIC on the same rail as WCD9370 VDD_BUCK and LT9611
  1.2 V input. The 1.7 LDO17 report (`1.7/log/LDO17-OCP/HARDWARE-REPORT-LDO17-OCP.md:42-100`)
  lists WCD9370 VDD_BUCK as the main L17B load and notes L17B has no large
  bulk capacitor; adding DMIC load is small but is not an OCP isolation.

Pinctrl:
- Board override selects `lpass_dmic01_clk` / `lpass_dmic01_data`
  (`dts:526-530`), i.e. `gpio6`/`gpio7` with `dmic1_clk`/`dmic1_data`
  (`kodiak.dtsi:3032-3044`), matching the board nets `LPI_DMIC1_CLK` /
  `LPI_DMIC1_DATA` on U0701. The inherited dmic23 pair is dropped; the
  inherited `pinctrl-names = "default"` remains from
  `qcs6490-audioreach.dtsi:60-64`. No mapping defect found.

## 3. UCM snippet — PCM index, mixer controls, verb enable

- `CapturePCM "hw:${CardId},1"` (`dmic-ucm-snippet.conf:18`) matches the actual
  capture device on the current image: `board/arecord-l.txt:2` and
  `board/dmic-control-SUMMARY.txt:31` both show card 0, device 1 =
  `MultiMedia2 Capture`. It also matches upstream QCM6490-IDP `Mic1`
  (`out/.../Qualcomm/qcm6490/QCM6490-IDP/HiFi.conf:31-42`). PCM index is
  therefore verified for the current topology, but must be re-checked after any
  topology rewrite (DP additions can move PCM numbering).
- The include files provide the mixer state and volume:
  `DMIC0EnableSeq.conf:1-6` sets `VA DEC0 MUX=VA_DMIC`,
  `VA DMIC MUX0=DMIC0`, `VA_AIF1_CAP Mixer DEC0=1`, `VA_DEC0 Volume=100`;
  `DMIC1EnableSeq.conf:1-6` does the same for DEC1/DMIC1. **Volume is set inside
  the include; no extra device volume control is required.**
- The snippet itself does **not** set the FE-backend mixer
  `MultiMedia2 Mixer VA_CODEC_DMA_TX_0`; its header (`:2-4`) correctly says to
  add it to `SectionVerb.EnableSequence`. The current board HiFi.conf already
  has it in both verb sequences (`HiFi.conf:9`, `:15`) and also has the `Mic`
  section (`:100-112`), so the current tree is functionally complete; the
  snippet alone would be incomplete if copied without the verb change. Do not
  add the verb route twice; update the snippet comments instead.
- Device name differs only cosmetically: snippet/current `"Mic"`, design sketch
  `"Internal Mic"` (`dmic-design.md:229`). Align if a fixed name matters.
- Both DMIC0 and DMIC1 decoders are enabled for one L/R-strapped microphone
  (`dmic-ucm-snippet.conf:5-6`, `:11-14`); this matches the upstream IDP Mic1
  profile but means one channel is expected silent. Board logs show the source
  and a 2-channel capture opening (`board/dmic-capture-SUMMARY.txt:3`,
  `board/dmic-pipewire-source54.txt`), but acoustic/channel verification remains
  separate.

## Verdict / actionable findings

1. **Patch 0007**: keep only as a hypothesis-driven 1.7 carry-over. The sleep
   placement is structurally between PA-bit clear and class-H collapse, but
   the PA bit meaning is unverified and 1.7's later OCP log contradicts the
   playback-end mechanism; do not claim OCP fixed without a 7.2 A/B and reset
   logs.
2. **DMIC DTS/doc mismatch**: current DTS has no `vdd-micb-supply`, so DAPM uses
   the dummy regulator although the design doc says the real L17B is attached.
   Decide explicitly: either add the supply with shared-rail/always-on handling,
   or keep dummy and correct `dmic-design.md`; do not leave both claims.
3. **UCM**: PCM index and included mixer/volume controls are correct for the
   current image. The FE route in `SectionVerb` is required and is already in
   the board HiFi.conf; `dmic-ucm-snippet.conf` alone is incomplete by design.
   Align names and re-check PCM index after topology changes.
