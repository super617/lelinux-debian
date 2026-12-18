# Line Out (WCD9370 AUX -> AW8010) noise/stutter: 1.7 research and new-arch fix

Board: Quectel Pi H1 (QCS6490), kernel 7.2 (QLI 2.1) tree.
Scope: board DTS and board UCM only. No board access in this task; all runtime
statements below are unverified on hardware unless a log under `board/` is cited.

## 1. 1.7 reference commits (6.6 tree)

Read in `/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01` kernel
`sources/quectel-src/kernel/qcom-6.6`:

| Commit | What it does |
|---|---|
| `687854ed9c` | Drives PA (tlmm142) and headset GPIOs always on at codec probe. |
| `7f9ee2b700` / `817eb690d5` | Pop at playback start/end: PA enable moved to DAPM `POST_PMU` and disable to `PRE_PMD`, instead of probe-time always-on. |
| `df56ffecaa` | Moves PA control from `wcd937x.c` to `lpass-rx-macro.c`; adds DTS `pa-gpios`; sets PA after short delays. |
| `be5f536bb7` | Replaces hardcoded GPIO 689 with DTS `pa-gpios`. |
| `5617174f7d` | Routes speaker/Line Out through codec AUX/LO path (not HPH); controls PA on `RX INT2_1 INTERP` DAPM events (POST_PMU on, POST_PMD off). This is the vendor `pa-gpios` hack we do not copy. |
| `e8b1f61911` | Speaker noise floor ("底噪"): (a) AUX DAC sample-edge bit (`EAR_DAC_CON` bit7) differs from wcd938x; (b) `AUX_GAIN_CTL` bit0 was set at PRE_PMU and never cleared at POST_PMD, so the AUX DAC stayed enabled after playback and the external PA amplified its idle noise. Also enables PDM watchdogs to match HPH. |
| `572a909d1c` | Speaker stutter ("断续"): path was mono RX0 -> `RX INT2_1` while PAL/codec DMA ran 2 channels; adds right channel `RX_MACRO RX1 MUX=AIF1_PB` + `RX INT2_2 MUX=RX1`, plus `RX_RX3 Digital Volume=124`, and changes `qcom,ports-sinterval-low` port 4 from `0x03` to `0x07` (`<0x03 0x3f 0x1f 0x07 0x03>`). |
| `c7a3414b12` | Companion to 572a909d1c: PAL speaker sink `audio.position` mono -> `[FL FR]` and resourcemanager speaker channels 1 -> 2. New arch uses sc8280xp machine driver, which already forces 2 channels for WCD playback, so PAL config is not applicable. |
| `b4c4a92aba`, `07feb6617a` | Mixer path mutual exclusion: every path must clear the other path's controls, not only set its own. Applied to our UCM enable/disable sequences. |

Root cause of the Line Out noise/stutter split:
- Continuous/idle noise floor: PA kept enabled (old image hog left GPIO142 high),
  plus (in 1.7) AUX DAC not disabled at POST_PMD. New arch removes the always-on
  GPIO state; PA is only powered while DAPM has the AUX path active.
- Playback stutter: graphics/audio backend sends stereo, but `sc8280xp`'s WCD
  playback `be_hw_params_fixup` forces `channels = 2` (`sc8280xp.c:205-206`) and
  the DPCM link uses the two RX channels. The old draft only wired RX0 ->
  `RX INT2_1`; right channel RX1 was left at `ZERO`, and SWR RX port 4 (LO)
  had kodiak's default sinterval `0x03`.

## 2. New-architecture implementation (measured only by build; runtime unverified)

### DTS `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`
1. `&swr0` override:
   `qcom,ports-sinterval-low = /bits/ 8 <0x03 0x3f 0x1f 0x07 0x03>;`
   Kodiak 7.2 has `<0x03 0x3f 0x1f 0x03 0x03>` (`kodiak.dtsi:2733`). The
   override changes only SWR RX port 4 (LO) low sinterval 0x03 -> 0x07, same
   as 572a909d1c. Revert by deleting this property in `&swr0`.
2. PA DAPM via upstream `simple-audio-amplifier` (`aw8010`, `aux-devs`):
   - DTS has no `aw8010_shutdown_hog` / `gpio-hog` (already absent in current
     board file); `aw8010_default` parks tlmm142 low at pinctrl/default and the
     driver gets `enable-gpios` with `GPIOD_OUT_LOW`.
   - `simple-audio-amplifier` is built as module
     (`CONFIG_SND_SOC_SIMPLE_AMPLIFIER=m`, `snd-soc-simple-amplifier.ko`).
   - Driver `simple_amp_power_event()` is attached to `DRV` widget with
     `POST_PMU` (set GPIO) and `PRE_PMD` (clear GPIO) (`simple-amplifier.c:93-118`).
   - DAPM power ordering (`soc-dapm.c:dapm_up_seq/dapm_down_seq`): up runs
     DAC(8) -> mixer(9) -> PGA(10) -> OUT_DRV(12), so PA enable runs after
     WCD9370 AUX/RX path is powered. Down runs OUT_DRV(5) before PGA(6)/
     mixer(7)/DAC(8), so PA disable runs before the AUX path is powered down.
     Thus PA is off at idle and only enabled during playback.
   - `&sound` model stays `"Quectel-Pi-H1"`.
3. Note on polarity: schematic net is named `SHUTDOWN`; measured old image has
   `gpio142 out high` with PA enabled (`board/lineout-after-enadev.txt`, 1.7
   driver set 1 to enable). Current DTS therefore keeps `GPIO_ACTIVE_HIGH`
   (high = enable, low = disable). Do not invert without board measurement.

### UCM `boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf`
- Line Out enable is now stereo end-to-end:
  `RX_MACRO RX0 MUX=AIF1_PB`, `RX INT2_1 MIX1 INP0=RX0` (left) and
  `RX_MACRO RX1 MUX=AIF1_PB`, `RX INT2_2 MUX=RX1` (right); disable clears both
  paths plus `AUX_RDAC Switch` / `LO Switch`.
- Verified control names/enums in 7.2 `lpass-rx-macro.c`: `RX_MACRO RX0 MUX`
  and `RX_MACRO RX1 MUX` have `AIF1_PB`; `RX INT2_1 MIX1 INP0` has `RX0`,
  `RX INT2_2 MUX` has `RX1` (`rx_int_mix_mux_text[]`, `rx_macro_mux_text[]`).
- Upstream 7.2 has **no** `RX_RX3 Digital Volume` control: only `RX_RX0/RX_RX1
  /RX_RX2 Digital Volume` exist (`lpass-rx-macro.c:2996-3021`); `RX_RX3` is an
  unmodified DAPM mixer (`line 3182`). Therefore 1.7's `RX_RX3 Digital
  Volume=124` was not ported; `RX_RX0/RX_RX1 Digital Volume` remain at
  rx-macro init default 84.
- Headphones enable now also clears `RX INT2_2 MUX` and `RX_MACRO RX1 MUX`
  (mutual exclusion, per 07feb6617a): Line Out and Headphones cannot both keep
  the RX1 path open.

## 3. Hardware test plan (not run here; board access required)

Keep one variable per test:
1. `sinterval` only: flash UKI with DTS override, keep old UCM Line Out routing
   (or compare DTS before/after sinterval override); play 48k stereo, listen for
   stutter.
2. Stereo routing only: with sinterval fixed, apply new HiFi.conf via UCM and
   confirm `RX_MACRO RX1 MUX=AIF1_PB`, `RX INT2_2 MUX=RX1`, `RX INT2_1 MIX1
   INP0=RX0`, `LO Switch=On`, `AUX_RDAC Switch=On`; verify PA GPIO142 is low
   when idle and high only during playback.
3. Compare full image with `e8b1f61911` kernel-side fixes only if residual idle
   noise remains after PA is actually off at idle; those codec changes are not
   included in this board-only change.

## 4. Build evidence

Ran (board access forbidden, so no flash/runtime test):

```
tools/build-kernel-deb.sh quectel-pi-h1 > log/2026-12-18-audio-wcd9370/build-lineout.log 2>&1
# rc=0; published out/quectel-pi-h1/local-repo/linux-image-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-12quecpih1_arm64.deb
tools/make-uki.sh quectel-pi-h1 >> log/2026-12-18-audio-wcd9370/build-lineout.log 2>&1
# rc=0; out/quectel-pi-h1/linux-quectel-pi-h1.efi (PE machine 0xaa64, .dtb section present)
```

DTB sanity line in build log: `board DTB qcom/qcs6490-quectel-pi-h1.dtb 1 hit(s)`.
Backups before edit: `/tmp/qcs6490-quectel-pi-h1.dts.bak-lineout-162353`,
`/tmp/HiFi.conf.bak-lineout-162353`.
Runtime result is unverified (no board access).
