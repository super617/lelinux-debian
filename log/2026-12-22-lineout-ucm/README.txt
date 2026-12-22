2026-12-22 Line Out sink missing from GNOME Sound test

Symptoms
  - After cold boot GNOME Sound test showed only HDMI and DisplayPort;
    Line Out / Headphones channels were missing from `wpctl status`.
  - Direct ALSA `speaker-test -D hw:0,2 -c 2 -t sine -f 440 -l 1`
    produced sound, so hardware, DAPM/UCM routing and kernel were fine.

Root cause in log
  pipewire: spa.alsa: '_ucm0005.hw:QuectelPiH1,2': playback open failed: Invalid argument
  kernel:  MultiMedia3 Playback: ASoC: no backend DAIs enabled for MultiMedia3 Playback...
  wireplumber: Failed to create alsa_output.platform-sound.HiFi__Line_Out__sink

  The Line Out and Headphones UCM devices had no PlaybackFormat. On first
  activation WirePlumber opened PCM2 to probe its format before the UCM
  device route was enabled; the kernel rejected the open because the
  MultiMedia3 -> RX_CODEC_DMA_RX_0 route was not active yet. The sink
  creation was aborted and PipeWire never retried. Restarting WirePlumber
  after the route was already active created the sink.

Fix
  boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf
  add PlaybackFormat "S16_LE" alongside PlaybackPCM in both
  SectionDevice."Headphones" and SectionDevice."Line Out" (matching the
  existing HDMI and DisplayPort devices).
  Bump VENDOR_VER 15 -> 16.

Verified on UXC ebaf82c6
  - Pushed the new HiFi.conf (md5 1a825916a1f0b7b147fa3872f7f49d07) live,
    restarted WirePlumber: Line Out sink appeared and GNOME test played.
  - Physical power-cycle with the new file in the rootfs:
    `wpctl status` immediately showed:
      52. Built-in Audio Line Out playback (WCD9370 AUX)
      53. Built-in Audio DisplayPort ...
      54. Built-in Audio HDMI ...
    Line Out was the default sink and GNOME Settings test played sound
    without restarting WirePlumber.
  - Note: Headphones sink creation still logs an error while the headphone
    jack is unplugged (existing behaviour; no jack route); Line Out fixed.
  - Full build + flash of a new vendor deb/image has not been run yet;
    board verification used the live rootfs copy of the same file.
