# Chip-independent HDMI audio design (proposal)

Status: design only, 2026-12-21. No part of this design has been implemented or
validated on hardware. The earlier 0011/UCM/topology candidate is not approved.

## Goals and invariants

- One image supports LT9611UXC, LT9611UXD, panel-owned DSI and no bridge.
- WCD9370, AW8010 and DMIC must remain available regardless of bridge probe,
  unbind, failure or HDMI cable state. No Dummy Output regression.
- Only the selected bridge is a provider. HDMI availability follows HPD and
  actual audio capability; no fabricated EDID or ELD.
- Display output is absent from the GNOME output list when disconnected and
  appears when connected. This is a desktop requirement, not a claim that the
  underlying ALSA PCM disappears.
- HDMI cable hotplug changes audio availability, not DSI ownership. The current
  board arbitration chooses the DSI owner at boot/probe; live switching between
  a panel and a bridge is out of scope unless independently designed and tested.

## Reference: 1.7 implementation

Reference tree: /home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01.
Relevant source is the tracked sources/quectel-src/kernel/qcom-6.6 tree. It is
reference material, not a guarantee of tested HDMI audio.

- arch/arm64/boot/dts/qcom/qcs6490-idp-pi.dts:55-57,234-250 has one
  hdmi-audio-codec OF node, one PRIMARY_MI2S_RX DAI link and
  qcom,optional-dai-link. The I2S data line is SD0.
- drivers/gpu/drm/bridge/lontium-lt9611uxc.c:927-1017 and
  lontium-lt9611uxd.c:1209-1256 associate each codec with the same DT anchor.
  UXC assigns of_node before platform_device_add; UXD assigns it after
  registration, leaving a race window. Arbitration normally selects one bridge.
- sound/soc/qcom/common.c:257-364 skips a marked link on codec-parse failure
  and compacts card->num_links. This is a one-time probe decision, not cable
  hotplug: if the card binds before the codec registers, the skipped link does
  not magically reappear. Inspect errors carefully: the 1.7 implementation
  skips every codec-parse error, not just an absent optional provider.
- The full 1.7 userspace path uses PAL/AGM. Its profiles, XML, calibration and
  daemon are not suitable for direct transfer to the 2.1 ASoC/UCM stack.

## 2.1 baseline and problem

Actual pinned build tree is out/quectel-pi-h1/kernel/src, not the unrelated
le2.1/kernel working tree. In 7.2 qcom_snd_parse_of parses every enabled codec
before card registration; missing codec returns -EPROBE_DEFER. The current
uncommitted HDMI link references only the UXD node, so a UXC carrier may lose
the entire sound card. Optional-link skipping alone also cannot repair a late
provider, and removal of a bound component may unbind the whole ASoC card.

The 7.2 UXC uses the DRM HDMI audio helper and real bridge connector ELD. The
current UXD experiment registers its own hdmi-codec and returns a fixed default
ELD; its panel-owned audio-only path exposes an unsafe firmware sysfs handler.
Do not rely on either the fake ELD or the audio-only placeholder.

## Proposed architecture: stable endpoint, selectable provider

A board-level stable HDMI audio endpoint is bound to the sound card. Its DAI
identity does not depend on the I2C node of UXC or UXD. It registers before
sound-card binding and remains registered until card teardown. The selected
bridge supplies HPD, ELD and audio operations through an explicit provider
interface; bridge absence or removal never unregisters the stable component.
This provider interface and integration do not already exist in Linux 7.2 and
must be designed and implemented; it is not simply a DTS edit.

Provider states: WAITING, ABSENT/PANEL, UXC_ACTIVE, UXD_ACTIVE, REMOVING.
Only one provider may attach. The arbiter distinguishes pending discovery from
final absence; it must not treat a transient -EPROBE_DEFER as absence. A later
provider must attach without re-registering or tearing down the WCD card. On
attachment synchronize current HPD and ELD, even if the sink was connected
before provider registration. On detach notify disconnected, stop/reject new
streams, drain callbacks and active operations, clear ELD and release references
before provider memory is freed. Lock ordering, shutdown of active streams,
module lifetime and suspend/resume must be reviewed against actual ASoC/DRM
callbacks before implementation. Never call back while holding a lock that
get_eld or detach must reacquire.

Prefer standard drm_bridge HDMI-audio/connector interfaces where possible. UXC
already uses them; investigate converting UXD to the same model. However the
current DRM helper creates its own hdmi-codec with the bridge device as parent;
there is no existing provider-registration interface. Integration must avoid
duplicate codecs and retain the real connector's reference/lifetime. A board
proxy, DRM helper extension or another maintainable approach must be justified
by a small proof of concept before selecting the exact implementation.

Panel owns DSI: no real LT9611 audio provider and no access to uninitialized
bridge sysfs, I2C, GPIO or IRQ. Keep the stable endpoint disconnected without
pretending a physical codec or audio-capable sink exists. Never fabricate a
valid ELD. Define and measure the no-provider PCM open error contract together
with ACP probe policy; simply returning -ENODEV may reintroduce Dummy Output.

## Desktop policy: separate unresolved gate

JackControl in UCM Value exposes port availability but ACP can still create a
PipeWire sink node, and profile activation can run UCM sequences for unavailable
outputs. Previous WCD fallback mixer proposal may leak display audio into the
local route; it is not approved. First test actual GNOME behavior with correct
jack availability on a controlled candidate. If GNOME does not hide unavailable
outputs, evaluate the smallest maintainable WirePlumber/ACP policy with explicit
node lifecycle, no duplicate nodes, and routing disabled on unplug. Do not
assume a static monitor rule implements dynamic jack-aware node creation.
The same constraint applies to the later DP path, which is a separate provider.

## Staged verification / rollback

0. Preserve dirty worktree, board UCM backups and candidate artifacts; use
   isolated build inputs and distinct package versions. Do not silently apply
   experimental 0008-0010. All persistent files ship as debs via aptlocalrepo.
1. Simulate provider lifecycle first: no provider, delayed attach already
   connected, unplug/replug, detach while idle and while streaming; check one
   sound card remains present and no UAF/deadlock. Verify empty ELD is not
   treated as valid audio and invalid operations return a documented error.
2. On each available hardware variant verify WCD/DMIC/no Dummy before and
   after bridge module probe/removal and system suspend/resume. No actual
   UXC audio, UXD audio or panel+HDMI coexistence is currently verified.
3. On UXC and UXD carriers separately, compare EDID and ALSA ELD; check HDMI
   Jack, connection at boot, hotplug, audio PCM playback and audible sink output.
   Repeat with an audio-capable and a no-audio-SAD display. Panel and no-bridge
   cases must preserve WCD/DMIC without touching nonexistent hardware.
4. Verify GNOME list with and without the cable, and WCD/DMIC during each
   transition; check no route leakage, duplicate sinks or q6apm graph errors.
5. Only after HDMI behavior and local audio regressions pass, investigate DP
   video link training/HPD and then DP audio separately.

Any failed hypothesis is rolled back to its saved state before another change.
Hardware claims require logs plus actual sound/capture measurements. The
currently restored UCM on 44afa12f is a temporary diagnostic override, not the
released package.
