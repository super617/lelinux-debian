# GNOME Settings input devices missing (2026-12-23)

Symptom: GNOME Settings -> Sound -> Input showed no input devices on the
Quectel Pi H1 image, although both PipeWire sources existed and recorded fine.

Diagnosis (measured on ebaf82c6, kernel 7.2.0-qcom-next-20260826):

- `wpctl status` listed both sources:
  - `On-board digital microphone (LPI_DMIC1)` (priority.session 1728)
  - `Headset microphone` (priority.session 1696)
- `arecord -D hw:0,1` and `pw-record --target
  alsa_input.platform-sound.HiFi__Mic__source` captured valid signal
  (PipeWire DMIC RMS ~542).
- `libpulse` (via pipewire-pulse) exposed both sources and the card input
  ports `[In] Mic` and `[In] Headset Mic`; so GNOME Settings had the devices
  available at the PulseAudio layer.
- Root cause: `boards/quectel-pi-h1/rootfs/etc/wireplumber/wireplumber.conf.d/50-quectel-acp.conf`
  set `priority.driver = 2000` and `priority.session = 2000` on the
  Headphones and Line Out sinks. WirePlumber's default-node rescan includes
  `Audio/Sink` nodes in the `default.audio.source` candidate list
  (`/usr/share/wireplumber/scripts/default-nodes/rescan.lua`), so the
  higher-priority sink won:
  `default.audio.source = {"name":"alsa_output.platform-sound.HiFi__Line_Out__sink"}`.
  Gvc / GNOME Settings could not resolve that sink name as an input source,
  leaving the Input section with no active device.
- Fix: lower the Headphones and Line Out sink priority to 1500. That still
  beats HDMI (1000) and DisplayPort (680) for default-sink selection, while
  staying below both sources (1728 / 1696), so `default.audio.source` resolves
  to the DMIC and GNOME Settings lists both inputs.

Verification: rebuilt `./build-firmware.sh quectel-pi-h1`, flashed efi+system,
logged in on GNOME; user confirmed DMIC appeared in GNOME Settings -> Sound ->
Input. Live check during diagnosis: `wpctl set-default 57` (DMIC source) made
`default.audio.source` a real source and confirmed the missing input devices
were caused by the sink-typed default-source metadata, not by DMIC hardware.
