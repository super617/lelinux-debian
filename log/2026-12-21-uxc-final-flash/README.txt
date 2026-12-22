UXC board final-image flash and audio verification (2026-12-21)

Board: UXC, EDL serial EBAF82C6 (UXD 44afa12f and RK3399 untouched).
Image: out/quectel-pi-h1/flash/ built at 15:25 (commit 1a1fd02).
Command:
  cd out/quectel-pi-h1/flash
  qdl -s ufs -S EBAF82C6 -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml

Result (flash.log)
  Flashing device (PID 0x9008, serial: EBAF82C6)
  flashed "efi" successfully
  flashed "system" successfully
  rc=0

Boot verification (board-verify.txt)
  adb serial: ebaf82c6
  boot_id: cc43c52e-9a2e-4e58-a380-2b09cc9e389b
  kernel: 7.2.0-qcom-next-20260826 (Debian 13 trixie)
  UCM md5: 479ec67f641de2378589ad18d6584f8b (matches commit 1a1fd02)
  /proc/asound/cards: 0 [QuectelPiH1] qcm6490 - Quectel-Pi-H1
  aplay -l: MultiMedia1 (0), MultiMedia3 (2), MultiMedia5 (4) playback
  lsmod: hdmi_codec_alias, lontium_lt9611uxc, lontium_lt9611uxd,
         snd_soc_hdmi_codec, snd_soc_sc8280xp, snd_q6apm loaded
  no "codec dai not found" in dmesg
  jacks: HDMI Jack=on, DP0 Jack=off, Headphone Jack=off, Mic Jack=off

Audio path checks
  UCM: set _verb HiFi + _enadev "Line Out" -> rc=0
  Direct routes:
    RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia3=on,off
    PRIMARY_MI2S_RX Audio Mixer MultiMedia1=on,off
    DISPLAY_PORT_RX_0 Audio Mixer MultiMedia5=on,off
  speaker-test -D hw:0,2 -c2 -t sine -l1 -> rc=0
  arecord -D hw:0,1 -f S16_LE -r 48000 -c2 -d1 -> rc=0 (192044 bytes)
  No new q6apm/qcom-apm/ASoC errors after either test.

Not yet verified on UXC
  Fresh rootfs has no desktop user account yet, so PipeWire/GNOME Settings
  and the monitor-capture + DMIC concurrent test were not run on UXC; they
  were verified on UXD 44afa12f. First boot wizard needs an account.
  UXC dmesg has hdmi-audio-codec.3.auto: "HDMI: Unknown ELD version 0"
  messages at boot (no sound-card defer failure); UXC HDMI/DP audio with a
  connected sink remains to be tested.
