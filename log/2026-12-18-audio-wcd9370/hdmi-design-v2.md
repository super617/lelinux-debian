# HDMI audio design v2 — LT9611UXD / PRIMARY_MI2S_RX on Quectel Pi H1 (7.2)

Read-only research; no builds, no board runs. Scope updated by lead: **HDMI audio
only**. DisplayPort audio is assigned to teammate `dp` and deliberately omitted.
All paths below are relative to the SDK root unless absolute. Items marked
**unverified** were derived from source/schematic only, not measured here.
Revision: incorporated `review-media.md` findings (audio-only PM/remove
guards, split card-bind vs actual HDMI audio, explicit `.get_eld` contract).

## 1. Re-check against the current board DTS and driver

Current `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts` differences from the
earlier `log/2026-12-18-audio-wcd9370/hdmi-design.md`:

- Card node `&sound` is `compatible = "qcom,qcm6490-idp-sndcard"`,
  `model = "Quectel-Pi-H1"` (lines 509-510), plus `widgets = "Line", "Line Out"`
  and `aux-devs = <&aw8010>` (lines 511-512). The AW8010 line-out amplifier is a
  `simple-audio-amplifier` node at lines 449-455 with `enable-gpios = <&tlmm 142>`
  and `sound-name-prefix = "Line Out PA"`; audio-routing feeds AUX into it
  (lines 514-520). This does not change the HDMI path: `sc8280xp` creates no
  DAPM route between the AW8010 and HDMI. `aw8010_default` is in `&tlmm`
  (lines 581-588), separate from mi2s0 pins.
- Sound links currently present: `va-dai-link`, `wcd-playback-dai-link`,
  `wcd-capture-dai-link` (lines 531-577); `va-dai-link` is deleted at line 527
  and re-added at line 531. `wsa-dai-link`, `mi2s1-playback-dai-link` and
  `dp-dai-link` are deleted (lines 526, 528, 529). So `PRIMARY_MI2S_RX` has
  **no** DAI link today. `&sound` also deletes
  `pinctrl-0`/`pinctrl-names` (lines 506-507), so the inherited mi2s1 pinctrl
  is gone and no mi2s0 pin state is selected.
- LT9611UXD node is still `lt9611_uxd_codec: hdmi-bridge@41` on `i2c0` with
  `#sound-dai-cells = <1>` (lines 152-155), `vcc-supply = <&lt9611_3v3_vreg>`
  and `vdd-supply = <&lt9611_1v2_vreg>` (lines 167-168). There is still **no**
  global `hdmi-audio-codec` node.
- Regulator facts (lines 83-102): `lt9611_3v3_vreg` (tlmm 46) and
  `lt9611_1v2_vreg` (tlmm 121) are both `regulator-always-on`;
  `lt9611_1v2_vreg` has `vin-supply = <&vreg_l17b_1p7>`. WCD9370 also uses
  `vdd-buck-supply = <&vreg_l17b_1p7>` (line 434). The DMIC/U0701 rail is the
  same PMIC LDO17B via populated `R0703` (`dmic-design.md` lines 33-44). See
  power-sequencing section 4.

### 1.1 Topology filename is now a real build dependency

`sound/soc/qcom/qdsp6/topology.c:1398-1400` builds
`qcom/%s/%s-tplg.bin` from `card->driver_name` + `card->name`. `card->name`
comes from DT `model` (`sound/soc/qcom/common.c:189-196`). With
`card->driver_name = "qcm6490"` (`sc8280xp.c:355-358,432`) and
`model = "Quectel-Pi-H1"`, the kernel requests:

```
/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin
```

The board rootfs now tracks a symlink:
`boards/quectel-pi-h1/rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin
-> QCM6490-IDP-tplg.bin`. It is packaged by `tools/build-vendor-debs.sh`
(`cp -a` preserves symlinks) into `quectel-pi-h1-vendor`, so the filename alias
is covered by the deb-only channel. `firmware-qcom-soc` in the rootfs
(`Version: 20261019-1~bpo13+1`) still only ships `QCM6490-IDP-tplg.bin` for this
card. **Do not** revert `model` for HDMI work; keep the UCM/profile name
consistent (`boards/quectel-pi-h1/rootfs/.../Quectel-Pi-H1.conf`).

### 1.2 Driver state and two corrections to the earlier HDMI notes

`boards/quectel-pi-h1/kernel/drivers/lt9611uxd/lontium-lt9611uxd.c` is unchanged
on the points that matter for HDMI audio:

- `lt9611uxd_probe()` (lines 1481-1502) returns `-ENODEV` when
  `lcd_info.detected == 1` (panel owns DSI) before any driver registration.
- `lt9611uxd_audio_init()` (lines 1212-1259) still performs the global
  `of_find_node_by_name(NULL, "hdmi-audio-codec")` and, if found, overwrites
  `audio_pdev->dev.of_node` (lines 1243-1254). Remove this: upstream ASoC
  parent-of_node fallback already resolves `&lt9611_uxd_codec`; a global node
  would match the wrong device.
- The codec platform device is created with `dev = &client->dev` (the i2c
  device, DT node `hdmi-bridge@41`), so `sound-dai = <&lt9611_uxd_codec 0>`
  resolves once the global override is removed. DAI index 0 is `i2s-hifi`
  (hdmi-codec registers one DAI; `hdmi-codec.c:1010-1022`, `1115-1122`).
- **New correction:** `lt9611uxd_codec_ops` (lines 1205-1210) has no `.get_eld`
  callback. `hdmi_codec_startup()` only fetches ELD from the codec driver when
  `.get_eld` exists (`sound/soc/codecs/hdmi-codec.c:468-483`). Therefore the
  `default_eld[]` copied into `lt9611uxd->connector.eld` at line 1235 never
  reaches hdmi-codec/userspace. Playback itself can still run (machine fixup
  forces the format and no ELD constraint is applied), but any userspace that
  requires a valid ELD (PipeWire/PAL style) will see no ELD. Add a `.get_eld`
  op returning `lt9611uxd->connector.eld`, or migrate the driver to the 7.2 DRM
  HDMI-audio helper; the former is the minimal board patch.
- `lt9611uxd_hdmi_hw_params()` only validates rate (32k/44.1k/48k/88.2k/96k/
  176.4k/192k), width (16/18/20/24) and `HDMI_I2S`/`HDMI_SPDIF`; it does **not**
  program LT9611 audio registers. Whether the UXD MCU auto-detects audio when a
  valid I2S stream reaches it is **unverified** (in-tree UXC says the chip
  auto-detects; UXD may differ).
- **PM gap in Option A:** the driver keeps `.driver.pm = &lt9611uxd_bridge_pm_ops`
  (`lontium-lt9611uxd.c:1738-1740,1758`), and
  `lt9611uxd_bridge_suspend()`/`lt9611uxd_bridge_resume()` (:1712-1736)
  unconditionally call `disable_irq`/`enable_irq`,
  `lt9611uxd_regulator_{disable,enable}()`, and `gpiod_set_value_cansleep` on
  resources that audio-only setup must not initialize. Any audio-only path must
  guard both PM callbacks as well as remove (section 5.2).

## 2. How to obtain an AudioReach topology with PRIMARY_MI2S_RX

### 2.1 Sources searched (2026-12-18)

1. **Linaro/linux-msm `audioreach-topology`** (cloned shallow to `/tmp/artopo`,
   upstream commit `592149f` main at time of research). The m4 board sources
   are listed in `CMakeLists.txt:58-62`:
   - `qcm6490/QCM6490-IDP.m4`: streams MultiMedia1/3 playback,
     MultiMedia2/4 capture; backends WSA_CODEC_DMA_RX_0, VA_CODEC_DMA_TX_0,
     RX_CODEC_DMA_RX_0, TX_CODEC_DMA_TX_3. **No MI2S backend at all** (this
     matches the shipped `QCM6490-IDP-tplg.bin`).
   - `qcs6490/QCS6490-RB3Gen2.m4`: has `SECONDARY_MI2S_RX` (graph 18,
     `device18.i2s_rx1`, `Secondary MI2S Playback`) and WSA/RX/TX/VA; **no
     PRIMARY_MI2S_RX**. Shipped `QCS6490-RB3Gen2-tplg.bin` strings match.
   - `qcs6490/QCS6490-Thundercomm-RubikPi3.m4:65-69`: **has PRIMARY_MI2S_RX
     (graph 16)**, using
     `DEVICE_SG_ADD(audioreach/subgraph-device-i2s-playback.m4, `Primary',
     PRIMARY_MI2S_RX, `S16_LE', 48000, 48000, 2, 2,
     LPAIF_INTF_TYPE_LPAIF, I2S_INTF_TYPE_PRIMARY, SD_LINE_IDX_I2S_SD0,
     DATA_FORMAT_FIXED_POINT, 0x4005, 0x4005, 0x6050, `PRIMARY_MI2S_RX')`
     and routes `MultiMedia1` to it (lines 108-109). It also defines other MI2S
     backends and has no WCD RX/TX/VA in its strings, so its binary cannot be
     dropped in for the WCD9370 + DMIC card.
   - `qcs6490/QCS6490-Radxa-Dragon-Q6A.m4`: has RX/TX WCD and DP graph 104, no
     MI2S.
   - Other `qcs6490/*` targets do not add a primary-MI2S + WCD/VA combination.
   - Build tooling: host has `/usr/bin/m4` and `/usr/bin/alsatplg`;
     `CMakeLists.txt` runs `m4 -> alsatplg -c`. No prebuilt topology with
     PRIMARY_MI2S_RX + WCD9370 + VA exists; **a small board-specific m4/binary
     must be generated**.
2. **QLI packages extracted at `/tmp/qli-audio/x`**: `audioreach-conf`
   (`1.3.0-0qli1~bpo13+1`) and `audioreach-pal`/plugins contain **no tplg
   binaries**. They ship PAL XML only (`etc/audioreach/usecaseKvManager.xml`,
   `usr/share/audioreach/mixer_paths_QCS6490_RB3Gen2.xml`,
   `resourcemanager_*`, `card-defs.xml`, `acdbdata/...`). In particular
   `/tmp/qli-audio/x/etc/audioreach/usecaseKvManager.xml` still maps
   `PAL_DEVICE_OUT_HDMI` to GKV `0xA2000010` and AUX to `0xA2000013`; that is the
   vendor PAL/ACDB stack, not used by the 7.2 ASoC + UCM card (PLAN decision).
   None of these XMLs provide an ADSP topology.
3. **Shipped Debian `firmware-qcom-soc` (`20261019-1~bpo13+1`)** file list
   (`out/quectel-pi-h1/flash/rootfs/var/lib/dpkg/info/firmware-qcom-soc.list`),
   `-tplg.bin` files under `qcom/`:
   - `qcm6490/QCM6490-IDP-tplg.bin` (22492 B): VA/WSA/RX/TX graphs only; no I2S.
   - `qcs6490/QCS6490-RB3Gen2-tplg.bin` (22880 B): DP graph 104 +
     SECONDARY_MI2S_RX graph 18 + WSA/RX/TX/VA; no primary MI2S.
   - `qcs6490/Thundercomm/RubikPi3/QCS6490-Thundercomm-RubikPi3-tplg.bin`:
     PRIMARY_MI2S_RX graph 16 + several other MI2S; no WCD/VA.
   - `qcs6490/QCS6490-Radxa-Dragon-Q6A-tplg.bin`: DP + WCD RX/TX; no MI2S.
   - `qcs6490/QCS6490-RB3Gen2-Industrial-Mezz-tplg.bin` symlink to
     `QCM6490-IDP-tplg.bin`; plus symlinks for Radxa/RubikPi3.
   None has PRIMARY_MI2S_RX together with the WCD9370/VA/DMIC backends.
4. **Debian `audioreach-topology` package**: not present in the rootfs/package
   list; the topology source is the Linaro github repo above, and the binaries
   are shipped in `firmware-qcom-soc`.

### 2.2 Minimal custom topology (recommended)

Derive from `qcm6490/QCM6490-IDP.m4` (keeps the existing MULTIMEDIA/VA/WCD
streams and PCM numbering intact) and **replace the unused WSA backend with
PRIMARY_MI2S_RX**, routing existing `MultiMedia1 Playback` (PCM device 0) to it.
This is minimal because the H1 DTS already deletes `wsa-dai-link`; WSA is never
used here.

Change in the m4 copy:

- Remove/replace lines 50-54 (WSA `DEVICE_SG_ADD`) with the primary I2S stanza
  copied from `QCS6490-Thundercomm-RubikPi3.m4:65-69`, keeping unique IIDs.
  The IDP stream `MultiMedia4` uses module IID 0x6050, so do not reuse 0x6050;
  the removed WSA block leaves `0x4005/0x4005/0x6060` free (or use
  `0x4009/0x4009/0x6070`). Example using the freed WSA IDs:

```m4
DEVICE_SG_ADD(audioreach/subgraph-device-i2s-playback.m4, `Primary', PRIMARY_MI2S_RX,
	`S16_LE', 48000, 48000, 2, 2,
	LPAIF_INTF_TYPE_LPAIF, I2S_INTF_TYPE_PRIMARY, SD_LINE_IDX_I2S_SD0, DATA_FORMAT_FIXED_POINT,
	0x00004005, 0x00004005, 0x00006060, `PRIMARY_MI2S_RX')
STREAM_DEVICE_PLAYBACK_MIXER(PRIMARY_MI2S_RX, ``PRIMARY_MI2S_RX'', ``MultiMedia1'')
STREAM_DEVICE_PLAYBACK_ROUTE(PRIMARY_MI2S_RX, ``PRIMARY_MI2S_RX Audio Mixer'', ``MultiMedia1, stream0.logger1'')
```

Keep RX_CODEC_DMA_RX_0 -> MultiMedia3, TX_CODEC_DMA_TX_3 -> MultiMedia4
capture, VA_CODEC_DMA_TX_0 -> MultiMedia2 capture, and the existing stream
subgraphs. Expected resulting strings: `device16.i2s_rx1`, `device16.logger1`,
`PRIMARY_MI2S_RX Audio Mixer`, `Primary MI2S Playback`, plus the existing
`MultiMedia1 Playback`, `RX_CODEC_DMA_RX_0...`, `VA_CODEC_DMA_TX_0...`,
`TX_CODEC_DMA_TX_3...`. `PRIMARY_MI2S_RX = 16`,
`LPAIF_INTF_TYPE_LPAIF = 0`, `I2S_INTF_TYPE_PRIMARY = 0`,
`SD_LINE_IDX_I2S_SD0 = 1`, `DATA_FORMAT_FIXED_POINT` are in
`/tmp/artopo/audioreach/audioreach.m4:55,67,72,190`; the backend graph uses
SD0 (`gpio98` = `mi2s0_data0`) per schematic (LT9611 only uses data0).

Build command on host (verified tools exist; build not run here):

```bash
m4 -I /tmp/artopo -I /tmp/artopo/build \
   <copy-of-QCM6490-IDP-with-primary-i2s>.m4 > Quectel-Pi-H1.conf
alsatplg -c Quectel-Pi-H1.conf -o Quectel-Pi-H1-tplg.bin
```

Package it through the existing deb-only channel: replace the tracked symlink
at `boards/quectel-pi-h1/rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin`
with the generated blob (or add a board-local build step that writes that path
before `tools/build-vendor-debs.sh`). `tools/build-vendor-debs.sh` copies
`boards/<board>/rootfs/` with `cp -a`, `chmod -R go-w`, and builds the
`quectel-pi-h1-vendor` deb; `rootfs-quectel-pi-h1.yaml` installs it through
`aptlocalrepo`. No manual board copy. Keep the `QCM6490-IDP-tplg.bin` package
file untouched; the new filename matches the `Quectel-Pi-H1` card name. Also
record the m4 source/upstream commit and build command in the task log README.

## 3. 1.7 reference mapping (HDMI audio only)

Reference tree `/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01` (6.6
vendor): facts only; not to be copied. DP commits are out of scope per lead.

| 1.7 commit / fact | 7.2 upstream equivalent | Vendor-only / note |
|---|---|---|
| `75152f94ac`: ACDB `qcm6490_idp` has only GKV `0xA2000006` (HDMI_RX), while `usecaseKvManager.xml` used `0xA2000010`/`0xA2000013`; fixed XML to `0xA2000006` | No PAL/ACDB on the 7.2 ASoC+UCM path; topology graph ids (`16` primary MI2S) and DAI links replace GKV routing | **Vendor-only**: PAL/ACDB XML, `qcom-pal_git.bbappend`, `usecaseKvManager.xml`. Do not add ACDB/PAL to the rootfs. |
| `75152f94ac`: MI2S pins 96-100 were left in GPIO function because DAPM pinctrl switching did not run under AudioReach; fixed by `&tlmm { pinctrl-names="default"; pinctrl-0=<&mi2s0_data0>,<&mi2s0_data1>,<&mi2s0_mclk>,<&mi2s0_sclk>,<&mi2s0_ws>; }` (hog) and setting all stub-codec pinctrl states to active | On 7.2 use `&sound { pinctrl-names="default"; pinctrl-0=<&mi2s0_mclk>,<&mi2s0_sclk>,<&mi2s0_ws>,<&mi2s0_data0>; }` (states in `kodiak.dtsi:5972-5995`). Only `data0` reaches LT9611; data1 is not connected in the schematic. The `&tlmm` hog is a valid fallback if card-driven pinctrl does not stick | Pinctrl hog itself is a board-level workaround, acceptable in DTS; no stub-codec/driver state hack needed. Verify pinmux after boot (section 5). |
| `75152f94ac`: global `hdmi-audio-codec` node + `lt9611uxc_audio_init()` `of_node` override; PAL `DisplayPort::getEldInfo()` read first ELD (`HDMI/DP0`) instead of LT9611 ELD (`HDMI/DP1`) and patched PAL to index by controller | No global DT node; remove the UXD `of_find_node_by_name` override and rely on parent i2c `of_node` (`hdmi-bridge@41`). The 7.2 ASoC path has no PAL ELD lookup; hdmi-codec gets ELD through its `.get_eld` op (currently missing — add it) | **Vendor-only**: `prebuild/audio-profile` XML, `0001-pal-fix-eld-index.patch`, `qcom-pal_git.bbappend`. |
| `3090081fc1` ("enable HDMI I2S path, DSP not working"): added DTS global hdmi codec node, mi2s0 sleep/active pinctrl, `msm_stub_codec` sd-lines=0, q6afe-dai SD-line override patch, `soc-core.c` optional DAI-link patch | Topology gives primary MI2S backend `sd_line_idx=SD0` (`SD_LINE_IDX_I2S_SD0`); proper DAI link is a normal static BE with `<&lt9611_uxd_codec 0>`; no `msm_stub_codec` in 7.2 | **Vendor-only**: `msm_stub_codec`, global node, `qcom,optional-dai-link` `/ `soc-core.c` optional-link hack. 7.2 requires a real component; solve panel ownership in UXD probe (section 5). |
| `2e874b8373`: LT9611UXC hdmi-codec pdev registered before `of_node` set, so component matched wrong/no DAI; split alloc/add and set of_node before `platform_device_add` | Not needed when using parent-of_node fallback: `devm`/platform device parent is the i2c client whose `of_node` is `lt9611_uxd_codec`; remove the global node rather than copying this ordering fix | **Vendor-only** bug/fix for UXC+global-node design; UXD still has the dead global lookup to delete. |
| `0aebf20027`: UXC injected default LPCM SAD when EDID had zero SADs; PAL sink list cleanup | UXD already has `default_eld[]` with LPCM 2ch 48k SAD (`lontium-lt9611uxd.c:1220-1235`); expose it via `.get_eld`. Per-display no-SAD EDID handling is still needed if observed, but via hdmi-codec/DRM connector ELD, not PAL | PAL/PipeWire sink cleanup is **vendor-only**. UXD `get_edid` path returns DRM EDID; whether DRM connector ELD has SAD on zero-SAD monitors is **unverified**. |
| `666d111cd2`: ACDB update for Primary MI2S I2S endpoint config | Topology primary I2S device graph is the equivalent; no ACDB blob | **Vendor-only** ACDB. |
| `876fbc0af6`: H1 LT9611UXD EDID compat / 5V enable (display, not audio) | Current board DTS/driver already carries LT9611UXD 5V enable (tlmm7), 3v3/1v2 rails (tlmm46/121) and EDID retry/firmware driver; no audio action | Vendor-specific display fix history; keep driver as-is for display ownership. |
| `ab1072f7f0`: L17B(PM7325 LDO17) OCP hardware reset at headphone playback end, with HDMI display attached; fixes were GPU `a6xx_gmu_force_off` `disable_irq` removal, WCD9370 5ms HPH PA-off -> class-H collapse delay, LT9611UXC regulator enable stagger 50ms | Current 7.2 tree already has no `disable_irq(gpu->irq)` in `a6xx_gmu_force_off()` (`drivers/gpu/drm/msm/adreno/a6xx_gmu.c:1126-1169`); WCD9370 delay is present in `sound/soc/codecs/wcd937x.c:638,709` and comes from untracked board patch `0007-sound-soc-wcd937x-separate-hph-pa-off-from-clsh-collapse.patch`; UXD `lt9611uxd_regulator_enable()` staggers vcc/vdd by 5-10 ms (`lontium-lt9611uxd.c:633-647`) and board DTS marks both rails always-on | See section 4. The 50 ms stagger was only in UXC; check whether UXD needs it only if OCP is observed. Ensure untracked patch 0007 is properly included in the final change set. |

No DP commits are included here by scope change.

## 4. LT9611 power-sequencing impact (HDMI plan)

Board rail facts (schematic sheet 6 and board DTS):

- PM7325 LDO17B (`vreg_l17b_1p7`, labelled `LDO17B_1V8` in schematic) feeds:
  - WCD9370 `vdd-buck-supply` (`qcs6490-quectel-pi-h1.dts:434`),
  - `lt9611_1v2_vreg` `vin-supply` (`qcs6490-quectel-pi-h1.dts:101`), enabled by
    tlmm 121 and `regulator-always-on` (lines 93-102),
  - DMIC U0701 `DMIC_POWER` through populated `R0703` (`dmic-design.md:33-44`).
- `lt9611_3v3_vreg` (tlmm 46) is likewise always-on (lines 83-91).
- 1.7 measured `AMBERJACK OCP` / `PMIC:1 LDO:17` resets at headphone
  playback end when the display/HDMI was active (`ab1072f7f0`). Its fixes are
  the 5 ms HPH-off delay, removing a GPU recovery-period `disable_irq` bug that
  caused repeated power-domain collapse, and staggering LT9611 rails.
- Current 7.2 status: GPU `disable_irq` removal is present upstream; WCD9370
  5 ms delay is in the 7.2 tree via board patch 0007 (currently untracked);
  UXD already delays 5-10 ms between vcc/vdd enables, and the board DTS forces
  both LT9611 rails always-on so they are not toggled per playback.
- Consequence for the HDMI audio plan: **do not** change LT9611 power to
  per-stream/per-PCM control and do not add a runtime regulator enable/disable
  around HDMI PCM startup; that would inject an L17B inrush on top of the WCD
  buck and DMIC load. Keep the current always-on regulators. If HDMI display +
  headphone playback end still trips L17B OCP during validation, candidates in
  order are: confirm patch 0007 is applied, increase UXD regulator spacing to
  `msleep(50)` (reference UXC change), or revisit display/GPU power sequence;
  only after a captured SBL/PMIC reset log (`PMIC:1 LDO:17` / AMBERJACK OCP).

## 5. Concrete minimal HDMI plan (not applied)

### 5.1 Board DTS (`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`)

1. Restore a pinctrl state on `&sound` (currently deleted at lines 506-507):
   ```dts
   pinctrl-names = "default";
   pinctrl-0 = <&mi2s0_mclk>, <&mi2s0_sclk>, <&mi2s0_ws>, <&mi2s0_data0>;
   ```
   Labels are `gpio96/97/100/98` in `kodiak.dtsi:5972-5995`; `data1` is not
   connected to LT9611, so omit it (or include `&mi2s0_data1` to match 1.7 if
   measured pin state requires it). Fallback if `&sound` pinctrl is not applied
   or is reverted: add the 1.7-style `&tlmm` pinctrl hog for the same pins.
2. Add the HDMI playback BE link under `&sound` (keep all current links):
   ```dts
   hdmi-playback-dai-link {
       link-name = "HDMI Playback";
       codec { sound-dai = <&lt9611_uxd_codec 0>; };
       cpu { sound-dai = <&q6apmbedai PRIMARY_MI2S_RX>; };
       platform { sound-dai = <&q6apm>; };
   };
   ```
   Keep `lt9611_uxd_codec` `#sound-dai-cells = <1>` (line 155). Do not add a
   global `hdmi-audio-codec` node. Leave DP link out of this HDMI change.
3. Keep regulator and WCD9370 DTS untouched; do not add LT9611 power toggling.

### 5.2 Kernel driver patch (`boards/quectel-pi-h1/kernel/drivers/lt9611uxd/lontium-lt9611uxd.c`)

1. In `lt9611uxd_audio_init()` remove the `codec_node`
   `of_find_node_by_name(NULL, "hdmi-audio-codec")` lookup, the
   `audio_pdev->dev.of_node = codec_node` overwrite, and `of_node_put(codec_node)`
   (lines 1214, 1243-1256). Keep default ELD copy and
   `platform_device_register_data(dev, ...)` with `dev = &client->dev`.
2. Add a `.get_eld` callback to `lt9611uxd_codec_ops` (around lines 1205-1210)
   with an explicit contract (`hdmi_codec_startup()` at
   `hdmi-codec.c:468-483` treats any non-zero return as fatal): copy
   `min(len, sizeof(lt9611uxd->connector.eld))` bytes into the caller buffer and
   return 0 only when a valid ELD is actually available; never return a positive
   length and never write past `len`. Track validity (e.g. `eld_valid`) or fail
   with `-ENODATA` when `len` is too small or no ELD was populated. Normal UXD
   init copies `default_eld[]` at line 1235, so the normal path copies the
   capped buffer and returns 0; the error contract is for the no-ELD case rather
   than returning 0 with an empty buffer. Zero the remainder of `connector.eld`
   as today.
3. Make the hdmi-codec component exist when the panel owns DSI
   (`lcd_info.detected == 1`, `lt9611uxd_probe()` lines 1489-1502). Minimal
   Option A: in the `case 1` path, allocate/initialize only the driver state
   needed for `lt9611uxd_audio_init()` (dev, client, default ELD; do **not**
   touch I2C, regmap, firmware, regulators, GPIOs, DSI, IRQ, or
   `drm_bridge_add()`), set `i2c_set_clientdata()`, call
   `lt9611uxd_audio_init()`, mark an `audio_only` flag, and return 0. This only
   makes the codec component/card bind on the panel-owned-DSI configuration; it
   does **not** make HDMI audio work there because LT9611 is not I2C-initialised,
   reset, regulator-enabled, firmware-loaded or connected to the DSI mux
   (actual HDMI audio requires the HDMI-side mux/display path). Keep the
   existing `-ENODEV` for states 3/4 and `-EPROBE_DEFER` for state -1. Ensure a
   probe retry cannot register a second hdmi-codec pdev (state 1 returns 0; no
   re-probe). Do not copy the vendor global-node/`qcom,optional-dai-link` hacks.
   Add `audio_only` guards to every path that touches uninitialized resources:
   - `lt9611uxd_bridge_suspend()` and `lt9611uxd_bridge_resume()` (:1712-1736)
     must return 0 immediately when `audio_only`, before `disable_irq`,
     `enable_irq`, regulator, reset-gpio or reset access; the PM ops remain
     attached via `.driver.pm` (:1738-1740,1758).
   - `lt9611uxd_remove()` (:1697) must, for `audio_only`, call only
     `lt9611uxd_audio_exit()` and return, skipping `disable_irq` (IRQ was never
     requested/enabled), `cancel_work_sync` (work was never initialized),
     `drm_bridge_remove` (bridge was never added), `mutex_destroy`,
     `regulator_bulk_disable`, `of_node_put` and `gpiod_put` unless those
     specific members were actually initialized; do not touch uninitialized
     resources.
4. Optional cleanup (not required for first audio test): drive this through
   `DRM_BRIDGE_OP_HDMI_AUDIO`/`drm_hdmi_audio_helper.c`, but note that helper
   creates the codec only with the DRM connector, which does not solve the
   panel-ownership case; Option A is the minimal path.
5. Leave LT9611 power sequencing unchanged (always-on rails); no patch needed
   for first HDMI audio test. Keep patch 0007 (WCD9370 delay) in the change set
   and confirm it is tracked/applied.

### 5.3 Topology (section 2.2)

Generate `Quectel-Pi-H1-tplg.bin` from a QCM6490-IDP m4 copy replacing WSA with
primary MI2S on `MultiMedia1` (or an equivalent new topology keeping the same
stream/backends). Package at
`boards/quectel-pi-h1/rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin`
(replacing the current symlink to `QCM6490-IDP-tplg.bin` in the same deb
channel). Confirm strings contain `device16.i2s_rx1`, `PRIMARY_MI2S_RX Audio
Mixer`; keep VA/WCD graph IDs so current UCM PCM indices do not move.

### 5.4 UCM (`boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf`)

Add a playback device using the existing unused PCM0 (`MultiMedia1 Playback`,
since WCD uses PCM2 and captures use 1/3; verify PCM index with `aplay -l`):

```conf
SectionDevice."HDMI" {
	Comment "HDMI Digital Stereo Output"

	EnableSequence [
		cset "name='PRIMARY_MI2S_RX Audio Mixer MultiMedia1' 1"
	]
	DisableSequence [
		cset "name='PRIMARY_MI2S_RX Audio Mixer MultiMedia1' 0"
	]

	Value {
		PlaybackPriority 100
		PlaybackPCM "hw:${CardId},0"
		PlaybackFormat "S16_LE"
	}
}
```

The machine driver forces 48 kHz/S16_LE/2ch for every BE
(`sc8280xp.c:193-222`), so no UCM rate/channel widening is needed. Unlike DP
(`qcom_snd_dp_jack_setup`), `sc8280xp_snd_init()` does not set up an HDMI jack
for `PRIMARY_MI2S_RX`; omit `JackControl` (same as upstream RubikPi3 HDMI UCM)
unless a subsequent machine-driver patch adds one. Include the existing UCM
profile `conf.d/qcm6490/Quectel-Pi-H1.conf` unchanged; it already points to
this HiFi.conf. Keep `QCM6490-IDP` fallback profile untouched.

### 5.5 Build order and objective on-board checks (after lead GO)

1. Build kernel deb (driver patch + DTS) and vendor deb (topology); build/flash
   via existing tools (no concurrent builds; coordinate). Do not copy files onto
   the board outside the deb channel.
2. Card/bind checks:
   - `/proc/asound/cards` shows `0 [QuectelPiH1]: qcm6490 - Quectel-Pi-H1`
     (with panel present and absent).
   - dmesg has no `tplg firmware loading ... failed`, no
     `No graph found with id 16`, no `codec dai not found` / card probe defer.
   - `aplay -l` lists the HDMI playback PCM; `amixer -c0 contents` shows
     `PRIMARY_MI2S_RX Audio Mixer` and a `get_eld` path returns 0 with a
     non-empty capped ELD (default ELD) if tested via `iec958`/`card` debug.
   - With the panel fitted, verify only that the card/PCM enumerates and the
     hdmi-codec component binds and survives suspend/resume + remove/reload
     without touching uninitialized IRQ/regulator/GPIO; do not treat that state
     as proof that HDMI audio works (LT9611 is uninitialized on the panel-owned
     DSI path).
3. Pin/clock checks with HDMI display attached and panel mux on HDMI side:
   - `cat /sys/kernel/debug/pinctrl/*/pinmux-pins` or `/sys/kernel/debug/gpio`
     confirms gpio96/97/98/100 are muxed to `pri_mi2s`/`mi2s0_*`, not GPIO.
   - Playback of 48 kHz S16_LE 2ch sine via ALSA/UCM (`aplay` or PipeWire)
     succeeds; `Primary MI2S Playback`/`device16` graph opens and starts.
   - Check actual audio at the HDMI sink: **unverified** because UXD audio
     callbacks do not program registers and the machine driver has no explicit
     LPASS MI2S clock vote (`mi2s_bclk_enable` false for qcm6490). If DMA runs
     but pins stay silent, first check I2S clocks/WS toggling and LT9611 audio
     auto-detect.
4. Power/regression checks:
   - Run HDMI audio + headphone playback concurrently and at headphone
     end-of-playback with HDMI display active; inspect dmesg/SBL logs for L17B
     OCP reset (`PMIC:1 LDO:17`/AMBERJACK) and confirm no reset. Confirm WCD
     playback, headset capture, DMIC capture, line-out PA still enumerate and
     route as before (regression against current UCM).
   - With panel fitted, confirm the card/PCM stays enumerated and no duplicate
     hdmi-codec/platform device accumulates across suspend/resume or module
     reload, and that audio-only PM callbacks/remove do not crash. Actual HDMI
     audio playback is tested only with the HDMI-side mux/display path active
     (panel absent or mux on LT9611); the design does not claim HDMI audio works
     while the panel owns DSI.
5. If no sound or OCP occurs, record raw dmesg (`amixer` controls, pinctrl,
   `aplay -l`, SBL/PMIC log) in `log/2026-12-18-audio-wcd9370/` before changing
   one variable (topology vs pinctrl vs clock vs power).

## 6. Risks / open questions

1. **Topology IID uniqueness** and actual PCM index mapping must be validated
   with `alsatplg`/`aplay -l`; the sketch above assumes `MultiMedia1` = PCM0 as in
   upstream QCM6490-IDP ordering.
2. **ELD exposure**: UXD has no `.get_eld`; default ELD is currently dead.
   Userspace without ELD may still play via UCM, but PipeWire/GNOME behaviour
   with a zero ELD is unverified. Zero-SAD monitor EDID injection (1.7
   `0aebf20027`) has no 7.2 UXD equivalent yet.
3. **Panel-owned DSI audio-only init**: must not touch UXD I2C/regmap/regulators
   or leave cleanup paths asymmetric; PM suspend/resume early returns and remove
   skipping uninitialized cleanup are mandatory. Test panel present/absent, plus
   repeated boot, suspend/resume and module reload; audio-only proves card/PCM
   binding only, not HDMI audio.
4. **MI2S pinmux/clock**: 7.2 `sc8280xp` has no explicit MI2S MCLK/BCLK vote for
   `qcm6490` (`mi2s_bclk_enable` only true for `shikra`); relies on ADSP graph
   clocks. First thing to check if DMA succeeds but I2S pins are idle.
5. **UXD hardware audio**: `lt9611uxd_hdmi_hw_params` is validate-only; UXD MCU
   may or may not auto-detect I2S. Hardware output unverified.
6. **L17B shared rail**: WCD9370 VDD_BUCK, LT9611 1.2 V, and DMIC power all sit
   on PM7325 LDO17B. Keep rails always-on; test HDMI+HPH end-of-playback OCP.
   Patch 0007 is currently untracked in the working tree and must be
   committed/integrated if the final change set relies on it.
