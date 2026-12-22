Line Out playback hang after reboot — root cause and fix (2026-12-21)

Symptom
- After reboot, playing the GNOME Settings Line Out test tone hung Settings.
- dmesg showed:
  qcom-apm gprsvc:service:2:1: CMD timeout for [1001002] opcode
  q6apm-lpass-dais ... Failed to start APM port 113
  MultiMedia3 Playback ... ASoC error (-110): trigger FE cmd: 1 failed
  ... Failed to set media format -22 / snd_soc_dai_prepare() on RX_CODEC_DMA_RX_0

Root cause
- The AudioReach mixer input controls under RX_CODEC_DMA_RX_0 are mutually
  exclusive. Writing one input to 1 clears the previously enabled input.
- The new UCM verb enabled RX_CODEC MultiMedia3 (Line Out), then MultiMedia1
  (HDMI fallback) and MultiMedia5 (DisplayPort fallback). The last write won,
  leaving RX_CODEC routed to MultiMedia5 while Line Out plays PCM2p/MultiMedia3.
- HDMI/DisplayPort device EnableSequences also wrote RX_CODEC MultiMedia1/5,
  changing the shared route away from Line Out.
- Verified with:
  amixer -D hw:0 cset name="RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia3" 1
  -> only MultiMedia3 is on; MultiMedia1/5 are off.
  Direct ALSA open of hw:0,2/0,4 failed until each FE had an active BE route.

Fix
- File: boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf
- SectionVerb now enables three independent direct routes:
  RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia3 1        (Line Out/Headphones)
  PRIMARY_MI2S_RX Audio Mixer MultiMedia1 1          (HDMI)
  DISPLAY_PORT_RX_0 Audio Mixer MultiMedia5 1        (DisplayPort)
- Removed all RX_CODEC MultiMedia1/MultiMedia5 writes from the verb and
  HDMI/DisplayPort device sequences.
- HDMI Device: only PRIMARY_MI2S_RX MultiMedia1 1/0.
- DisplayPort Device: only DISPLAY_PORT_RX_0 MultiMedia5 1/0.
- Headphones/Line Out Devices set RX_CODEC MultiMedia3 1 on enable and 0 on
  disable, matching the upstream Radxa UCM pattern.
- Kept patch 0013 (q6apm-dai PLAYBACK_MIN_PERIOD_SIZE 12288 bytes = 3360 frames)
  already present in the flashed kernel.

Verification (board 44afa12f, fresh boot boot_id ac10281a-46d8-4aaa-939a-0c71d52e6623)
- Kernel 7.2.0-qcom-next-20260826, UCM md5 479ec67f641de2378589ad18d6584f8b.
- Hydrated route check:
  RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia3=on
  PRIMARY_MI2S_RX Audio Mixer MultiMedia1=on
  DISPLAY_PORT_RX_0 Audio Mixer MultiMedia5=on
- With GNOME Settings open (Line Out monitor + DMIC capture active):
  pw-play --target 52 /tmp/pw-tone.wav -> RC=0
  No new q6apm/qcom-apm/ASoC errors.
  /proc/asound/card0/pcm2p/sub0/status = RUNNING, delay advancing,
  hw_params period_size=3360 buffer_size=26880.
- Concurrent DMIC record + Line Out play: both PCM1c and PCM2p RUNNING, no errors.
- Built image artifacts:
  ./build-firmware.sh quectel-pi-h1 -> BUILD_RC=0 (build.log)
  out/quectel-pi-h1/rootfs.tar contains the fixed HiFi.conf (md5 match).
  Note: 0008/0009/0010 were temporarily moved out for the build and restored.
- Board-local copy of the same HiFi.conf was used for the live/fresh-boot tests.
- Board was additionally given temporary GDM autologin for p during automated
  testing (/etc/gdm3/daemon.conf); this is not part of the SDK image.
