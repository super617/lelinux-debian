# HDMI audio design notes: LT9611UXD on QCS6490 / Quectel Pi H1 (kernel 7.2)

Read-only design research for PLAN.md S5. No code edits, no builds, no board runs.
All paths below are relative to the SDK root. Statements marked **unverified**
were derived from source/schematic only and were not measured on hardware.

Verification pass: every file/line citation below and the schematic net names
were re-checked against `boards/quectel-pi-h1/` and
`out/quectel-pi-h1/kernel/src` (7.2) plus `pdftotext` of the V1.3 schematic;
the shipped `QCM6490-IDP-tplg.bin` strings were re-listed (no MI2S/I2S graph).

## 1. Schematic: which MI2S reaches LT9611UXD

Sources: `boards/quectel-pi-h1/docs/Quectel-Pi-H1_SCH_V1.3_20251128.pdf`
(`pdftotext`), sheet 2 (SOM U0301B) and sheet 18/19 (U1902 -> LT9611UXD U1901).

- LT9611UXD audio pins are `I2S_MCLK`, `I2S_SCLK`, `I2S_WS`, `I2S_D0`
  (net `I2S_D0_SPDIF`; LT9611UXD has only one data pin used here).
- Those signals come from the SOM "MI2S" group through U1902
  (`ETA4555QGU`) as nets `SG565_MI2S_MCLK`, `SG565_MI2S_SCLK`,
  `SG565_MI2S_WS`, `SG565_MI2S_DATA0`.
- On sheet 2 the SOM U0301B pin mapping is:
  - pin 142 `MI2S_MCLK` -> `SG565_MI2S_MCLK` [19]
  - pin 140 `MI2S_SCLK` -> `SG565_MI2S_SCLK` [19]
  - pin 137 `MI2S_WS`   -> `SG565_MI2S_WS` [19]
  - pin 133 `MI2S_DATA0` -> `SG565_MI2S_DATA0` [19]
  - pin 136 `MI2S_DATA1` exists on the SOM symbol, but no connection to the
    LT9611 was found in the extracted sheet 18/19 text.
- The other MI2S-like groups are **not** wired to the LT9611:
  - `LPI_MI2S_*` (pins 138/139/135/134/130/131) goes to
    `50OHM_SWR_TX_CLK/DATA*`, `50OHM_SWR_RX_CLK/DATA*` (WCD9370 SoundWire,
    sheet 6).
  - `MI2S2_*` (pins 161/158/... on sheet 2; sheet 7 has a switch/mux) goes to
    the 40-pin header area (sheet 8), not to the LT9611.
- So the LT9611 is on the unqualified primary `MI2S` group. On QCS6490 the
  primary MI2S (`mi2s0`) TLMM pin mux is defined in
  `drivers/pinctrl/qcom/pinctrl-sc7280.c:1364-1368`:
  `gpio96 = pri_mi2s` (MCLK), `gpio97 = mi2s0_sck`,
  `gpio98 = mi2s0_data0`, `gpio99 = mi2s0_data1`,
  `gpio100 = mi2s0_ws`. State nodes already exist in
  `kodiak.dtsi:5972-5995` (`mi2s0_mclk`, `mi2s0_sclk`, `mi2s0_ws`,
  `mi2s0_data0`, `mi2s0_data1`).
- Caveat: the schematic prints SOM pin numbers (142/140/137/133/136), not SoC
  TLMM numbers. The mapping of the SOM "MI2S" group to `mi2s0` / gpio96-100 is
  confirmed by the QCS6490 pinmux table and the 1.7 reference DTS, not by a
  GPIO number printed on the schematic page. **Unverified** on hardware.
- Board DTS currently (after S1) has `lt9611_uxd_codec: hdmi-bridge@41` with
  `#sound-dai-cells = <1>` (`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts:152-155`),
  but no MI2S/HDMI sound link (`mi2s1-playback-dai-link` was deleted at line
  503) and no `hdmi-audio-codec` node.

## 2. lt9611uxd audio_init and ASoC parent-of_node resolution

`boards/quectel-pi-h1/kernel/drivers/lt9611uxd/lontium-lt9611uxd.c`:

- `lt9611uxd_audio_init()` (lines 1212-1258) copies a default 2ch/48k ELD into
  the driver-private `connector.eld`, then registers a `hdmi-codec` platform
  device with `platform_device_register_data(dev, HDMI_CODEC_DRV_NAME, ...)`
  where `dev` is `&client->dev` (the i2c client, DT node `hdmi-bridge@41`).
- It then does the 1.7-style global lookup:
  `codec_node = of_find_node_by_name(NULL, "hdmi-audio-codec")` and, if found,
  overwrites `lt9611uxd->audio_pdev->dev.of_node = codec_node` (lines
  1243-1254).
- On this board no `hdmi-audio-codec` DT node exists, so `codec_node == NULL`
  and `audio_pdev->dev.of_node` remains NULL. The platform device's parent is
  the i2c client device, whose `of_node` is `lt9611_uxd_codec`.
- Note: if a global `hdmi-audio-codec` node ever existed, the overwrite would
  **break** matching against `&lt9611_uxd_codec`, because soc-core prefers a
  non-NULL `dev->of_node` and does not fall back to the parent. The hack should
  be removed.

Upstream ASoC resolution of `sound-dai = <&lt9611_uxd_codec 0>`:

1. `qcom_snd_parse_of()` calls `snd_soc_of_get_dai_link_codecs()` for the
   `codec` child (`sound/soc/qcom/common.c:292`, `sound/soc/soc-core.c:3619`).
2. That calls `snd_soc_of_get_dlc()` -> `snd_soc_get_dlc()`
   (`soc-core.c:3429-3491`). It iterates registered components and compares
   `soc_component_to_node(pos)` with `args->np` (line 3436-3438).
3. `soc_component_to_node()` (`soc-core.c:832-842`):
   ```c
   of_node = component->dev->of_node;
   if (!of_node && component->dev->parent)
       of_node = component->dev->parent->of_node;
   ```
   For the hdmi-codec platform device, `dev->of_node` is NULL and
   `dev->parent` is the LT9611UXD i2c device whose `of_node` is
   `hdmi-bridge@41` (`lt9611_uxd_codec`). So the phandle resolves.
4. `hdmi-codec`'s component driver only sets `.of_xlate_dai_id`, not
   `.of_xlate_dai_name` (`sound/soc/codecs/hdmi-codec.c:1115-1125`;
   `snd_soc_component_of_xlate_dai_name()` at `soc-component.c:340-352`
   returns `-ENOTSUPP`). `snd_soc_get_dlc()` then uses the generic fallback
   (`soc-core.c:3442-3466`): `args_count == 1` -> `id = args->args[0] = 0`,
   selects DAI index 0. hdmi-codec registers one DAI (`i2s=1`, `spdif=0`,
   `max_i2s_channels=8`; `lt9611uxd.c:1236-1241`) named `i2s-hifi`
   (`hdmi-codec.c:1035-1055`). Index 0 is valid.

Conclusion: `sound-dai = <&lt9611_uxd_codec 0>` works with the existing
`#sound-dai-cells = <1>` node after deleting the global node override. No
`hdmi-audio-codec` DT node is needed.

Additional observations on `lt9611uxd` audio:
- `lt9611uxd_codec_ops` has no `.get_eld`/`prepare`/`mute_stream`; it only
  validates/logs `sample_rate`/`sample_width`/`fmt` in `hw_params`, and
  `audio_startup`/`audio_shutdown` are empty (lines 1129-1210, ops at 1205-1210). No audio
  register writes were found (unlike old `lontium-lt9611.c`); in-tree
  `lontium-lt9611uxc.c:538-549` comments that the chip auto-detects rate/sample
  size and needs no setup. Whether the UXD MCU also auto-detects is
  **unverified** on hardware.
- 7.2 has the modern DRM HDMI-audio helper
  (`drivers/gpu/drm/display/drm_hdmi_audio_helper.c`) which creates the
  hdmi-codec pdev with parent `bridge->hdmi_audio_dev` (set to `dev`) and
  provides ELD/infoframe callbacks. In-tree lt9611/lt9611uxc already use it.
  Converting the UXD driver to `DRM_BRIDGE_OP_HDMI_AUDIO` is optional cleanup,
  but it creates the codec only when the DRM connector exists, so it does not
  solve the panel-ownership exclusivity by itself.

## 3. q6apm PRIMARY_MI2S_RX DAI and clock requirements

- DT node `q6apmbedai` (`qcom,q6apm-lpass-dais`,
  `qcs6490-audioreach.dtsi:102-105`) registers the DAI table in
  `sound/soc/qcom/qdsp6/q6dsp-lpass-ports.c`. `PRIMARY_MI2S_RX` (16) has name
  `PRI_MI2S_RX`, stream `Primary MI2S Playback`, rates 8/16/48 kHz,
  S16/S24_LE, 1..8 channels (lines 99-115, 387-400). `of_xlate_dai_name`
  maps DT arg 16 to `PRI_MI2S_RX` (lines 673-691).
- Link shape must be a DPCM backend (codec + cpu + platform, as all qcom links
  here): `codec = <&lt9611_uxd_codec 0>`,
  `cpu = <&q6apmbedai PRIMARY_MI2S_RX>`, `platform = <&q6apm>`.
  `qcom_snd_parse_of()` sets `no_pcm = 1`, `nonatomic`,
  `ignore_pmdown_time`, `ignore_suspend` (`common.c:291-313`).
- Topology requirement (important): `q6apm` component probe calls
  `audioreach_tplg_init()` (`q6apm.c:852-854`), which requests
  `qcom/<card->driver_name>/<card->name>-tplg.bin`
  (`topology.c:1390-1415`). Current card compatible
  `qcom,qcm6490-idp-sndcard` sets `driver_name = "qcm6490"` (`sc8280xp.c:355-358`,
  `432`) and model is `QCM6490-IDP`, so it loads
  `/lib/firmware/qcom/qcm6490/QCM6490-IDP-tplg.bin`.
  - Inspecting that blob (`strings`, `out/quectel-pi-h1/flash/rootfs/usr/lib/firmware/qcom/qcm6490/QCM6490-IDP-tplg.bin`):
    it contains `MultiMedia1/3 Playback`, `MultiMedia2/4 Capture` and backend
    mixers/devices for WSA (105), RX_CODEC_DMA_RX_0 (113), TX_CODEC_DMA_TX_3
    (120), VA (110). There is **no** `device16.i2s_rx1`, no primary-MI2S
    mixer, and no MI2S/I2S module at all.
  - The RB3Gen2 blob has `device18.i2s_rx1`, `SECONDARY_MI2S_RX Audio Mixer`
    and `Secondary MI2S Playback` (graph id 18 = `SECONDARY_MI2S_RX`), but
    graph 18 targets secondary MI2S, not primary. It cannot be reused directly.
  - At prepare time `q6apm_lpass_dai_prepare()` opens graph id = `dai->id`
    = 16 (`q6apm-lpass-dais.c:275-319`). Without a graph 16 in the loaded
    topology, playback fails with `No graph found with id 16`
    (`q6apm.c:737-748`).
  - Therefore HDMI playback requires a new/modified topology with graph 16 and
    an I2S sink module (`hw_interface_type = PRIMARY (0)`,
    `hw_interface_idx = 0`, `sd_line_idx = SD0`, plus mixer/FE route). Exact
    tokens/source used to build that blob and whether the existing
    `QCM6490-IDP-tplg.bin` can be patched are **unverified**; no such blob
    exists in the tree today.
- Machine driver clock/format handling (`sound/soc/qcom/sc8280xp.c`):
  - `qcm6490_priv_data` (lines 355-358) sets no `codec_dai_fmt`,
    `codec_sysclk_set`, `mi2s_bclk_enable`, or `mi2s_mclk_enable`.
    `mi2s_mclk_enable` is only set for `qcs615` (line 365) and has no reader
    in this file, so it is effectively dead.
  - `sc8280xp_be_hw_params_fixup()` (lines 193-226) forces playback to
    48000 Hz, `S16_LE`, 2 channels. So HDMI will be 48 kHz/16-bit/2ch even
    though hdmi-codec/lt9611uxd accept 32k/44.1..192k and 16/18/20/24-bit.
  - `sc8280xp_snd_hw_params()` (lines 233-267) for MI2S calls
    `snd_soc_dai_set_fmt(cpu_dai, SND_SOC_DAIFMT_BP_FP)` (q6i2s_set_fmt just
    stores fmt in `module_config[dai->id]`), skips codec fmt/sysclk for
    qcm6490, and returns early because `mi2s_bclk_enable == false`. No
    explicit LPASS MCLK/BCLK vote is issued by the machine driver.
  - `audioreach_i2s_set_media_format()` (`audioreach.c:1019-1088`) sends the
    I2S interface config using `module->hw_interface_type/idx`,
    `sd_line_idx`, and `ws_src`: with `BP_FP` it sets `WS_SRC_INTERNAL`
    (SoC provides frame/bit clock). Sample rate/width/channels come from the
    fixup-forced cfg.
  - q6apm-lpass-dais can optionally take per-DAI child clock nodes
    (`reg = <dai_id>` with clocks named `mclk`/`bclk`/`eclk`,
    `q6apm-lpass-dais.c:57-88`) and `q6i2s_set_sysclk()` only acts on them
    if the machine calls `set_sysclk` (`q6apm-lpass-dais.c:401-445`).
    `qcs6490-audioreach.dtsi` has no such child nodes, so all are NULL and
    `set_sysclk` would be a no-op. q6prm exposes
    `LPASS_CLK_ID_PRI_MI2S_IBIT/EBIT` (`q6prm-clocks.c`), but no current call
    path uses them for qcm6490 MI2S. ADSP/topology is expected to gate the
    MI2S clocks internally; this is **unverified** and is the first thing to
    check if DMA/PCM runs but the I2S pins stay silent (add machine clock
    vote/child clock nodes later).
- Pinctrl: primary MI2S is on the main TLMM (`qcom,sc7280-pinctrl`,
  `pinctrl-sc7280.c`), **not** the LPASS LPI pinctrl. The
  `qcom,sc7280-lpass-lpi-pinctrl` driver only exposes swr/dmic and LPI
  i2s1/i2s2 groups (`pinctrl-sc7280-lpass-lpi.c:59-95`), and on this board
  the `LPI_MI2S_*` sheet nets are actually wired as SoundWire to WCD9370.
  For HDMI the &sound node needs (labels from `kodiak.dtsi`):
  `pinctrl-0 = <&mi2s0_mclk>, <&mi2s0_sclk>, <&mi2s0_ws>, <&mi2s0_data0>;`
  (data1 not connected to LT9611). Board currently has pinctrl removed in
  `&sound`.

## 4. Panel vs HDMI exclusivity

### Failure mechanism to avoid

`qcom_snd_parse_of()` resolves every child DAI link at card probe time. If a
codec phandle has no matching registered ASoC component, `snd_soc_get_dlc()`
returns `-EPROBE_DEFER`, `snd-sc8280xp` probe defers, and the whole card never
registers (`snd_sound_card_register` not reached). This is exactly the
previous/current symptom: inherited `Secondary MI2S Playback` caused
`snd-sc8280xp: Secondary MI2S Playback: codec dai not found` and no card.
Adding an unconditional HDMI link to `&sound` would recreate that failure
whenever the LT9611UXD is not bound.

On this board `lt9611uxd_probe()` (lines 1481-1501) checks `lcd_info.detected`
before touching hardware:
- `1` = MIPI panel owns DSI -> returns `-ENODEV` without calling
  `lt9611uxd_audio_init()`.
- `2` = no panel -> full bridge probe + audio_init.
- `3` = UXD failed, let UXC try; `4` = already bound.
So with the panel fitted (the normal configuration here), no hdmi-codec
component exists. Any static HDMI link in `&sound` would block the WCD card.

### Is a separate sound card node feasible?

**No, not with the current q6apm architecture** (without a larger refactor):

1. ASoC components have a single owning card. `soc_probe_component()`
   (`sound/soc/soc-core.c:1442-1460`) checks `component->card`; binding the
   same component to a second card logs
   `Trying to bind component "..." to card "..." but is already bound to card "..."`
   and returns `-ENODEV`. Both cards would need `q6apm` (platform component),
   `q6apmbedai` (`q6apm-lpass-dais`), and for FE playback `q6apmdai`
   (`q6apm-dai`). Those are singleton platform devices from the single GPR
   `service@1` node (`qcs6490-audioreach.dtsi:91-106`).
2. `q6apm` loads its topology per card using `component->card->driver_name`
   and `card->name` (`topology.c:1390-1415`). A second card would need its own
   `driver_name`, card name, matching tplg file, and its own q6apm component
   instance (not possible without another ADSP service/GPR node or splitting
   q6apm per-card).
3. `q6apmdai` registers zero static DAIs (`q6apm-dai.c:1591`, `1747`:
   `devm_snd_soc_register_component(dev, &q6apm_fe_dai_component, NULL, 0)`);
   all FE PCMs are dynamic links created by the topology loader
   (`audioreach_link_load()`, `topology.c:1173` sets `link->dynamic = true`).
   They belong to the card whose `q6apm` component loaded the topology and
   cannot be shared by a second card.
4. There is no alternative standalone LPASS-MI2S host CPU DAI driver on 7.2
   QCS6490 (the old non-ADSP `lpass-cpu` path is not what this platform uses;
   ADSP AudioReach owns LPASS). A non-q6apm simple-card HDMI card has no CPU
   DAI and therefore no data path.

### Options

**Option A (recommended if HDMI is to be in the same card now): make the
hdmi-codec component independent of DSI ownership, keep one card.**

- Remove the global `hdmi-audio-codec` lookup/of_node overwrite from
  `lt9611uxd_audio_init()`; leave `audio_pdev->dev.of_node` NULL so
  `soc_component_to_node()` resolves the parent i2c node
  (`lt9611_uxd_codec`).
- Change `lt9611uxd_probe()` so `lcd_info.detected == 1` (panel owns DSI) is
  handled as an audio-only bind instead of `-ENODEV`: initialize the minimal
  driver state, register the hdmi-codec platform device, return 0, and have
  the remove path skip DRM bridge/DSI/regulator cleanup for this mode. (Do not
  return an error after registering, or devres/error paths would tear the
  codec down; do not register on every deferred probe, or duplicate
  platform devices accumulate.)
- Then `sound-dai = <&lt9611_uxd_codec 0>` always resolves as long as the
  i2c device and `lontium_lt9611uxd` are present. The module is already loaded
  from `boards/quectel-pi-h1/rootfs/etc/modules-load.d/lt9611.conf`. When the
  panel owns DSI no physical HDMI sink exists, so the HDMI PCM will simply be
  inactive/disconnected; UCM/PipeWire should hide or leave it unselected based
  on jack/DRM state. If the driver is truly absent or fails to bind for
  unrelated reasons, the card still defers; that is inherent to a static DT
  link.
- Also add the primary MI2S pinctrl and a dedicated topology (graph 16 +
  primary I2S sink) as described above.

**Option B: keep UXD probe unchanged and make the HDMI link optional in the
machine driver (upstreamable variant of the vendor `qcom,optional-dai-link`
patch).**

- Do not copy the vendor `common.c` hack. A proper implementation would have
  to distinguish "codec component not yet probed" (must defer) from "codec
  hardware/driver permanently absent" (skip link), which is hard to detect
  reliably in DT parse at card-probe time; skipping on a transient defer would
  permanently lose HDMI. This needs design work and a shared
  `sound/soc/qcom` change, and is not a board-only minimal patch.

**Option C: separate HDMI sound card node.**

- Not feasible without refactoring q6apm/q6apm-dais component ownership and
  topology loading (see above). Even adding a second `sound` node with a
  distinct model/compatible would fail to bind the shared q6apm components and
  would need a second tplg blob. Rejected for now.

## 5. Minimal future patch sketch (not applied; needs GO)

1. DTS (`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`):
   - Restore pinctrl on `&sound`:
     `pinctrl-0 = <&mi2s0_mclk>, <&mi2s0_sclk>, <&mi2s0_ws>, <&mi2s0_data0>;`
     `pinctrl-names = "default";`
   - Keep `lt9611_uxd_codec` (`#sound-dai-cells = <1>`), no
     `hdmi-audio-codec` node.
   - Add a BE link under `&sound`:
     ```dts
     hdmi-playback-dai-link {
         link-name = "HDMI Playback";
         codec { sound-dai = <&lt9611_uxd_codec 0>; };
         cpu { sound-dai = <&q6apmbedai PRIMARY_MI2S_RX>; };
         platform { sound-dai = <&q6apm>; };
     };
     ```
2. Driver (`boards/.../kernel/drivers/lt9611uxd/lontium-lt9611uxd.c`):
   - Delete `of_find_node_by_name(NULL, "hdmi-audio-codec")` and the
     `audio_pdev->dev.of_node = codec_node` overwrite.
   - Add audio-only bind for `lcd_info.detected == 1` (or equivalent) so the
     hdmi-codec component always exists when panel owns DSI; adjust remove.
3. Firmware/topology:
   - Provide a topology blob with graph 16 (`device16.i2s_rx1` / primary I2S
     sink, `hw_interface_type = PRIMARY`, `hw_interface_idx = 0`,
     `sd_line_idx = SD0`, `WS_SRC_INTERNAL` path) and an FE -> primary-MI2S
     route. Current `QCM6490-IDP-tplg.bin` lacks any MI2S graph, so DTS +
     driver alone will bind the card but playback will fail at
     `No graph found with id 16`. Build/overwrite path must follow the
     deb/local-repo rule (no manual rootfs copy); exact tplg generation method
     **unverified**.
4. Validation (future, after GO):
   - With panel attached: `/proc/asound/cards` still shows QCM6490-IDP card;
     WCD playback unaffected; dmesg has no `codec dai not found` /
     deferred probe for sound.
   - With HDMI display attached and panel absent (or audio-only UXD):
     HDMI PCM present; `aplay` 48k S16_LE 2ch prepares graph 16 without
     `No graph found with id 16`; check whether I2S clocks/pins actually
     toggle and whether LT9611UXD outputs audio (currently **unverified**;
     machine sets BP_FP/WS internal but issues no explicit LPASS MI2S clock
     vote, and UXD audio callbacks do not program chip registers).

## Key risks / open questions

1. Topology is the largest missing piece: no graph 16 / primary MI2S path in
   shipped QCM6490-IDP tplg.
2. LT9611UXD audio callbacks are validate/log-only (no `get_eld`, no register
   programming); hardware audio output not yet verified.
3. Machine driver forces 48 kHz/S16_LE/2ch and has no explicit MI2S MCLK/BCLK
   vote for qcm6490; rely on ADSP graph clocks (unverified).
4. Static HDMI link requires hdmi-codec component even when panel owns DSI;
   Option A driver audio-only bind is the minimal board-local solution, but
   still assumes the UXD module probes.
