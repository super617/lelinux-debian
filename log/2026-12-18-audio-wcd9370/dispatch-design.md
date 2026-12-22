# Dynamic HDMI/DP audio (task #61) - verified findings, stop-and-report

Read-only. No builds, no board access. Sources read: pipewire **1.6.9**
(`spa/plugins/alsa/acp/*`, fetched tag 1.6.9 to /tmp/pwsrc; board runs
`pipewire 1.6.9-2~bpo13+1`, `wireplumber 0.5.12-1~bpo13+1`,
`alsa-ucm-conf 1.2.16.1-1qli1~bpo13+1`), the 7.2 tree in
`out/quectel-pi-h1/kernel/src`, the installed ucm2 tree in
`out/quectel-pi-h1/flash/rootfs/usr/share/alsa/ucm2`, and the 1.7 vendor tree.

## 1. JackControl placement invalidated the earlier A/B

`JackControl` is a per-device **Value** field. `pa_alsa_ucm_device` reads it
from the UCM device property table (`acp/alsa-ucm.c:118` maps "JackControl",
`ucm_get_jack()` at :2102). A top-level (outside `Value`) key is not a device
property, so no jack object was ever created, the port stayed
`PA_AVAILABLE_UNKNOWN`, and ACP had no reason to treat the display device as
absent. The earlier "JackControl did not fix it" run is therefore not evidence
against the mechanism; it is evidence of a misplaced key.

## 2. `qcom,optional-dai-link` (1.7) is a probe-time codec check, not HPD

`1.7 .../kernel/qcom-6.6/sound/soc/qcom/common.c:258` reads the flag and only
`:283-292` acts on it: if `snd_soc_of_get_dai_link_codecs()` fails (codec
component/DAI not registered at card parse) the link is skipped and
`card->num_links = num_links_valid` (:364) compacts the array. 7.2
(`out/quectel-pi-h1/kernel/src/sound/soc/qcom/common.c`, no such flag) has the
same `snd_soc_of_get_dai_link_codecs()` error path without the skip.

Both display codec components exist while no sink is attached, so the flag
would not skip either link:
- HDMI: `lt9611uxd` registers the hdmi-codec platform device in its I2C probe,
  independent of HPD (`lt9611uxd_audio_init()`).
- DP: `drm_hdmi_audio_helper.c` registers the hdmi-codec pdev from
  `drm_bridge_connector_init()` at mdss_dp probe, independent of sink.

Worth porting only for the "codec driver absent" case (e.g. panel owns DSI and
no audio-only path) so the whole card does not defer forever. It cannot make a
display output appear/disappear.

## 3. What ACP/PipeWire actually do (pipewire 1.6.9)

### 3.0 CORRECTION - init-time probe does open every profile's PCMs

`ucm_probe_profile_set()` (`acp/alsa-ucm.c:2559-2643`, called from
`pa_alsa_ucm_add_profile_set()` :2670) runs once when the card is created. For
**each** profile it sets the verb, then calls `mapping_open_pcm()`
(:2403 -> `pa_alsa_open_by_device_string()` -> `snd_pcm_open`) for every
non-modifier output mapping and, if still supported, every input mapping. A
failed open sets `p->supported = false`, logs `Profile '<name>' mapping '<m>':
output PCM open failed` + `Profile <name> not supported`, and
`pa_alsa_profile_set_drop_unsupported()` (alsa-mixer.c) deletes that profile
(and mappings with `supported == 0`). This is exactly the board log
(`hw:0,4` EINVAL -> profile not supported). The earlier report's
"PCMs are only opened when a node starts" is true for **activation** only; it is
wrong for card init. No PCM is opened at activation, but all are opened at
probe.

Probe applies **only** the verb EnableSequence, never a device EnableSequence
(`ucm_probe_profile_set` does not call `ucm_device_enable()`). Therefore the
route in effect during probe is the verb's route, and any FE left pointing at a
non-working backend fails the probe of every profile that contains it.

Profile subsets are `iterate_maximal_device_subsets()` over the devices; a
`ConflictingDevice` entry only prevents two devices from being co-selected in
one subset - it does **not** remove the subsets that still contain the display
device. With display devices that conflict with nothing, every maximal subset
(HDMI+DP+HP..., DP+LO...) includes them, so every profile is dropped and only
`off` / `pro-audio` survive. That is the measured 0-sink / Dummy state; adding
`ConflictingDevice` cannot rescue it.

- Profiles are built per verb per **maximal device subset**
  (`alsa-ucm.c` ~:2297-2363, name `"<verb> (<devs>)"` when not all devices);
  profile priority = verb + sum of device priorities.
- Profile activation does **not** open any PCM (`acp.c:1431-1505`): it sets the
  verb, then `device_enable()` per mapping (result ignored), which runs the
  UCM device EnableSequence and mixer setup only.
- `emit_node()` (`alsa-acp-device.c:128`) emits a node for **every** device of
  the active profile with no availability test. After probe, the PCM of a live
  device is opened again only when the node starts: `spa_alsa_open()` ->
  `snd_pcm_open()` (`spa/plugins/alsa/alsa-pcm.c:1030`) - that second open is
  where a client `aplay hw:0,N` on an unplugged display fails.
- `JackControl` -> `pa_alsa_ucm_device_update_available()`
  (`alsa-ucm.c:2851-2866`): unplugged jack => device `PA_AVAILABLE_NO` =>
  `pa_device_port_set_available(core_port, NO)`. A device without `JackControl`
  stays `UNKNOWN` forever (never NO).
- Profile availability (`acp.c:860-936`) is NO only when **all** output ports of
  that profile are NO; `UNKNOWN` counts as available.

Consequences:
1. `JackControl` (in `Value`) is the intended lever: it marks the output port
   unavailable so ACP/WP do not route to it and the desktop hides it, exactly
   like an unplugged HDMI port on a laptop. It does *not* remove the PCM node.
2. The load-bearing requirement is that the jack really tracks the sink. That
   is already true for DP on this kernel.
3. A "0 sinks" result is fully explained by the init-time probe (3.0): the
   display FE cannot be opened while the verb leaves it routed to the display
   backend, so every profile containing it is dropped. The fix must make the
   display FE openable at probe time; jack availability alone cannot.

### 3.1 How upstream Radxa makes HDMI/DP probe-safe (verified mechanism)

`/tmp/artopo/qcs6490/QCS6490-Radxa-Dragon-Q6A.m4:60-64` mixes **both** playback
FEs into **both** backends:

```
STREAM_DEVICE_PLAYBACK_MIXER(RX_CODEC_DMA_RX_0, ``RX_CODEC_DMA_RX_0'', ``MultiMedia1'', ``MultiMedia2'')
STREAM_DEVICE_PLAYBACK_MIXER(DISPLAY_PORT_RX_0, ``DISPLAY_PORT_RX_0'', ``MultiMedia1'', ``MultiMedia2'')
```

so the card exposes `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia1/2` *and*
`DISPLAY_PORT_RX_0 Audio Mixer MultiMedia1/2`. The installed UCM
(`Qualcomm/qcs6490/QCS6490-Radxa-Dragon-Q6A/HiFi.conf`) then keeps every FE on
the always-present WCD backend in the verb
(`RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia1 1`, `... MultiMedia2 1`,
`DISPLAY_PORT_RX_0 Audio Mixer MultiMedia2 0`), and only the display
device's EnableSequence flips its own FE to the display backend
(`RX_CODEC ... MultiMedia2 0` + `DISPLAY_PORT_RX_0 ... MultiMedia2 1`), with
`JackControl "DP0 Jack"` in `Value`. Probe therefore opens MultiMedia2 through
the WCD backend while DP is unplugged, all profiles stay supported, and the
display backend is only routed after the jack-gated device is enabled.

That is the mechanism to copy: **every display FE needs a viable fallback
route to an always-present backend, enabled by the verb; the display BE route
stays off until the jack-gated UCM device is enabled.** No dynamic DAI links,
no custom daemon.

## 4. DP jack is HPD-driven in 7.2 (verified in source)

Chain: `msm_dp_display.c:496` `drm_connector_hdmi_audio_plugged_notify()` ->
`drm_hdmi_audio_helper.c:115` -> registered `plugged_cb` ->
`hdmi-codec.c` `plugged_cb()` :954 -> `hdmi_codec_jack_report()` :942 ->
`snd_soc_jack_report(SND_JACK_AVOUT)`. The helper provides
`.hook_plugged_cb`/`.get_eld` (`drm_hdmi_audio_helper.c:136-138`), which is the
precondition for `hdmi_codec_set_jack()` (`hdmi-codec.c:978-995`) to succeed
instead of returning `-ENOTSUPP`. The jack itself (`"DP0 Jack"`,
`SND_JACK_AVOUT`) is created unconditionally per DP BE link at card bind
(`qcom/common.c:397-420`, `sc8280xp.c:157-171`).
Unverified on hardware: that the control flips on a real HPD (only source
proves the wiring).

## 5. HDMI (LT9611UXD / PRIMARY_MI2S_RX) has no jack today

`sc8280xp_snd_init()` only creates DP jacks; a non-DP BE link (our
`hdmi-playback-dai-link`) falls through to `qcom_snd_wcd_jack_setup()`, i.e.
the headset jack. Our UXD codec ops have no `.hook_plugged_cb` and no
`.get_eld`, so `hdmi_codec_set_jack()` returns `-ENOTSUPP` and no jack ever
reports. Upstream's own HDMI-over-MI2S board
(`Qualcomm/qcs6490/QCS6490-Thundercomm-RubikPi3/HiFi.conf:19-24`) likewise has
an `HDMI` device **without** `JackControl` - it is simply always offered.
Minimal standard fix (two upstream-pattern patches, no custom daemon, no
machine-driver redesign): implement `.hook_plugged_cb` + `.get_eld` in the UXD
codec ops and call the plugged callback from its HPD IRQ path (the in-tree
`lontium-lt9611uxc.c:525-535` already does exactly this), and create a
dedicated `"HDMI Jack"` for the `PRIMARY_MI2S_RX` link in
`sc8280xp_snd_init()` instead of reusing the headset jack. Then the HDMI UCM
device can carry `JackControl "HDMI Jack"`.

## 6. Recommended single-variable A/B on 44afa12f (for the lead)

Reference pattern (verified, installed ucm2): Radxa
`Qualcomm/qcs6490/QCS6490-Radxa-Dragon-Q6A/HiFi.conf` - display backend is
pre-disabled in the verb EnableSequence (`... Audio Mixer MultiMedia2 0`), the
display device's EnableSequence switches that same FE to the display BE, and
`JackControl "DP0 Jack"` sits inside `Value`. Nothing is re-probed; the FE PCM
is a permanent node and only the routing changes.

Prerequisites (both mandatory, else Run P1 drops every profile at probe):
1. Static `dp-dai-link` present so `DP0 Jack` exists (dp-design.md).
2. **Topology with a fallback route** (section 3.1): the DP FE must also be
   mixed into `RX_CODEC_DMA_RX_0`, and the DP BE route must be off in the verb.
   Concretely, for a dedicated DP FE (keeps a separate sink; reusing MultiMedia3
   would merge DP into the WCD sink mapping because ACP merges devices that
   share one PlaybackPCM, `ucm_alsa_mapping_get()`):
   - new FE `MultiMedia5` mixed into `DISPLAY_PORT_RX_0` *and*
     `RX_CODEC_DMA_RX_0` (two mixer/route entries in the m4),
   - verb: `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia5 1`,
     `DISPLAY_PORT_RX_0 Audio Mixer MultiMedia5 0`,
   - DP device Enable: `RX_CODEC ... MultiMedia5 0` +
     `DISPLAY_PORT_RX_0 ... MultiMedia5 1`; Disable: the reverse.
   Same shape for HDMI on `MultiMedia1` (`PRIMARY_MI2S_RX` + a
   `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia1` fallback).
   Side effect to accept: forcing playback to an *unplugged* display device now
   plays through the WCD fallback instead of failing (same as Radxa).

Run P0 (control): current UCM, no display devices.
Run P1 (one variable: DP SectionDevice + its fallback route):

```
SectionVerb EnableSequence [ ... existing ... ,
	cset "name='RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia5' 1",
	cset "name='DISPLAY_PORT_RX_0 Audio Mixer MultiMedia5' 0" ]

SectionDevice."DisplayPort" {
	Comment "DisplayPort (USB-C DP alt mode)"
	EnableSequence [
		cset "name='RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia5' 0"
		cset "name='DISPLAY_PORT_RX_0 Audio Mixer MultiMedia5' 1" ]
	DisableSequence [
		cset "name='DISPLAY_PORT_RX_0 Audio Mixer MultiMedia5' 0"
		cset "name='RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia5' 1" ]
	Value {
		PlaybackPriority 100
		PlaybackPCM "hw:${CardId},4"
		JackControl "DP0 Jack"
	}
}
```
(PCM index and mixer names must be read back from the built topology, not
assumed; `hw:0,4` is only the current guess.)

Checks, in this order, all before any conclusion:
0. Probe stage first: `WIREPLUMBER_DEBUG="spa.*:5"` shows
   `Probing profile ...`, no `output PCM open failed`, no
   `Profile ... not supported`, and `pw-cli ls Device` lists HiFi profiles.
1. `alsaucm -c hw:0 dump text` returns no error (UCM parse/verb).
2. `amixer -c0 cget name='DP0 Jack'` with no DP sink, then with the sink.
3. `pactl list sinks short` / `wpctl status` at boot with no display: expect
   Headphones + Line Out + mics and no Dummy; DP *port* must be `unavailable`
   (`pw-cli enum-params <card> EnumRoute` or `pw-dump`).
4. Plug DP: same commands, DP port becomes available; note whether a DP sink
   appears without restarting wireplumber (if not, WP route availability
   handling is the remaining gap - WP 0.5.12 source not read here, unverified).
5. Capture `WIREPLUMBER_DEBUG="spa.*:5"` + `pw-cli ls Device` for the failing
   case so the "0 sinks" cause is identified instead of guessed.

Run H (after P passes): same shape for HDMI, but only after the `"HDMI Jack"`
+ `.hook_plugged_cb` kernel patches; otherwise HDMI can only be static.

## 7. Not recommended now

- Runtime DAI link add/remove on HPD: 7.2 exposes
  `snd_soc_add_pcm_runtime()`/`snd_soc_remove_pcm_runtime()`
  (`soc-core.c:1142-1186`), the old `snd_soc_add_dai_link()` no longer exists.
  It is used by topology at component probe, not by any upstream machine driver
  at HPD time; adding/removing a PCM while ACP holds the card is unproven, and
  ACP builds its profile/PCM table once at card open, so a late PCM would not
  be picked up without a card re-probe. Keep as fallback only, with the jack
  path measured first.
- Porting the 1.7 `qcom,optional-dai-link` as the dynamic mechanism (section 2),
  or any custom daemon / PAL/ACDB stack.
