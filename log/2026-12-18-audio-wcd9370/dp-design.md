# DisplayPort audio design — Quectel Pi H1, 7.2 (revised, read-only + DTS)

Scope: DisplayPort audio only (HDMI/LT9611 is hdmi-design-v2.md). No build and
no board access. Marked **unverified** where not measured on hardware.

## 1. Board route and current 7.2 DP state

Schematic (`boards/quectel-pi-h1/docs/Quectel-Pi-H1_SCH_V1.3_20251128.pdf`):
- Data/DP Type-C is **J2101** (sheet 20): USB2 `USB0_DP/DM`, SuperSpeed
  `USB0_SS1/SS2`, CC1/CC2, SBU1/SBU2. Motherboard side: `USB0_*` come from the
  QCS6490 SOM `usb_1` (board README: `usb_1` = usb@a600000, OTG/device).
- CC1/CC2 go to PM7250B Type-C/charger section **U2201A** (sheet 21). SBU1/SBU2
  go through SBU/DP-AUX switch **U2104** (`DIO32221MP10`, sheet 20) to
  `USB0_DP_AUX_P/M`. U2104 `/OE` = SOM `GPIO165`, `Sel` = SOM `GPIO166`
  (sheet 20; SOM sheet 3).
- J1501 (sheet 14) is a separate power-only Type-C PD input (CH224K/U1501), not
  the SoC USB data port. There is no eDP/mini-DP connector on the board; DP is
  only via J2101 Type-C alt mode (HDMI comes from LT9611UXD on DSI).

Inherited state from `qcs6490-rb3gen2.dts` before this fix:
- `&mdss_dp` status=okay, `mdss_dp_out` -> `usb_dp_qmpphy_dp_in`, `&usb_1`,
  `&usb_1_qmpphy` (mode/orientation-switch), `pmic-glink` connector@0 with
  `orientation-gpios = <&tlmm 140 GPIO_ACTIVE_HIGH>`, and `typec-mux@1c` =
  `onnn,nb7vpq904m` on i2c1.
- `dp-connector` (mini-DP) and `&mdss_edp` were also inherited from rb3gen2,
  wired to `mdss_edp_out`; H1 has neither connector.
- Board DTS had `/delete-node/ dp-dai-link;` (line 529), removing the inherited
  `DisplayPort0 Playback` BE link.

Measured board logs (`log/2026-12-18-audio-wcd9370/board/`):
- `msm-dpu` binds `ae90000.displayport-controller` and DRM initializes
  (`dmesg-full.txt:1017-1081`). There is **no** capture of
  `/sys/class/drm/card0-DP-*/status`, modes, or HPD/altmode state; DP video
  remains **unverified**.
- **P1-D1 root cause of the 9 `invalid resource (null)` lines**:
  `msm_dp_display_get_io()` (`drivers/gpu/drm/msm/dp/dp_display.c:1262-1333`)
  calls `msm_dp_ioremap()` for optional stream/MST regions: reg index 5
  (pixel stream 1), 7 (MST link 2), 8 (MST link 3), after the base indices
  0..4. `kodiak.dtsi:5717-5724` defines only five `reg` entries (0..4), so each
  `get_io()` emits 3 `dev_err_probe("invalid resource")` messages via
  `devm_platform_get_and_ioremap_resource()`. The DP driver returns success for
  those optional regions (debug-level only in code, but the helper logs
  dev_err_probe), so 9 lines = 3 probe/get_io attempts x 3 optional missing
  regions. The DP probe succeeds at 10.31 s; these are noisy-but-non-fatal, not
  a missing required resource. (The 12 `aea0000.edp` lines were the inherited
  eDP path; now disabled.)
- `pmic_glink: Failed to create device link ... supplier 1-001c` and
  `qcom-eud ... failed to get controller node for port 1` in every boot log:
  inherited nb7vpq904m on i2c1 is not fitted on H1; U2104 is the GPIO SBU mux.

orientation-gpios check: 1.7 vendor DTS for the same board
(`qcs6490-idp-pi.dts:95`) uses
`orientation-gpios = <&tlmm 140 GPIO_ACTIVE_HIGH>`, identical to inherited
rb3gen2; schematic page 3 pin U0301C-338 is named `GPIO_140`, but the text dump
does not clearly label its net. Keep tlmm140 unchanged until board measurement;
do not guess a change.

## 2. Upstream 7.2 DP audio path (verified in out/quectel-pi-h1/kernel/src)

- **mdss_dp sound-dai**: `kodiak.dtsi:5717-5770` has
  `#sound-dai-cells = <0>` on `displayport-controller@ae90000`. `dp_drm.c:311-320`
  sets `DRM_BRIDGE_OP_DP_AUDIO`, `hdmi_audio_dev = &msm_dp_display->pdev->dev`;
  `drm_hdmi_audio_helper.c` registers an `hdmi-codec` platform device parented
  to the mdss_dp device. `sound-dai = <&mdss_dp>` resolves through
  `soc_component_to_node()` parent-of_node. The codec pdev is created during
  `drm_bridge_connector_init()`, not gated on sink presence; the risk is rather
  whether the DP bridge/connector path exists at all.
- **dp_audio.c**: `msm_dp_audio_get()`/`msm_dp_audio_prepare()`/`shutdown()`
  program DP audio SDP/ACR/safe-to-exit and enable/disable the audio engine;
  prepare bails out if `active_stream_cnt == 0` (DP not connected), and
  shutdown/disable signals video via `audio_comp`.
- **q6apm DAI**: `dt-bindings/sound/qcom,q6dsp-lpass-ports.h:109,134`:
  `DISPLAY_PORT_RX_0 = DISPLAY_PORT_RX = 104`; `q6dsp-lpass-ports.c:82-97,641-648`
  defines `DISPLAY_PORT_RX_0..7` (48/96/192 kHz, S16/S24, 2..8 ch,
  name `DISPLAY_PORT_RX_0`, id 104), ops `q6hdmi_ops`.
  `q6apm-lpass-dais.c:156-190`: `q6hdmi_hw_params()` sets `cfg->dp_idx = 0` for
  `DISPLAY_PORT_RX_0`; `prepare` opens graph id `dai->id` = 104.
- **Machine driver** (`sound/soc/qcom/sc8280xp.c`):
  `sc8280xp_snd_init()` handles `DISPLAY_PORT_RX_0..7` and calls
  `qcom_snd_dp_jack_setup(rtd, &dp_jack[id], id)` -> creates DAPM control
  `"DP0 Jack"`, `SND_JACK_AVOUT`, and calls `snd_soc_component_set_jack()` on the
  codec (`-ENOTSUPP` tolerated). `sc8280xp_be_hw_params_fixup()` forces 48 kHz,
  S16_LE, 2 ch for every BE including DP; `sc8280xp_snd_hw_params()` has no DP
  special case. `qcom,qcm6490-idp-sndcard` maps to this driver (line 432).
- **Reference DT link** (`qcs6490-rb3gen2.dts:1255-1266`):
  `dp-dai-link { link-name = "DisplayPort0 Playback"; codec { sound-dai =
  <&mdss_dp>; }; cpu { sound-dai = <&q6apmbedai DISPLAY_PORT_RX_0>; };
  platform { sound-dai = <&q6apm>; }; };`

## 3. Shipped topology and packaging path (P1-D3)

- Current board firmware symlink:
  `boards/quectel-pi-h1/rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin
  -> QCM6490-IDP-tplg.bin`.
- `QCM6490-IDP-tplg.bin` (out/quectel-pi-h1/flash/rootfs/...): strings contain
  only MultiMedia1/3 Playback, MultiMedia2/4 Capture, RX_CODEC_DMA_RX_0 (113),
  TX_CODEC_DMA_TX_3 (120), VA_CODEC_DMA_TX_0 (110), WSA_CODEC_DMA_RX_0 (105).
  **No `device104`, no `display_port_rx1`, no `DISPLAY_PORT_RX_0` strings**
  -> DP playback would fail at graph open (`No graph found with id 104`).
- `QCS6490-RB3Gen2-tplg.bin` has `device104.display_port_rx1`,
  `DISPLAY_PORT_RX_0 Audio Mixer`, `DISPLAY_PORT_RX_0 Playback` (graph 104),
  plus WSA (105), VA (110), Secondary MI2S (18); it has **no** WCD RX/TX
  (113/120).
- **m4 source**: no audioreach topology `.m4` exists in this repo (only prebuilt
  `.bin` under out/.../firmware). A temporary clone exists at `/tmp/artopo`:
  `https://github.com/linux-msm/audioreach-topology`, commit
  `592149f12d1606ba905f4a70dfa4d436c3aac160` (`592149f` "GLYMUR-CRD: add headset
  playback/capture and DisplayPort backends"). Relevant files:
  `/tmp/artopo/qcm6490/QCM6490-IDP.m4` (WCD/VA/WSA, no DP),
  `/tmp/artopo/qcs6490/QCS6490-RB3Gen2.m4` (DP graph 104 on MultiMedia4, no
  WCD), and `/tmp/artopo/audioreach/subgraph-device-display-port-playback.m4` /
  `module_dp.m4`. Build steps (verified tools exist; blob not built here):
  `m4 -I /tmp/artopo -I /tmp/artopo/build <board>.m4 > <board>.conf` then
  `alsatplg -c <board>.conf -o <board>-tplg.bin` (`alsatplg` 1.2.6 on host).
  The clone in `/tmp` is not reproducible by itself: record the upstream URL,
  commit, and m4 source path in the board change; do not rely on `/tmp/artopo`.
- **One merged topology for HDMI + DP**: start from QCM6490-IDP.m4 keeping
  existing WCD/VA graphs (113/120/110) and streams (MultiMedia1/3 playback,
  MultiMedia2/4 capture). Replace the unused WSA graph (105) with
  `PRIMARY_MI2S_RX` (16) on MultiMedia1 for HDMI per hdmi-design-v2, and add
  `DISPLAY_PORT_RX_0` (104) via `subgraph-device-display-port-playback.m4`.
  The DP FE stream should be a new playback stream (e.g. MultiMedia5) so
  existing PCM indices used by the WCD UCM do not move; exact `aplay -l` PCM
  index and mixer control name must be validated after generation (unverified).
  Expected strings include `device16.i2s_rx1`, `PRIMARY_MI2S_RX Audio Mixer`,
  `device104.display_port_rx1`, `DISPLAY_PORT_RX_0 Audio Mixer/Playback`, plus
  existing `device113/120/110` strings.
- **Publication path**: replace the symlink in
  `boards/quectel-pi-h1/rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin`
  with the generated blob in the board tree (git-tracked). `tools/build-vendor-debs.sh`
  copies `boards/<board>/rootfs/` with `cp -a` into the vendor deb
  (`quectel-pi-h1-vendor`, built in `out/quectel-pi-h1/local-repo/` via
  `repo_put`), and `debian/recipes/rootfs.yaml` installs it through
  `aptlocalrepo`. Never drop files directly into `out/.../flash/rootfs` or
  replace the packaged `QCM6490-IDP-tplg.bin` in place; edit only the board
  tree via the deb channel. Keep m4 source/build notes next to the board files.

## 4. 1.7 reference commits (vendor-only unless noted)

Reference tree: `/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/sources/quectel-src/kernel/qcom-6.6`.
- `ea178e91e4`: board DT fix, `gpio-sbu-mux` with GPIO165 (/OE active-low) and
  GPIO166 (Sel active-high), single `port` endpoint to `pmic_glink_sbu`. In 7.2
  `gpio-sbu-mux.yaml` requires a listed compatible + `gpio-sbu-mux`,
  `select-gpios`, `orientation-switch`, and one `port`; with `mode-switch` it
  requires `enable-gpios`. Upstream 7.2 examples (`qcm6490-particle-tachyon.dts:189`
  and `qcs6490-thundercomm-rubikpi3.dts:367`) use
  `"pericom,pi3usb102", "gpio-sbu-mux"`, wire pmic-glink port@2 to the mux and
  port@1 directly to `usb_dp_qmpphy_out` (no retimer).
- `0777373146`: 6.6 `dp/dp_display.c` hot-unplug cleanup / skip unprepare when
  `link_ready=0`; vendor 6.6-specific workaround (7.2 DP code rewritten).
- `36371f3b6c`: DP probe non-blocking/async next_bridge; vendor 6.6 workaround.
- `10efd8edfd`: `pmic_glink_altmode.c` replays cached HPD at hpd_cb register;
  vendor DP cold-boot altmode workaround (only if 7.2 shows cold-boot no-DP).
- `96e8192dae`, `58511e9322`, `18744020b7`, `e5cd1e4eac`: PAL/AGM userspace
  stack (pal-jack-default daemon, usecaseKvManager route HDMI_Rx->DP_Rx,
  DisplayPortUpstream endpoint patch, ACDB DP calibration). **Vendor-only**, not
  applicable to the approved in-tree ASoC+UCM path; do not copy.

## 5. Minimal plan and current DTS status

Applied in `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts` (no build/board
verification yet; backup `/tmp/qcs6490-quectel-pi-h1.dts.dp-bak`):
1. **USB-C/DP base**:
   - Added root `usb_1_sbu_mux` (`gpio-sbu-mux`, compatible
     `"pericom,pi3usb102", "gpio-sbu-mux"`, enable tlmm165 active-low, select
     tlmm166 active-high, pinctrl `usb_1_sbu_default`, `mode-switch`,
     `orientation-switch`, single port endpoint to `pmic_glink_sbu_in`).
   - Deleted inherited `typec-mux@1c` (nb7vpq904m) from `&i2c1`.
   - Rewired `&pmic_glink_ss_in` -> `&usb_dp_qmpphy_out`,
     `&usb_dp_qmpphy_out` -> `&pmic_glink_ss_in`, and
     `&pmic_glink_sbu_in` -> `&usb_1_sbu_mux_ep`; left `orientation-gpios`
     tlmm140 inherited (matches 1.7 DTS, schematic net unclear).
   - Left `&usb_1_qmpphy` inherited `mode-switch; orientation-switch` in place.
2. **Inherited eDP cleanup** (evidence: no eDP/mini-DP connector on schematic;
   inherited `dp-connector` was wired to `mdss_edp_out`; 12 `aea0000.edp`
   probe errors in board log): deleted root `dp-connector`, deleted
   `remote-endpoint` on `&mdss_edp_out`, disabled `&mdss_edp` and
   `&mdss_edp_phy`.
3. **Restore DP BE link (P2-D5)**: removed only the existing
   `/delete-node/ dp-dai-link;` line from `&sound`; the inherited rb3gen2
   `dp-dai-link` (`DisplayPort0 Playback`, codec `<&mdss_dp>`, cpu
   `DISPLAY_PORT_RX_0`, platform `<&q6apm>`) now becomes active. Do **not** add
   a second `dp-dai-link` node. HDMI/primary-MI2S part of `&sound` left untouched.
4. **Topology** (not done, per instruction): generate one merged blob per §3 and
   package via the board rootfs -> vendor deb -> aptlocalrepo path.
5. **UCM** (not done): add DP device using the FE stream/PCM index read back
   from the generated topology, enable `DISPLAY_PORT_RX_0 Audio Mixer <FE>` and
   use `JackControl "DP0 Jack"` if exposed (unverified until topology build).
6. **Board measurements required before claiming success**:
   - DP video first: with USB-C DP monitor, `cat
     /sys/class/drm/card0-DP-*/status` and modes, dmesg for
     `pmic_glink`/`altmode`/`msm-dp` HPD, `gpio165/166` state, and confirm no
     `pmic_glink` supplier 1-001c failure and no `aea0000.edp` errors.
   - Then audio: `aplay -l`, `amixer -c0 controls | grep -i dp`, DP playback
     (gated on active video via `active_stream_cnt`).

## 6. Risks / open items

- DP video on this 7.2 SDK is unverified; current fix removes the wrong
  nb7vpq904m description and adds the H1 GPIO SBU mux, but the board has not
  been tested. `tlmm140` orientation net needs board confirmation if altmode
  orientation fails.
- The 9 `ae90000` invalid-resource lines are expected noisy optional-region
  probes for absent reg indices 5/7/8; do not add fake reg entries without a
  hardware/register-map reason.
- Topology must merge DP graph 104 with WCD9370 graphs and HDMI primary MI2S;
  stock QCM6490-IDP blob has no DP, RB3Gen2 blob has no WCD. Exact FE/PCM
  mapping and UCM controls remain unverified until blob generation.
- Machine driver forces 48 kHz/S16_LE/2 ch for DP; higher-rate DP audio is not
  supported by current fixup.
- PAL/ACDB DP fixes from 1.7 are vendor-only; do not port.
