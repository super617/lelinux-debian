# PipeWire / WirePlumber / UCM analysis (2026-12-22)

Sources inspected:
- PipeWire 1.6.9: `/tmp/pw-src/spa/plugins/alsa/acp/{acp.c,alsa-ucm.c}`,
  `spa/plugins/alsa/alsa-acp-device.c`, `alsa-pcm.c`
- WirePlumber 0.5.12: `/tmp/wp-src/src/scripts/device/{select-profile.lua,
  find-best-profile.lua,apply-profile.lua,state-profile.lua}`,
  `alsa.lua` from `out/quectel-pi-h1/flash/rootfs/usr/share/wireplumber/scripts/monitors/alsa.lua`
- Board UCM: `boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/.../HiFi.conf`
- Live snapshots: `live-state.txt` (captured board, before final clean restart)

## 1. Why setting api.acp.auto-profile/auto-port=true causes inconsistent state

`alsa.lua:31-35` deliberately sets:
```
api.alsa.use-acp = true
api.acp.auto-profile = false
api.acp.auto-port = false
api.alsa.split-enable = true
```
Profile selection is owned by WirePlumber:
- `select-profile.lua` triggers `select-profile` on device-added and on
  `device-params-changed EnumProfile`.
- `find-best-profile.lua:36-77` picks the highest-priority profile whose
  `EnumProfile.available != "no"`.
- `apply-profile.lua:34-48` compares against current Profile and calls
  `device:set_param("Profile", ...)`, syncing before advancing.

Routes/ports are owned by `select-routes.lua` and `find-best-routes.lua`.

ACP also has its own auto path:
- `acp.c:942-990` `report_jack_state()` recalculates all profile
  availabilities and emits `profile_available`.
- `alsa-acp-device.c:962-993` `card_profile_available()` calls
  `acp_card_set_profile(card, best)` when `api.acp.auto-profile` is true.
- `acp.c:1720-1727` `device_enable()` auto-selects best port only when
  `api.acp.auto-port` is true; without it `dev->active_port = NULL`, so
  `setup_mixer()` never calls `pa_alsa_ucm_set_port()` and the UCM device
  EnableSequence (e.g. Headphones path) is not executed before
  `profile_changed` creates nodes.

Consequence observed: with both properties true, ACP can switch profile from
its own jack-availability callback while WirePlumber is also applying a
profile/route. Live snapshot showed Profile index 2 (Line Out) while `Route`
param still contained profile 1 routes and the only analog sink node was the
stale Headphones sink (`card.profile.device=5`). This is the mixed
Profile/UCM state behind "headphones no sound, Line Out also gone".

Minimal correct properties:
- `api.acp.auto-profile = false` (leave WirePlumber in charge)
- `api.acp.auto-port = true` is still needed as a workaround for the
  node-creation-before-UCM-device-enable race that produced the original
  `spa.alsa: playback open failed: Invalid argument` on profile switch.

## 2. Why WirePlumber picks Headphones profile and hides Line Out even when
   Headphone Jack is off

`alsa-ucm.c:2300-2350` builds profiles from maximal subsets of non-conflicting
UCM devices (`iterate_maximal_device_subsets`). Headphones and Line Out have
`ConflictingDevice` (and share `PlaybackPCM hw:${CardId},2`), so they produce
two profiles. Both profiles also contain HDMI and DisplayPort mappings.

`acp.c:905-935` calculates profile availability from all ports in the profile:
a profile is only `NO` when **all** output ports are unavailable (or all input
ports for capture). Because both analog profiles also contain HDMI, and HDMI
Jack is currently on, **both** profiles stay `available=yes`.
`find-best-profile.lua` then always picks the higher-priority Headphones
profile (profile1 priority 8600 > profile2 8500), even when
`[Out] Headphones available=no`; Line Out exists only in profile2, so its sink
is never created. WirePlumber route selection then falls back to HDMI, which
is why default sink became HDMI and analog output appeared dead.

This is a UCM / profile-organization issue, not a GNOME Settings bug. Possible
fixes to evaluate (one at a time):
1. Keep HDMI/DP in a separate UCM use case (verb) so the analog profiles'
   availability follows Headphone Jack / Line Out, then let WirePlumber choose
   analog profile automatically.
2. Or add a small WirePlumber hook that overrides `selected-profile` for
   `alsa_card.platform-sound` based on `[Out] Headphones available`
   (`yes` -> Headphones profile, `no` -> Line Out profile), while keeping
   HDMI/DP in both profiles.
Do not set both `api.acp.auto-profile=true` and rely on ACP's internal profile
switch again.

## 3. Other UCM/config defects

- `HiFi.conf:84` Headphones local EnableSequence sets
  `RX_MACRO RX1 MUX = ZERO`, while the included rx-macro HeadphoneEnableSeq
  sets `RX_MACRO RX1 MUX = AIF1_PB`. Result depends on include ordering; live
  state ended at AIF1_PB. Remove the redundant local clear and let one
  sequence own this control.
- `PlaybackMixerElem "HP"` is accepted by UCM but `spa.alsa` logs
  `Path HP is not a volume or mute control`. The codec exposes `HPHL`/`HPHR`
  mixer elements; use a valid element or drop `PlaybackMixerElem` and rely on
  software volume.
- `api.alsa.split-enable=true` (`alsa.lua:35`) is WirePlumber's default; it
  creates hidden split PCM nodes when UCM exposes split devices. It was not
  the primary failure here, but should be re-checked after profile selection
  is fixed.
