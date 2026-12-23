# Audio task split (2026-12-22)

Board: Quectel Pi H1, adb serial `ebaf82c6` only. Never touch other devices.
Lead owns board access, builds, flashing and final review. Workers are read-only
except for their explicitly owned files. Do not run adb, do not build, do not
flash, do not edit files outside your ownership. Keep output files concise.

## Current verified state

- Jack detection experimentally fixed on board by loading
  `out/quectel-pi-h1/kernel/obj/sound/soc/codecs/snd-soc-wcd-mbhc.ko`:
  - removed the early `wcd_mbhc_compute_impedance()` in the poll branch;
  - for `mbhc_plug_state` boards, ignored `wcd_check_cross_conn()` so GPIO8
    stays low (EU state); boot reads `output_mv=1137`, `plug_type=1` (HEADSET);
  - `Headphone Jack=on`, `Mic Jack=on`, GNOME Settings profile is Headphones.
- SoundWire map on playback:
  `WCD Playback: sdw-map final cpu RX_CODEC_DMA_RX_0 tx_cnt=0 rx_cnt=15 rx1=0x3`,
  `qcom-soundwire 3210000.soundwire: swrm-map p1=1/0x3 p4=1/0x0`.
  DTS mapping is `<qcom,rx-port-mapping = <1 2 3 4 5>>` and
  `qcom,rx-channel-mapping = <1 2 1 1 2 1 1 2>`; runtime DT read confirmed.
- Mixer/DAPM during Headphones playback: `RX_MACRO RX0/RX1 MUX=AIF1_PB`,
  `RX INT0_1 MIX1 INP0=RX0`, `RX INT1_1 MIX1 INP0=RX1`,
  HPHL/HPHR switches/RDACs On, both volumes 20, RX_RX0/RX_RX1 Digital Volume 84,
  RX0/RX1 LPASS path registers identical (0x400 vs 0x480).
- Remaining symptom: left PCM channel (440Hz left-only file) is audible in
  BOTH ears; right PCM channel (880Hz right-only file) is silent in both ears.
  Manual swap test (`RX INT0_1<-RX1`, `RX INT1_1<-RX0`) was just played on board
  and user response is pending.
- UCM: `HiFi.conf` still has local Headphones `EnableSequence` line
  `cset "name='RX_MACRO RX1 MUX' ZERO"` conflicting with included
  `HeadphoneEnableSeq.conf`; `PlaybackMixerElem "HP"` is invalid
  (`Path HP is not a volume or mute control`). WirePlumber config on board is
  auto-profile=false + auto-port=true (repo file still has auto-profile=true).
- Current experimental source touches `out/quectel-pi-h1/kernel/src/sound/soc/
  codecs/wcd-mbhc-v2.c`, `sound/soc/qcom/sdw.c`, `drivers/soundwire/qcom.c`.
  `/tmp/wcd-mbhc-v2.c.step1` is the pristine post-patch-0009 wcd-mbhc source.

## Worker tasks

### 1. task-right-channel (owner: `task-right-channel`)
Deliver `log/2026-12-22-audio-rootcause/task-right-channel.md`.
Analyze why right PCM channel is silent and left appears in both ears:
read `out/quectel-pi-h1/kernel/src/sound/soc/codecs/lpass-rx-macro.c`,
`wcd937x.c`, `wcd937x-sdw.c`, `sound/soc/qcom/qdsp6/audioreach.c`,
`q6apm-dai.c`, `q6apm-lpass-dais.c`, plus current logs. Check
`AIF1_PB` -> RX0/RX1 -> INT0/INT1 -> HPH_L/HPH_R data path, channel maps,
`q6dma_hw_params`/`audioreach_set_default_channel_mapping`, and whether
`QCM6490-IDP-tplg.bin`/topology or machine DTS can duplicate channel 0.
Do not edit code. Give: ranked root-cause candidates, each with exact
file:line evidence, and 2 concrete one-variable board tests the lead can run.

### 2. task-ucm-profile (owner: `task-ucm-profile`)
Own and edit only files under
`boards/quectel-pi-h1/rootfs/etc/wireplumber/` and
`boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/` (plus a short
`log/2026-12-22-audio-rootcause/task-ucm-profile.md`).
Fix the UCM/ALSA/Profile issues found in source analysis:
- remove the conflicting `RX_MACRO RX1 MUX ZERO` in Headphones EnableSequence;
- replace/remove invalid `PlaybackMixerElem "HP"` (check PipeWire ACP);
- make profile/route selection show Headphones when Headphone Jack is on and
  Line Out when off despite HDMI/DP sharing both profiles. Evaluate a small
  WirePlumber Lua hook vs UCM verb split; implement the least invasive one;
- set final `50-quectel-acp.conf` to `api.acp.auto-profile=false`,
  `api.acp.auto-port=true` (explain).
Do not touch kernel/DTS/board.env. Report exact files changed and rationale;
run syntax checks only if available (`luac -p`, JSON parse).

### 3. task-kernel-jack (owner: `task-kernel-jack`)
Own `boards/quectel-pi-h1/kernel/patches/0018-*.patch` and
`log/2026-12-22-audio-rootcause/task-kernel-jack.md`.
Turn the verified experimental MBHC behavior into a clean minimal kernel patch
against post-0009 source (`/tmp/wcd-mbhc-v2.c.step1`), without debug-only
`dev_info` noise. Decide and document how to avoid false cross-connection swap
without breaking CTIA headsets: prefer a robust ADC/cross-conn ordering or a
board-scoped condition rather than hard-disabling swap for all poll boards.
Verify `patch -p1 --dry-run` against a temp copy of the post-0009 tree.
No build, no adb. Include exact patch path and verification output.

## Lead follow-up
Review all three deliverables, apply accepted patches, run fast module build,
push/reboot board, run board tests (jack/headphones stereo/Line Out/GNOME),
then commit patches/rootfs/log and run full firmware build + flash validation.
