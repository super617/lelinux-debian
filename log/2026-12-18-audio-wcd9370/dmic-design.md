# Quectel Pi H1 digital microphone (DMIC) design — read-only research

Scope: read-only investigation for task #41. No files outside this log, no build,
no board access. All conclusions below come from the schematic, the 7.2 kernel
tree under `out/quectel-pi-h1/kernel/src`, the shipped rootfs image, and the 1.7
tree under `/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01` (reference only).

## 1. Schematic facts (v1.3 PDF)

Relevant sheets: sheet 2 (module pinout), sheet 5 (WCD9370), sheet 6 (DMIC and
headset/amp).

### 1.1 Digital microphone U0701

`U0701` is an `MSM261DDB020` PDM/MEMS digital microphone on sheet 6:

| U0701 pin | Net / connection |
|---|---|
| 1 DATA | `LPI_DMIC1_DATA` (module pin net) |
| 4 CLK | `LPI_DMIC1_CLK` (module pin net) |
| 5 VDD | `DMIC_POWER` |
| 2 L/R | pulled low through `R0705` 10K to GND |
| 3 GND | GND |

`LPI_DMIC1_CLK` / `LPI_DMIC1_DATA` are the only DMIC nets leaving sheet 6.
`LPI_DMIC2_*` / `LPI_DMIC3_*` appear only on the module pinout sheet (sheet 2);
no other sheet uses them.

### 1.2 What supplies `DMIC_POWER` (the question asked)

Vector-line trace on sheet 6 (pdfplumber coordinates):

- `DMIC_POWER` net is the wire at y=477 connecting `U0701` pin 5 (VDD) to the
  junction at x=131.4.
- From that junction two optional 0R links come from the PMIC rails:
  - `LDO17B_1V8` -> `R0703` `0R` (populated) -> junction.
  - `LDO2C_1V8` -> `R0701` `NM-0R` (not populated) -> junction.
- `C0702` 10uF and `C0704` 100nF decouple the junction (`DMIC_POWER`) to GND.
- Therefore `DMIC_POWER` is **PMIC LDO17B (labelled `LDO17B_1V8`)**, through
  populated 0R `R0703`, **not** WCD9370 MIC_BIAS1/2/3 and **not** a GPIO.
- It is the same board rail already used by the WCD9370 DT node as
  `vdd-buck-supply = <&vreg_l17b_1p7>` and as `vin-supply` of the always-on
  `lt9611_1v2_vreg`. (Schematic label says `_1V8`; DT sets LDO17 B 1.7 V,
  1.7–1.9 V range. Rail name in DT remains `vreg_l17b_1p7`.)

WCD9370 `MIC_BIAS1/2/3` on sheet 5 go to the analog/headset circuitry; there is
no connection from those nets to `DMIC_POWER` or U0701.

### 1.3 Channel select / `L/R`

`U0701` pin 2 (`L/R`) is tied to GND through `R0705` (10K), so the microphone is
strapped to one PDM channel. Standard PDM mic convention is low = left/slot 0,
which maps to the VA macro's even channel (`DMIC0`). This polarity is a
datasheet-convention assumption; it has **not** been measured on board (no
MSM261DDB020 datasheet is in either tree).

## 2. 7.2 kernel mapping (taken from `out/quectel-pi-h1/kernel/src`)

### 2.1 LPI pins and naming

`arch/arm64/boot/dts/qcom/kodiak.dtsi` `&lpass_tlmm`:

| State label | Pin | Mux function |
|---|---|---|
| `lpass_dmic01_clk` | `gpio6` | `dmic1_clk` |
| `lpass_dmic01_data` | `gpio7` | `dmic1_data` |
| `lpass_dmic23_clk` | `gpio8` | `dmic2_clk` |
| `lpass_dmic23_data` | `gpio9` | `dmic2_data` |

`drivers/pinctrl/qcom/pinctrl-sc7280-lpass-lpi.c` defines those same functions
(`dmic1_clk`, `dmic1_data`, `dmic2_clk`, `dmic2_data`, `dmic3_clk`,
`dmic3_data`). The 1.7 vendor tree labels gpio12/13 function `dmic3_*` as
`lpass_dmic45_*` in `qcm6490.dtsi`, which confirms the 1-based SoC function
naming maps to logical pairs: function `dmicN` -> logical channels
`DMIC(2N-2)`/`DMIC(2N-1)` (one data pin carrying two PDM slots).

Thus board net `LPI_DMIC1_CLK`/`LPI_DMIC1_DATA` maps to:

- `&lpass_dmic01_clk` (`gpio6`, `dmic1_clk`)
- `&lpass_dmic01_data` (`gpio7`, `dmic1_data`)
- logical VA macro channels **`VA DMIC0` / `VA DMIC1`** (same clock control
  `CDC_VA_TOP_CSR_DMIC0_CTL`, see `sound/soc/codecs/lpass-va-macro.c`
  `va_dmic_clk_enable()` cases 0/1).

### 2.2 Current board DTS inheritance

`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts` includes
`qcs6490-rb3gen2.dts`, which includes `qcs6490-audioreach.dtsi` and
`kodiak.dtsi`.

- `kodiak.dtsi` defines `lpass_va_macro` disabled with clocks and power domains.
- `qcs6490-audioreach.dtsi` fixes its AudioReach clocks, sets
  `pinctrl-0 = <&lpass_dmic01_clk>, <&lpass_dmic01_data>, <&lpass_dmic23_clk>, <&lpass_dmic23_data>`
  and `qcom,dmic-sample-rate = <4800000>`.
- `qcs6490-rb3gen2.dts` sets `&lpass_va_macro { status = "okay"; }` and defines
  the inherited `va-dai-link`:
  - codec `sound-dai = <&lpass_va_macro 0>`
  - cpu `sound-dai = <&q6apmbedai VA_CODEC_DMA_TX_0>`
  - platform `sound-dai = <&q6apm>`
  - link-name `"VA Capture"`.

So the VA macro node is already enabled in the inherited tree. The current
uncommitted board DTS change deletes `va-dai-link` (`/delete-node/ va-dai-link;`)
and replaces `&sound` audio-routing, which is why VA capture is absent today.

### 2.3 VA macro DAPM / controls in 7.2

From `sound/soc/codecs/lpass-va-macro.c`:

- Widgets: `VA DMIC0`..`VA DMIC7`, `VA DMIC MUX0`..`VA DMIC MUX3`,
  `VA DEC0 MUX`..`VA DEC3 MUX`, `VA_AIF1_CAP Mixer`, `VA_MCLK`.
- `VA DECn MUX` enum text in 7.2 is `"VA_DMIC"` / `"SWR_MIC"`.
- `VA DMIC MUXn` enum text is `"ZERO"`, `"DMIC0"`..`"DMIC7"`.
- Supply widget: `SND_SOC_DAPM_REGULATOR_SUPPLY("vdd-micb", 0, 0)`, fed by
  optional DT `vdd-micb-supply`.
- There is **no** `LPI Enable` mixer control in the 7.2 driver.

The shipped QLI UCM files in the rootfs (`alsa-ucm-conf` 1.2.16.1-1qli1~bpo13+1)
use these 7.2 names, e.g.
`/usr/share/alsa/ucm2/codecs/qcom-lpass/va-macro/DMIC0EnableSeq.conf`:

```
EnableSequence [
	cset "name='VA DEC0 MUX' VA_DMIC"
	cset "name='VA DMIC MUX0' DMIC0"
	cset "name='VA_AIF1_CAP Mixer DEC0' 1"
	cset "name='VA_DEC0 Volume' 100"
]
```

### 2.4 Supply/routing choice for this board

Two upstream patterns exist:

- `qcm6490-idp.dts` uses `audio-routing = "VA DMIC0", "VA MIC BIAS3", ...`
  (WCD937x `VA MIC BIAS*` widgets) and does not set `vdd-micb-supply` on the
  VA macro.
- `qcs6490-rb3gen2.dts` uses `"VA DMIC0", "vdd-micb"` for the VA macro supply
  widget (and it does not define `vdd-micb-supply` either; ASoC falls back to a
  dummy regulator).

On this board the mic is powered from `DMIC_POWER` = `LDO17B_1V8`, not the
WCD9370 mic-bias rails. The correct board-specific routing is therefore the
rb3gen2 style with the real rail attached:

```dts
&lpass_va_macro {
	status = "okay";
	vdd-micb-supply = <&vreg_l17b_1p7>;
	/* Board only wires LPI_DMIC1_CLK/DATA; inherited dmic01+dmic23 states
	 * can be narrowed to these two. */
	pinctrl-0 = <&lpass_dmic01_clk>, <&lpass_dmic01_data>;
};
```

and in `&sound` `audio-routing`:

```dts
		"VA DMIC0", "vdd-micb",
		"VA DMIC1", "vdd-micb",
```

Do not use `"VA MIC BIAS1/3"` here: those are WCD9370 mic-bias widgets and do
not correspond to the schematic `DMIC_POWER` source.

### 2.5 Topology contains a VA capture graph

Shipped `/usr/lib/firmware/qcom/qcm6490/QCM6490-IDP-tplg.bin` (22492 bytes)
strings include:

```
device110.codec_dma_tx1
VA_CODEC_DMA_TX_0 Capture
MultiMedia2 Capture
MultiMedia2 Mixer
VA_CODEC_DMA_TX_0
```

So the existing QCM6490 IDP topology already contains the VA capture backend
(`VA_CODEC_DMA_TX_0`) and its MultiMedia2 frontend. `QCS6490-RB3Gen2-tplg.bin`
contains the same VA capture graph; no new topology binary is needed for DMIC.

### 2.6 Topology filename trap caused by `model = "Quectel-Pi-H1"`

`sound/soc/qcom/qdsp6/topology.c` `audioreach_tplg_init()` builds the firmware
name as:

```c
kasprintf(GFP_KERNEL, "qcom/%s/%s-tplg.bin",
	  card->driver_name, card->name)
```

`qcom_snd_parse_of()` sets `card->name` from the DT `model` property. With the
current uncommitted board DTS (`compatible = "qcom,qcm6490-idp-sndcard"`,
`model = "Quectel-Pi-H1"`), the driver requests
`qcom/qcm6490/Quectel-Pi-H1-tplg.bin`, but the Debian rootfs only ships
`qcom/qcm6490/QCM6490-IDP-tplg.bin`. Unless that file is added to the board
rootfs/vendor deb (copy or symlink to the IDP topology) or `model` is kept as
`QCM6490-IDP`, the APM topology load will fail and no card PCMs will bind.
This also needs to match the UCM profile name (`conf.d/qcm6490/Quectel-Pi-H1.conf`).
Unverified on board because the new DTB has not been exercised in this task.

## 3. UCM device to add

Current board profile in the working tree:
`boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf`.

Minimal additions:

1. In `SectionVerb.EnableSequence`, add the VA capture mixer route (same as
   upstream QCM6490-IDP profile):

```
		cset "name='MultiMedia2 Mixer VA_CODEC_DMA_TX_0' 1"
```

   and in `DisableSequence`: same control set to `0`. (The control already
   exists on the card: `numid=140,iface=MIXER,name='MultiMedia2 Mixer VA_CODEC_DMA_TX_0'`.)

2. Add a capture device reusing the shipped VA macro sequences. Upstream
   QCM6490-IDP `Mic1` enables both `DMIC0EnableSeq.conf` and
   `DMIC1EnableSeq.conf` for `hw:${CardId},1` (MultiMedia2 Capture). Because the
   single MSM261DB020 is strapped low on L/R, only one of the two decoders can
   carry real audio; enabling both matches the working reference profile and
   avoids a 1-channel capture restriction, with one silent channel. Minimal
   mono variant uses only `DMIC0EnableSeq.conf` / `DMIC0DisableSeq.conf`.

```conf
SectionDevice."Internal Mic" {
	Comment "On-board digital microphone (LPI_DMIC1)"

	Include.vadm0e.File "/codecs/qcom-lpass/va-macro/DMIC0EnableSeq.conf"
	Include.vadm0d.File "/codecs/qcom-lpass/va-macro/DMIC0DisableSeq.conf"
	Include.vadm1e.File "/codecs/qcom-lpass/va-macro/DMIC1EnableSeq.conf"
	Include.vadm1d.File "/codecs/qcom-lpass/va-macro/DMIC1DisableSeq.conf"

	Value {
		CapturePriority 100
		CapturePCM "hw:${CardId},1"
	}
}
```

If the microphone does not appear on DMIC0 (L/R polarity opposite to the
assumption), switch the decoder to `DMIC1` (either `VA DMIC MUX0` = `DMIC1`, or
use the DMIC1 enable sequence on DEC0/1); verify with `arecord -D hw:0,1`.
No UCM edit or board test was performed in this task.

## 4. 1.7 tree reference facts and 7.2 mapping

1.7 sources consulted:

- Commit history (`git log --all --oneline --grep` / path logs): no dedicated
  DMIC commit; the board DTS came in with the QuecPi bring-up/1.6 baseline
  commits (`5c65f30a0a`, `70e745494d`, `73560acd58`, `7c2a5857c9`), and the
  mixer/resourcemanager XML came with the AudioReach/PipeWire bring-up commits
  (`2a8bb35bcb` "打通新audio框架pipewire", `229f4636de` "完成声卡注册", later
  `speaker`/HDMI routing fixes). There is no separate DMIC work item.
- `sources/quectel-src/kernel/qcom-6.6/arch/arm64/boot/dts/qcom/qcs6490-idp-pi.dts`
  and included `qcm6490.dtsi`.
- `prebuild/audio-profile/etc/mixer_paths_qcm6490_idp.xml`
- `prebuild/audio-profile/etc/resourcemanager_qcm6490_idp.xml`

| 1.7 fact | 7.2 upstream equivalent | Note |
|---|---|---|
| `qcm6490.dtsi`: `&lpass_va_macro` status okay, clocks from `q6prmcc`, pinctrl dmic01+dmic23+`lpass_dmic45` (gpio12/13 `dmic3_*`) | `qcs6490-audioreach.dtsi` sets clocks + pinctrl dmic01+dmic23, `qcs6490-rb3gen2.dts` sets status okay | 7.2 `kodiak.dtsi` does not define dmic45 states; Pi H1 only needs dmic01 (LPI_DMIC1). |
| `qcs6490-idp-pi.dts` pin overrides for `lpass_dmic01/23` clk (drive 8, bias-disabled) and data (pull-down) | Same defaults already in `kodiak.dtsi` | No change needed. |
| `qcs6490-idp-pi.dts` routing `"VA DMIC0","VA MIC BIAS3"`, `"VA DMIC1","VA MIC BIAS3"`, `"VA DMIC2","VA MIC BIAS1"`, `"VA DMIC3","VA MIC BIAS1"` | Upstream `qcm6490-idp.dts` has identical strings; `qcs6490-rb3gen2.dts` uses `"VA DMIC0..3","vdd-micb"` | For Pi H1 schematic, use `vdd-micb` + `vdd-micb-supply = <&vreg_l17b_1p7>`; 1.7 string is reference-only and contradicts the Pi H1 DMIC power tree. |
| `va-dai-link` link-name `"CODEC_DMA-LPAIF_VA-TX-0"`, cpu `VA_CODEC_DMA_TX_0`, codec `lpass_va_macro 0` | 7.2 link-name `"VA Capture"`, same cpu/codec in `qcs6490-rb3gen2.dts` | Restore inherited link in 7.2. |
| `mixer_paths`: `va-mic-mono` = DEC0, `VA DEC0 MUX=MSM_DMIC`, `VA DMIC MUX0=DMIC0`, volumes | UCM `DMIC0EnableSeq` / `DMIC0DisableSeq` with `VA DEC0 MUX=VA_DMIC` | `MSM_DMIC` is the 1.7 vendor enum; 7.2 enum is `VA_DMIC`. |
| `mixer_paths`: `va-mic-dmic` = DEC0+DEC1, MUX0=DMIC0, MUX1=DMIC1, 2ch | UCM `DMIC0EnableSeq` + `DMIC1EnableSeq` (QCM6490-IDP `Mic1`) | Matches the dual-decoder capture used by upstream UCM. |
| `va-mic-dmic-lpi`, `va-mic-mono-lpi`, etc. include `LPI Enable=1`; `handset-dmic-endfire`, `speaker-dmic-endfire` | No `LPI Enable` control in 7.2 `lpass-va-macro.c`; 7.2 uses pinctrl + DAPM automatically | Vendor-only control: do not carry into 7.2 UCM. |
| `resourcemanager_qcm6490_idp.xml` capture profiles (`SINGLE_MIC_...` snd_name `va-mic-mono(-lpi)`, `DUAL_MIC_...` snd_name `va-mic-dmic(-lpi)`) | 7.2 path uses plain ASoC + UCM + PipeWire, no AudioReach PAL/ACDB per PLAN decision | XML is downstream PAL config, not portable; only its mixer intent is reflected in UCM. |
| `mixer_paths` `speaker-dmic-endfire` uses DMIC1/DMIC3 (speaker mic) | Not applicable to Pi H1 single mic on LPI_DMIC1 | Board has only U0701 on LPI_DMIC1. |

Vendor-only items to flag explicitly if anyone tries to port 1.7 config:
`MSM_DMIC` enum name, `LPI Enable` mixer control, `mpal`/resourcemanager XML,
`ACDB` topology names, `lpass_dmic45` pin state (gpio12/13, not used on Pi H1).

## 5. Minimal patch sketch (not applied)

Board DTS only (`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`):

```dts
&lpass_va_macro {
	status = "okay";
	vdd-micb-supply = <&vreg_l17b_1p7>;
	pinctrl-0 = <&lpass_dmic01_clk>, <&lpass_dmic01_data>;
};

&sound {
	/* Keep / remove the existing deletes for wsa/mi2s1/dp, but restore
	 * the inherited VA link: drop the line
	 *     /delete-node/ va-dai-link;
	 */
	audio-routing = "... existing routes ...",
			"VA DMIC0", "vdd-micb",
			"VA DMIC1", "vdd-micb";
};
```

Board rootfs (vendor deb channel, no overlays):

- `boards/quectel-pi-h1/rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin`
  identical to `QCM6490-IDP-tplg.bin` (or keep DT `model = "QCM6490-IDP"`).
- Add the `Internal Mic` UCM section shown in section 3 and the
  `MultiMedia2 Mixer VA_CODEC_DMA_TX_0` verb route to
  `boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf`.

## 6. Unverified / must be measured after implementation

1. L/R-strap-to-channel polarity for MSM261DB020 (assumed GND = left = index 0);
   verify capture RMS on hw:0,1, and swap DMIC0/DMIC1 decoder if silent.
2. Whether single-decoder (DMIC0 only) captures 1ch/2ch on `MultiMedia2 Capture`;
   test both mono and dual-decoder UCM variants.
3. `qcom,dmic-sample-rate = <4800000>` compatibility with MSM261DDB020 clock
   limit (inherited from 7.2 reference tree; not measured).
4. `vreg_l17b_1p7` rail state/voltage (`LDO17B_1V8` on schematic) during capture
   and whether explicit `vdd-micb-supply` changes behavior.
5. Topology filename load after changing `model` to `Quectel-Pi-H1` (add the
   board topology alias before expecting the VA graph to load).
