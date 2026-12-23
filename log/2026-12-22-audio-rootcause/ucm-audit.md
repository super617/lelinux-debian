# UCM + WirePlumber audit (2026-12-22)

Scope: uncommitted files under `boards/quectel-pi-h1/rootfs/etc/wireplumber/`,
`boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf`,
and vendor-deb packaging in `tools/build-vendor-debs.sh` / `board.env`.
No adb, no build. Verified against WirePlumber 0.5.12 source in `/tmp/wp-src`
and PipeWire 1.6.9 source in `/tmp/pw-src`.

## Verdict

One concrete latent bug found and fixed in an owned file: the Lua policy
component used a relative name, but WP 0.5 only searches data directories
(`$XDG_DATA_HOME`, `$XDG_DATA_DIRS`, `$datadir`) under `wireplumber/scripts`,
not `/etc/wireplumber/scripts`. With the relative name, the component would
fail with `Could not locate script 'quectel-profile.lua'` and the profile
override hook would never load.

Fix applied (`60-quectel-profile.conf`):
```
name = "/etc/wireplumber/scripts/quectel-profile.lua", type = script/lua
```
Evidence: `/tmp/wp-src/modules/module-lua-scripting/module.c:131-142`
(`find_script` accepts an absolute path when it exists), `lib/wp/base-dirs.h:54-63`
(`WP_BASE_DIRS_DATA` excludes `$sysconfdir`). No other owned-file edit needed.

## Checks and results

### UCM `HiFi.conf`
- `git diff` shows exactly two deletions from HEAD: `cset "name='RX_MACRO RX1 MUX' ZERO"`
  in Headphones EnableSequence and `PlaybackMixerElem "HP"`.
- Conflicting-line check: included `/codecs/qcom-lpass/rx-macro/HeadphoneEnableSeq.conf`
  sets `RX_MACRO RX1 MUX AIF1_PB`; no remaining local write to that control.
- All 8 HiFi include targets exist in the built rootfs under
  `/usr/share/alsa/ucm2/codecs/...` (wcd937x + qcom-lpass rx/tx/va macro).
- Mixer control existence: live-state control list has no `HP` control; only
  `HPHL/HPHR Volume` and switches. Removing `PlaybackMixerElem "HP"` is correct
  and preserves software-volume fallback. `CaptureMixerElem "ADC2"` remains in
  Headset Mic; not changed under this task.
- UCM file structure (SectionVerb / SectionDevice / Include.File / Sequence
  brackets) is intact; no parse tool was available for a full alsaucm parse
  without a card (host `alsaucm` present but no target card).

### WirePlumber config/Lua API (WP 0.5.12)
- `50-quectel-acp.conf`:
  - `monitor.alsa.rules` rule 1 matches `device.name = "alsa_card.platform-sound"`.
    live-state confirms sound card device naming pattern; `prepareDevice` applies
    `monitor.alsa.rules` before overriding factory to `api.alsa.acp.device`
    (`src/scripts/monitors/alsa.lua:prepareDevice`), so `api.acp.auto-profile=false`
    and `api.acp.auto-port=true` are applied before ACP probe/creation.
  - Node rules use supported `~regex` values (`src/pipewire/conf.c` match rules)
    and match exact observed names `alsa_output.platform-sound.HiFi__Headphones__sink`
    and `alsa_output.platform-sound.HiFi__Line_Out__sink` from `live-state.txt`.
    `priority.driver`/`priority.session` are applied after default priority
    computation in `alsa.lua:createNode`.
  - `api.acp.auto-profile=false` and `auto-port=true` are documented WP props
    (`docs/rst/daemon/configuration/alsa.rst`).
- `60-quectel-profile.conf` load order: `wireplumber.conf.d` fragments are
  sorted alphabetically per directory (`lib/wp/base-dirs.c`), so 50 then 60.
  `wireplumber.components` is a JSON array and merges by append; profiles `main`
  object recursively merges (`lib/wp/json-utils.c`). The custom component feature
  is added to `main` without replacing base config. `script/lua` automatically
  gets `requires = [support.lua-scripting]` from `wireplumber.components.rules`.
- `quectel-profile.lua`:
  - `SimpleEventHook`, `EventInterest`, `Constraint`, `event:get_subject()`,
    `event:get_source()`, `source:call("push-event", ...)`, `event:set_data()`,
    `cutils.parseParam`, `device:iterate_params`, `Log.open_topic` all exist in
    0.5.12 and mirror `src/scripts/device/select-profile.lua` /
    `apply-profile.lua`.
  - Hook ordering `after = {"device/find-best-profile"}`, `before =
    {"device/apply-profile"}` matches hook names in `wireplumber.conf`; apply
    profile's `selected-profile` is read from event data, so override wins.
  - Profile name matching `"Headphones"` / `"Line Out"` matches observed
    `EnumProfile` names:
    `HiFi (DisplayPort, HDMI, Headphones, Headset Mic, Mic)` and
    `HiFi (DisplayPort, HDMI, Headset Mic, Line Out, Mic)` (`live-state.txt`).
  - Route availability name `[Out] Headphones` matches observed `EnumRoute`.
  - Lua syntax was previously checked via `luaL_loadfilex` (`LUA_SYNTAX_OK`);
    no luac binary on host. After the path-only config edit no Lua changed.

### Packaging (`tools/build-vendor-debs.sh`, `board.env`)
- Script copies `boards/<board>/rootfs/.` verbatim to `$STAGE/` with `cp -a`,
  normalises `chmod -R go-w`, builds root-owned deb, and `repo_put`s it into
  `out/<board>/local-repo/` (`tools/build-vendor-debs.sh:41-75`).
  Therefore `etc/wireplumber/wireplumber.conf.d/{50,60}*.conf`,
  `etc/wireplumber/scripts/quectel-profile.lua`, and the UCM override
  `usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf` all enter the
  vendor deb and are installed by the recipe's `aptlocalrepo`.
- `board.env` working tree already bumps `VENDOR_VER=16` -> `17`, so the vendor
  deb version will advance and `repo_put` removes the older deb of the same
  name. No additional bump needed.
- Current `out/quectel-pi-h1/local-repo/` still has only the stale
  `quectel-pi-h1-vendor_15+..._arm64.deb`; the installed rootfs under
  `out/quectel-pi-h1/flash/rootfs/` also has no `/etc/wireplumber` yet. A lead
  rebuild (`tools/build-vendor-debs.sh quectel-pi-h1` then rootfs image) is
  required for these files to reach the image.

## Remaining board-only verification
1. Rebuild vendor deb + rootfs, check `dpkg-deb -c` includes the three owned
   files and UCM override, and `dpkg -l quectel-pi-h1-vendor` shows version 17+.
2. On booted board with WirePlumber 0.5.12: confirm journal has no
   `Could not locate script` and hook logs `Selecting profile ...`, and confirm
   no `Path HP is not a volume or mute control` remains.
3. Toggle Headphone Jack on/off; verify profile switches between
   `HiFi (... Headphones ...)` and `HiFi (... Line Out ...)`, corresponding sink
   is default over HDMI/DP, and GNOME shows expected profile.
4. Verify Line Out sink appears/plays when jack off and Headphones stereo works
   when jack on; confirm whether any `Path ADC2 is not a volume or mute control`
   appears (existing `CaptureMixerElem "ADC2"` was left unchanged).
