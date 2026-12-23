# task-ucm-profile (2026-12-22)

Scope: owned UCM/WirePlumber files only. No adb, no build.

## Changed files

- `boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf`
  - Removed `RX_MACRO RX1 MUX=ZERO` from Headphones local `EnableSequence`; the
    included `rx-macro/HeadphoneEnableSeq.conf` owns `RX_MACRO RX1 MUX=AIF1_PB`.
  - Removed invalid `PlaybackMixerElem "HP"`. PipeWire ACP treats it as a
    synthesized mixer path; the codec has no `HP` control (only separate
    `HPHL Volume` / `HPHR Volume`), producing
    `Path HP is not a volume or mute control` and falling back to software
    volume anyway. Removing the dead declaration keeps software volume and
    BootSequence `HPHL/HPHR Volume 20` unchanged.
- `boards/quectel-pi-h1/rootfs/etc/wireplumber/wireplumber.conf.d/50-quectel-acp.conf`
  - Final ACP props: `api.acp.auto-profile=false`, `api.acp.auto-port=true`.
    Auto-profile is off so ACP does not race WirePlumber profile selection;
    auto-port stays on as the workaround for the node-created-before-UCM-enable
    race.
  - Added `monitor.alsa.rules` node priority 2000 for
    `HiFi__Headphones__sink` and `HiFi__Line_Out__sink`, above HDMI (1000) and
    DisplayPort (680), so the selected analog device is the default sink.
- `boards/quectel-pi-h1/rootfs/etc/wireplumber/wireplumber.conf.d/60-quectel-profile.conf`
  - Loads the absolute-path Lua policy component and requires it in `main`.
- `boards/quectel-pi-h1/rootfs/etc/wireplumber/scripts/quectel-profile.lua`
  - Least-invasive alternative to UCM verb split (splitting HDMI/DP into a
    separate verb would change active verb/mixer sequences and remove HDMI/DP
    from analog profiles). Keeps both UCM profiles, but:
    - re-pushes `select-profile` on `EnumRoute` changes (profile availability
      alone stays `yes` because HDMI is always present);
    - after `device/find-best-profile` overrides the selection to Headphones
      when `[Out] Headphones` route is available `yes`, otherwise Line Out.
  - Line Out route selection then follows its own device route (unknown is
    accepted by `find-best-routes`); node priority makes its sink default.

## Checks run

- `spa-json-dump` parse: OK for both `.conf` fragments.
- Lua syntax: `luaL_loadfilex` via `liblua5.3.so.0`: `LUA_SYNTAX_OK`.
- `luac` binary not installed; `git diff` of HiFi.conf shows only the two
  intended deletions (plus no other changes).

## Unverified on board

- Runtime WirePlumber load, jack-on/off profile transitions, default sink
  choice, GNOME profile display, and audio output not tested here (no adb/build).
