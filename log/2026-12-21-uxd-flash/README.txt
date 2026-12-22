UXD carrier flash check with adaptive HDMI alias kmod, 2026-12-21

Scope
-----
The UXD board was in 9008 EDL as Qualcomm 05c6:9008 serial 44AFA12F. A second
USB device was the Rockchip RK3399 (2207:330c Mask ROM); it was never used as
a QDL target. The flashed artifacts were the same 2026-12-21 13:51 build as
the UXC test: efi/system only, preserving GPT and the signed vendor boot chain.
Flash log: flash-uxd.log (FLASH_UXD_RC=0).

Runtime evidence (board-result.txt, pw-dump.json)
-------------------------------------------------
- Boot ID cc0f54db-2b5b-4c97-bc8e-34ebdfb74840; kernel #17quecpih1.
- I2C: 0-0041 is lt9611uxd and bound to lontium_lt9611uxd; 0-002b UXC is not
  bound. dmesg reports UXD `HDMI connected`; card0-HDMI-A-1 connected,
  card0-DP-1 disconnected.
- `hdmi_codec_alias` is loaded but does not need to touch UXD: UXD's hdmi-codec
  naturally resolves to the `lt9611_uxd_codec` DAI link node. No DRM-core or
  UXD/UXC driver source was patched for this external module path.
- `/proc/asound/cards`: `0 [QuectelPiH1] qcm6490 - Quectel-Pi-H1`; aplay lists
  MultiMedia1/3/5 playback. `/sys/kernel/debug/devices_deferred` has only the
  known wifi ath11k rproc line (no sound/codec dai defer).
- Jacks: HDMI Jack=on, DP0 Jack=off. UCM HiFi exposes HDMI, DisplayPort,
  Headphones, Headset Mic, Mic and Line Out.
- PipeWire (fresh rootfs gnome-initial-setup session): Built-in Audio with
  Headphones, DisplayPort and HDMI sinks, DMIC and Headset Mic sources; no
  Dummy Output. Route availability from pw-dump: HDMI=yes, DisplayPort=no,
  Headphones=no, Line Out=unknown, Mic=unknown, Headset Mic=no.
- `speaker-test -D hw:0,2 -c2 -t sine -l1` and `arecord -D hw:0,1
  -f S16_LE -r 48000 -c2 -d 2` both exit 0; no new q6apm error during the
  test (boot-time known `CMD timeout for [1001021]` remains).

Limits / not verified
---------------------
No guest account `p` exists in the fresh rootfs; PipeWire was checked through
the initial-setup session. GNOME Sound UI hiding of unplugged but enumerated
DisplayPort sink nodes was not visually verified. Acoustic/audible output and
DP video/audio hotplug were not verified. UXC hardware was separately tested
with the same image (`log/2026-12-21-uxc-flash/ALIAS-KMOD-RESULT.txt`).
