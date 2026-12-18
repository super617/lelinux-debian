# Audio bring-up for Quectel Pi H1 WCD9370 (contract)

Board: 44afa12f only. Never operate the other adb device (1.7 test board).
SDK: /home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK
Goal: make audio work on the current QLI 2.1 / kernel 7.2 stack using the
current/new audio architecture. Do NOT port 1.7's PAL/AGM stack or copy its
XML/ACDB blindly; 1.7 is reference only for board wiring facts.

Known measured facts (2026-12-18, 44afa12f):
- Hardware per schematic (sheets 5-6): WCD9370 U0601, SoundWire RX/TX,
  headphone jack HPH_L/R, headset/analog mics, AUX_OUT -> AW8010 speaker amp,
  DMIC on LPI_DMIC1, CODEC_3V3_EN (module GPIO68) and CODEC_RST_N reset.
- Current board DTS inherits qcs6490-rb3gen2.dts sound node
  (qcom,qcs6490-rb3gen2-sndcard): WSA883x/SWR2/LPASS WSA macro + VA macro +
  UXC lt9611_codec + DP. No WCD9370 node, swr0/swr1/LPASS RX/TX macros off.
- /proc/asound/cards: no soundcards; /dev/snd only timer.
  devices_deferred: sound: snd-sc8280xp: Secondary MI2S Playback: codec dai
  not found (lt9611_codec UXC absent; board has UXD @0x41).
  PipeWire 1.6.9 + WirePlumber running, only Dummy Output.
- ADSP: remoteproc1 running qcom/qcs6490/adsp.mbn; APR/GPR services 2:1, 2:2
  registered; snd_q6apm/q6apm-dai/q6apm-lpass-dais/q6prm loaded.
  One dmesg line: qcom-apm gprsvc:service:2:1 CMD timeout for [1001021]
  (APM_CMD_GET_SPF_STATE) -- investigate, do not ignore.
- Kernel config has SND_SOC_WCD937X(_SDW), LPASS RX/TX macros, q6apm, HDMI
  codec, etc. Kernel has reference qcm6490-idp.dts with WCD9370 + swr0/swr1.

Architecture decision to confirm in Phase 1:
- 1.7 used old qcom-pal/qcom-agm/qcom-pw-pal-plugin + backend_conf/mixer XML
  + custom qcm6490.c machine driver; that must not be copied.
- Current QLI 2.1 apt repo has newer audioreach-pal/audioreach-pal-plugins,
  audioreach-pipewire-plugin (1.1.0), audioreach-conf/calibration-data and
  audioreach-dkms (blacklists in-tree q6apm modules). The current GNOME rootfs
  instead has plain PipeWire + alsa-ucm-conf (no audioreach-pal installed).
  Determine the correct NEW path for this kernel/rootfs: upstream ASoC card
  (snd-sc8280xp, q6apm) + custom UCM, or new AudioReach PAL plugin; explain
  consequences and pick one before any code edit.

Phase 1 (read-only, no code edits/build/board):
1. Verify hardware wiring from schematic as needed (WCD9370 supplies, reset,
   GPIOs, SoundWire routes, DMIC, speaker amp, headphone/headset detect).
2. Review current kernel DTS/driver requirements (qcm6490-idp.dts WCD9370,
   swr0/swr1, lpass rx/tx macros, sound card machine driver; UXD HDMI path)
   and current rootfs UCM/AudioReach package availability.
3. Report a concrete minimal first patch plan to lead for approval.

Phase 2 (after lead GO): implement board-only DTS/patch, build kernel deb
via tools/build-kernel-deb.sh (no concurrent builds; coordinate), and test
on 44afa12f. Verify ALSA card creation, codec probe, DAPM/mixer routes,
playback/capture if hardware/user permits; save raw evidence in this dir.

## APPROVED IMPLEMENTATION (lead, Phase 2 GO)
Path: in-tree ASoC snd-sc8280xp + q6apm (ADSP AudioReach graph) + board UCM.
No audioreach-pal/dkms (it blacklists in-tree q6apm). Scope: HPH out,
headset mic (ADC2/AMIC2), AUX line out. No WSA, no VA DMIC, no HDMI audio yet.
Steps, one hypothesis each, archive files to /tmp before edits:
 S1 DTS (board file only): fixed regulator for CODEC_3V3_EN tlmm 68
   (always-on; upstream binding has no power-gpios); wcd9370 node as in
   qcm6490-idp.dts (reset tlmm 83, us-euro tlmm 8, supplies l17b/l18b/bob);
   &swr0 wcd937x_rx codec@0,4 + &swr1 wcd937x_tx codec@0,3 with idp port
   mappings; enable lpass_rx/tx macros; disable swr2/wsa macro/WSA amps;
   replace &sound: /delete-node/ inherited links, compatible
   qcom,qcm6490-idp-sndcard, links: wcd-playback (RX_CODEC_DMA_RX_0,
   wcd9370 0+swr0+rx_macro), wcd-capture (TX_CODEC_DMA_TX_3,
   wcd9370 1+swr1+tx_macro), plus FE multimedia links as idp does.
   Verify against schematic p5/p6 before build.
 S2 build kernel deb (tools/build-kernel-deb.sh quectel-pi-h1), flash/install
   on 44afa12f only after lead GO. Judge: /proc/asound/cards has card,
   wcd937x bound, no deferred sound, APM timeout status recorded.
 S3 UCM under boards/quectel-pi-h1/rootfs (vendor deb) for card
   driver_name qcm6490 model from DTS: HiFi with Headphones, Headset Mic,
   Line Out (AUX_RDAC + AUX switch per 1.7 mixer_paths as reference).
 S4 test: aplay sine to hw, arecord rms, pactl list sinks shows non-dummy.
S5 (later, separate GO) HDMI audio via LT9611 UxD, 1.7 is reference only:
  1.7 facts: PRIMARY_MI2S_RX (gpio96-100 mi2s0, not Secondary as rb3gen2),
  hdmi-codec pdev with of_node hacked to a global hdmi-audio-codec node, and
  a vendor qcom,optional-dai-link patch in common.c. Do NOT copy these.
  New way: sound-dai = <&lt9611_uxd 0> (ASoC falls back to parent of_node);
  UxD may be absent when the DSI panel owns DSI, so HDMI must not block the
  WCD card -- evaluate a separate HDMI card vs upstream-acceptable option.
APM CMD timeout: if card does not come up, capture dmesg/gpr trace and
report; do not patch ADSP code without lead approval.

Rules: English code/comments <=2 lines; edit tool only; no version bump or
commit by subagent; no third-party/closed 1.7 configs copied. Mark anything
not measured as unverified. Stop and report if other board could be affected.
