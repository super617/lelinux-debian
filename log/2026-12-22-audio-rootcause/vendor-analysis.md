# Vendor / schematic analysis (read-only, 2026-12-22)

Scope: schematic V1.3 (`boards/quectel-pi-h1/docs/Quectel-Pi-H1_SCH_V1.3_20251128.pdf`,
sheets 5-6), Quectel Android BSP mixer paths, board UCM, prior logs. No adb,
no build, no tracked-file changes. Evidence is from PDF text/vector geometry
(`pdftotext -layout` + PyMuPDF coordinates); rendered images were not viewable.

## 1. Schematic: L/R and jack wiring (sheets 5-6)

Sheet 5 `U0601` WCD9370 pins: `HPH_L`, `HPH_R`, `HPH_REF`/`HPH_REF_CODEC`,
`MIC2_P_CODEC`/`MIC2_N_CODEC`, `AMIC2_INP/INM`, `HS_DET`, two `MBHC_HSDET_*`.

Sheet 6 `J0701` (`11-058146F-C`) contacts and paths:

| Jack pin | Jack label | Path to codec |
|---|---|---|
| 4 | `L AUDIO` | `B0707` -> `R0723` 33R -> `HPH_L` |
| 3 | `R AUDIO` | `B0709` -> `R0724` 33R -> `HPH_R` |
| 2 | `MIC+` | `B0705` -> `R0722` 0R -> net `MIC2_P` |
| 1 | `GND` | `R0714` 0R + `B0701` -> net `HPH_REF` |
| 6 | `DETECT` | `R0718` 20K -> `HS_DET` (sheet 5 MBHC) |

L/R are **not swapped in the schematic**: jack L (pin 4) is HPH_L and jack R
(pin 3) is HPH_R. The right-ear-plays-left symptom is a codec/mixer routing
issue, not jack wiring. `HS_DET` is the only jack-contact signal reaching the
codec; there is no separate `SW_DET`/`ELECT_INS_REM` net (matches
`log/2026-12-18-audio-wcd9370/jack-design.md` §2).

## 2. OMTP / EU crossover `U0702`, `U0703` (sheet 6)

Both are `SGM3718YUWQ10G/TR` dual SPDT switches. Their `IN1`/`IN2` pins (4/8)
are tied together and driven from net `GPIO_AUDIO` (TLMM GPIO8; DTS
`us-euro-gpios = <&tlmm 8 GPIO_ACTIVE_HIGH>`, pinctrl `us_euro_hs_sel`,
`bias-pull-down`) via 0R `R0702` (U0702) and `R0709` (U0703). Both channels of
each chip are paralleled (NO1/NO2 tied, NC1/NC2 tied).

Exact net connectivity from PDF line geometry:

- `U0702` (`COM1=COM2=HPH_REF_CODEC`): `NO1/NO2` -> net `MIC2_P` (jack pin 2);
  `NC1/NC2` -> net `HPH_REF` (jack pin 1).
- `U0703`: `COM1` -> `MIC2_P` (pin 2), `COM2` -> `HPH_REF` (pin 1);
  `NO2/NC1` -> `MIC2_P_CODEC`; `NO1/NC2` -> `R0710` 0R -> GND.
- `R0707` (`MIC2_P_CODEC`<->`MIC2_P`) and `R0708`
  (`HPH_REF_CODEC`<->`HPH_REF`) are `NM-0R` (not mounted); the switches select
  polarity.

Therefore state A routes pin2=`MIC2_P_CODEC`, pin1=`HPH_REF_CODEC` (+ GND via
U0703/R0710); state B routes pin2=GND, pin1=`MIC2_P_CODEC`. From the measured
1.7 reference in `jack-design.md` §3.2/§4.4 (`4b6e1b8282`): `us-euro` low left
the mic shorted to GND; high fixed headset-mic capture. Thus **GPIO8 HIGH =
EU/OMTP, LOW = US/CTIA** (inferred from schematic crossover + measured 1.7
result; SGM3718 datasheet truth table is not in the tree).

7.2 driver: `out/quectel-pi-h1/kernel/src/sound/soc/codecs/wcd937x.c:3031`
requests `GPIOD_OUT_LOW`; `wcd937x_swap_gnd_mic()` (2738-2750) only toggles the
current level. A stuck low is consistent with an OMTP mic shorted to GND.

## 3. Android BSP mixer-path reference

Read: `mixer_paths_qcs6490virtualsndcard.xml` and `mixer_paths_qcm6490_idp.xml`
in `/home/igni/Downloads/qpi-h1-android16/device/quectel/quecpi/audio/`.
Their `headphones` path is identical (virtual 456-478, idp 459-481):

```
HPHL_RDAC Switch=1  HPHR_RDAC Switch=1  HPHL Switch=1  HPHR Switch=1
RX_HPH PWR Mode=LOHIFI       RX HPH Mode=CLS_AB_HIFI
RX_MACRO RX0 MUX=AIF1_PB     RX_MACRO RX1 MUX=AIF1_PB
RX INT0_1 MIX1 INP0=RX0 (L)  RX INT1_1 MIX1 INP0=RX1 (R)
RX INT0 DEM MUX=CLSH_DSM_OUT RX INT1 DEM MUX=CLSH_DSM_OUT
RX_COMP1 Switch=1            RX_COMP2 Switch=1
RX_RX0 Digital Volume=80     RX_RX1 Digital Volume=80
HPHR Volume=20               HPHL Volume=20
```

Initial/global controls: `HPHL/HPHR_COMP Switch=0`, `AUX_RDAC Switch=1`,
`HPHL/HPHR_RDAC Switch=0`. The Android `line` path is literally
`<path name="headphones"/>`; there is no separate stereo AUX device. Android
`speaker` path (lines 290-296) is the mono AUX/LO path: `AUX_RDAC Switch=1`,
`RX_MACRO RX0 MUX=AIF1_PB`, `RX INT2_1 MIX1 INP0=RX0`,
`RX_RX2 Digital Volume=124`, `LO Switch=1` (no INT2_2/RX1). Headset mic
`amic2` (255-263): `TX DEC0 MUX=SWR_MIC`, `TX SMIC MUX0=ADC1`,
`TX_AIF1_CAP Mixer DEC0=1`, `ADC2 MUX=INP2`, `ADC2 Switch=1`,
`ADC2_MIXER Switch=1`, `TX_DEC0 Volume=80`, `ADC2 Volume=20`.

## 4. Conflicts with board UCM

Board files: `boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf`,
`.../conf.d/qcm6490/Quectel-Pi-H1.conf`; installed snippets in
`out/quectel-pi-h1/flash/rootfs/usr/share/alsa/ucm2/codecs/wcd937x/`.

1. **Mode/compander conflict**: `HeadphoneEnableSeq.conf` sets
   `RX HPH Mode=CLS_H_LOHIFI`; vendor sets `RX HPH Mode=CLS_AB_HIFI` with
   `RX_HPH PWR Mode=LOHIFI`, and `RX_COMP1/2 Switch=1` (UCM leaves them 0).
   This is a concrete candidate for the left-silent/right-on-left symptom.
2. **Missing RX0/RX1 steering in Headphones**: vendor maps L to
   `RX_MACRO RX0`/`RX INT0` and R to `RX_MACRO RX1`/`RX INT1`. UCM sets only
   HPH switches and explicitly zeros `RX INT2_1 MIX1 INP0`,
   `RX INT2_2 MUX`, `RX_MACRO RX1 MUX`; it never sets `RX_MACRO RX0/RX1 MUX =
   AIF1_PB`, `RX INT0_1`, or `RX INT1_1`. L/R routing depends on stale state.
3. **Line Out is non-vendor routing**: UCM uses `RX INT2_1<-RX0` and
   `RX INT2_2<-RX1` (stereo) with `RX_MACRO RX1 MUX=AIF1_PB`; vendor only
   routes `RX INT2_1<-RX0` mono AUX. May be intentional for AW8010, but it is
   not the Android reference and is unverified against vendor topology.
4. **Control names differ**: Android XML uses names like `RX_HPH PWR Mode`;
   UCM uses upstream ALSA names. Compare only after confirming `amixer` names
   on the running card (not done here).
5. **Profile exclusivity is local**: `ConflictingDevice` Headphones/Line Out
   and `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia3` toggles are Linux q6apm
   specifics, not in the Android XML; other workers cover those.

## 5. Vendor-backed recommendations

- Keep jack L/R wiring (HPH_L->pin4, HPH_R->pin3); fix routing/mode in UCM,
  not by swapping channels.
- For Headphones align with vendor: `RX HPH Mode=CLS_AB_HIFI`,
  `RX_HPH PWR Mode=LOHIFI`, `RX_COMP1/2 Switch=1`, `RX_MACRO RX0/RX1 MUX=
  AIF1_PB`, `RX INT0_1 MIX1 INP0=RX0`, `RX INT1_1 MIX1 INP0=RX1`,
  `RX INT0/1 DEM MUX=CLSH_DSM_OUT`, `RX_RX0/RX1 Digital Volume=80`,
  `HPHL/HPHR Volume=20`. A/B test `CLS_AB_HIFI+COMP=1` against current
  `CLS_H_LOHIFI+COMP=0`.
- Treat GPIO8 HIGH as EU/OMTP, LOW as US/CTIA; verify GPIO8 after insertion
  and do not leave an OMTP mic shorted to ground.
- Preserve the separately verified stereo Line Out path
  (`log/2026-12-21-lineout-route-fix`) unless a controlled vendor comparison
  shows it wrong.
