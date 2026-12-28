---
name: audio-wcd9370
description: >-
  QCS6490 Debian audio bring-up on Quectel Pi H1 with WCD9370 SoundWire,
  AW8010 line-out PA and ALSA UCM/q6apm topology. Use when there is no sound,
  "No UCM verb is valid", "Failed to get the verb HiFi", Dummy Output, no
  soundcard, missing microphone/DMIC capture, speaker/line-out noise or
  stutter, GNOME/PipeWire missing the audio card, or after a kernel rebuild
  when repackaging rootfs modules. Not for generic builds/flashing or
  unverified jack/HDMI/DP work.
---

# audio-wcd9370: WCD9370 headset + AW8010 line out on QCS6490 Debian

Scope: the verified in-tree audio path on Quectel Pi H1 (QCS6490, QLI 2.1 /
kernel `7.2.0-qcom-next-20260826`): WCD9370 on SoundWire RX/TX, in-tree
`snd-sc8280xp` + `q6apm` card, board ALSA UCM, and the AW8010 line-out PA.
The headset, headset mic, stereo line out and on-board DMIC
(`LPI_DMIC1`) are verified on hardware (2026-12-18, commits `dc1bae0`,
`e147e9c`, `fa50c54`); everything in §7 is explicitly unverified.
Update 2026-12-28: headset-mic capture was measured broken on board 44afa12f
(`hw:0,3` all-zero/DC), then fixed with caveats by the DTS MBHC threshold
change (`qcom,mbhc-headphone-vthreshold-microvolt=<2000000>`) plus the
`atci_media` jack check (`hp || mic`): baseline capture rms~180-245 zc~49k,
1 kHz probe mid amp~200, `AT+HEADSET_START` PASS, user audibly confirmed.
The 4-pole headset is reported as HEADPHONE (`Headphone Jack=on,
Mic Jack=off`), which is expected; headset buttons, 3-pole and Line Out/HDMI
edge cases are not verified. See known-issues I8 and
`log/2026-12-28-mic-compare/e2e/VERIFICATION.txt`. The 2026-12-18 verification
stands for the other paths (including DMIC).

Board wiring, GPIOs and part numbers live in
[`boards/quectel-pi-h1/README.md`](../../boards/quectel-pi-h1/README.md).

---

## 1. Decide the path before editing

Use the **in-tree ASoC + q6apm + board UCM** path:

- kernel modules: `snd-soc-sc8280xp`, `snd-soc-wcd937x`, `snd-soc-wcd937x-sdw`,
  `q6apm`, `q6apm-dai`, `q6apm-lpass-dais`, `q6prm`, `lpass-rx-macro`,
  `lpass-tx-macro`, `simple-audio-amplifier`.
- userspace: stock PipeWire 1.6.9 + WirePlumber + `alsa-ucm-conf`, plus a board
  UCM installed by the vendor deb.
- **Do not** port the 1.7 PAL/AGM/qcom-pw-pal-plugin stack or its
  `backend_conf`/mixer XML. The QLI 2.1 `audioreach-pal-dkms` package blacklists
  the in-tree `q6apm` modules; current rootfs uses plain PipeWire.

Check the live state first (run on the target via
`adb -s "$ADB_SERIAL" shell '...'` or the serial console; set the serial once
from `adb devices`):

```bash
: "${ADB_SERIAL:?Set ADB_SERIAL to the board serial from adb devices}"
adb -s "$ADB_SERIAL" shell 'cat /proc/asound/cards'
# expect: 0 [QuectelPiH1] qcm6490 - Quectel-Pi-H1
adb -s "$ADB_SERIAL" shell 'cat /sys/kernel/debug/devices_deferred'
# expected: only wifi rproc
adb -s "$ADB_SERIAL" shell 'dmesg | grep -E "wcd937x|q6apm|qcom-apm|Headset Jack|soundwire"'
```

If `/proc/asound/cards` is empty and `devices_deferred` shows
`wcd937x_codec ... waiting for SoundWire` or a missing `sound` card, the DTS
part (§2) is missing. If the card exists but WirePlumber only has Dummy Output,
the UCM part (§4) or topology alias (§5) is missing.

Expected working boot lines (present in the verified boot captures,
[`t1-SUMMARY.txt`](../../log/2026-12-18-audio-wcd9370/board/t1-SUMMARY.txt) and
[`dmesg-full.txt`](../../log/2026-12-18-audio-wcd9370/board/dmesg-full.txt)):

```
wcd937x_codec audio-codec-0: bound sdw:2:0:0217:010a:00:4 (ops wcd_sdw_component_ops [snd_soc_wcd_common])
wcd937x_codec audio-codec-0: bound sdw:3:0:0217:010a:00:3 (ops wcd_sdw_component_ops [snd_soc_wcd_common])
input: Quectel-Pi-H1 Headset Jack as /devices/platform/sound/sound/card0/input5
```

Known harmless boot noise in the working state: `missing
qcom,mbhc-buttons-vthreshold-microvolt entry`, SoundWire `din-ports`/
`dout-ports ... mismatch with controller`, and one boot-only
`qcom-apm gprsvc:service:2:1: CMD timeout for [1001021] opcode`. There must be
no q6apm graph error during playback/capture.

---

## 2. Board DTS — WCD9370 + AW8010

Edit only `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts` (use `edit`,
never bulk scripts; see [surgical-edits](../surgical-edits/SKILL.md)).
Source of truth for the landed version is commits `dc1bae0` (WCD9370 +
AW8010) and `fa50c54` (on-board DMIC); verify names with
`git show dc1bae0 fa50c54 -- boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`.
The working tree has later uncommitted experiments.

Required pieces, as landed in `dc1bae0` and `fa50c54`:

1. **Codec 3V3 enable is a fixed regulator** `codec_3v3_vreg: regulator-codec-3v3`
   on tlmm 68 (`gpios = <&tlmm 68 GPIO_ACTIVE_HIGH>`, `enable-active-high`,
   `regulator-always-on`, `regulator-boot-on`). Upstream `wcd937x` has no
   power-gpios property.
2. **`wcd9370: audio-codec-0` codec node**: `compatible = "qcom,wcd9370-codec"`, pinctrl
   `wcd_default` + `us_euro_hs_sel`, `reset-gpios = <&tlmm 83 GPIO_ACTIVE_LOW>`,
   `us-euro-gpios = <&tlmm 8 GPIO_ACTIVE_HIGH>`, supplies
   `vdd-buck-supply = <&vreg_l17b_1p7>`,
   `vdd-rxtx/vdd-px = <&vreg_l18b_1p8>`,
   `vdd-mic-bias-supply = <&vreg_bob_3p296>`,
   `qcom,micbias1-microvolt`..`qcom,micbias4-microvolt = <1800000>`,
   `qcom,rx-device = <&wcd937x_rx>`, `qcom,tx-device = <&wcd937x_tx>`,
   `#sound-dai-cells = <1>`.
3. **SoundWire**: `&swr0` `status = "okay"` with `wcd937x_rx: codec@0,4`
   (`compatible = "sdw20217010a00"`, `reg = <0 4>`,
   `qcom,rx-port-mapping = <1 2 3 4 5>`,
   `qcom,rx-channel-mapping = /bits/ 8 <1 2 1 1 2 1 1 2>`); `&swr1`
   `status = "okay"` with `wcd937x_tx: codec@0,3`
   (`qcom,tx-port-mapping = <1 1 2 3>`,
   `qcom,tx-channel-mapping = /bits/ 8 <1 2 1 1 2 3 3 4 1 2 3 4>`);
   `&swr2` disabled; `&lpass_rx_macro` and `&lpass_tx_macro` okay;
   `&lpass_wsa_macro` disabled.
4. **Line-out `sinterval` override**: in `&swr0`
   `qcom,ports-sinterval-low = /bits/ 8 <0x03 0x3f 0x1f 0x07 0x03>;`
   changes port 4 LO from kodiak's `0x03` to `0x07`. Deleting the property is
   the rollback to the default, not a measured independent cause: the measured
   variant combines this DTS change with stereo UCM routing (§4); the two
   changes were not A/B isolated.
5. **AW8010 PA as a DAPM aux device**: `aw8010: audio-amplifier` node
   `compatible = "simple-audio-amplifier"`, `pinctrl-0 = <&aw8010_default>`,
   `enable-gpios = <&tlmm 142 GPIO_ACTIVE_HIGH>`,
   `sound-name-prefix = "Line Out PA"`. `aw8010_default` parks gpio142
   `output-low` + `bias-pull-down`; do **not** add an always-on gpio-hog.
   Measured state: gpio142 is high while the Line Out path is active and low
   in the observed post-detection idle state with Headphones active (see §6);
   that is path-state evidence, not proof the PA switches only for audible
   playback.
6. **`&sound`**: remove inherited `pinctrl-0`/`pinctrl-names`, set
   `compatible = "qcom,qcm6490-idp-sndcard"`, `model = "Quectel-Pi-H1"`,
   `widgets = "Line", "Line Out";`, `aux-devs = <&aw8010>;`, routing:
   `IN1_HPHL`/`HPHL_OUT`, `IN2_HPHR`/`HPHR_OUT`, `IN3_AUX`/`AUX_OUT`,
   `Line Out PA INL`/`AUX`, `Line Out PA INR`/`AUX`,
   `Line Out`/`Line Out PA OUTL`, `Line Out`/`Line Out PA OUTR`,
   `AMIC2`/`MIC BIAS2`, `TX SWR_ADC1`/`ADC2_OUTPUT`, `VA DMIC0`/`vdd-micb`,
   `VA DMIC1`/`vdd-micb`. Delete inherited `wsa-dai-link`, `va-dai-link`,
   `mi2s1-playback-dai-link`, `dp-dai-link`; add:
   - `wcd-playback-dai-link` (`q6apmbedai RX_CODEC_DMA_RX_0`, codec
     `<&wcd9370 0>, <&swr0 0>, <&lpass_rx_macro 0>`, platform `<&q6apm>`);
   - `wcd-capture-dai-link` (`q6apmbedai TX_CODEC_DMA_TX_3`, codec
     `<&wcd9370 1>, <&swr1 0>, <&lpass_tx_macro 0>`, platform `<&q6apm>`);
   - `va-dai-link` (`link-name = "VA Capture"`, codec `<&lpass_va_macro 0>`,
     cpu `<&q6apmbedai VA_CODEC_DMA_TX_0>`, platform `<&q6apm>`).
7. **DMIC**: `&lpass_va_macro` `status = "okay"`, `pinctrl-0 =
   <&lpass_dmic01_clk>, <&lpass_dmic01_data>` for LPI_DMIC1, plus the
   `va-dai-link` / `VA DMIC0`/`VA DMIC1` routing above (`fa50c54`).
   The shipped QCM6490-IDP topology already contains the VA capture graph
   (`VA_CODEC_DMA_TX_0` / MultiMedia2 FE), so no new topology blob is needed.
8. **Pinctrl states**: `aw8010_default` (gpio142 output-low pull-down),
   `wcd_default` (gpio83 gpio, 16 mA, no bias), `us_euro_hs_sel` (gpio8, 2 mA,
   pull-down).

The codec supplies are L17B/L18B/BOB; L17B is shared with the LT9611 rails.
Do not treat AUX/LO as a headphone-only route: AUX_OUT feeds the external PA.
The DMIC design sketch's `vdd-micb-supply` remains unimplemented and is **not
required** for the verified capture: the landed working DTS omits it (DAPM's
`vdd-micb` resolves to the dummy regulator while L17B is held by the
always-on rails). Treat adding a real `vdd-micb-supply` as an optional design
change, not as a prerequisite.

---

## 3. Version bumps (only in the landing commit)

`boards/quectel-pi-h1/board.env` carries the versions landed across
`dc1bae0`, `e147e9c` and `fa50c54`:

- `BOARD_KERNEL_REV=14quecpih1` for the audio DTS in the kernel package.
- `VENDOR_VER=9` for the board UCM/topology vendor deb.

The DMIC measurements were taken on the `13quecpih1` build with the same
DTS/UCM contents; `fa50c54` is the landing commit that bumped the versions to
`14quecpih1` / `9`.

Local iteration does not need version bumps: `build-firmware.sh` stage stamps
hash the inputs and `tools/update-rootfs.sh` reinstalls the local debs.

---

## 4. Board UCM

Two files under
`boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/` (shipped verbatim by the
vendor deb; landed in commits `e147e9c` and `fa50c54`, verify with
`git show e147e9c fa50c54 -- boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/`):

- `conf.d/qcm6490/Quectel-Pi-H1.conf` — `Syntax 4`,
  `SectionUseCase."HiFi" { File "/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf" }`,
  BootSequence volumes (`HPHL Volume 20`, `HPHR Volume 20`, `ADC2 Volume 10`),
  and includes `/lib/card-init.conf`, `/lib/ctl-remap.conf`,
  `/codecs/wcd937x/init.conf`, `/codecs/qcom-lpass/rx-macro/init.conf`.
  The filename must match the card name (`Quectel-Pi-H1`). With the stock
  QCM6490-IDP conf the measured failure was `Failed to get the verb HiFi` /
  `No UCM verb is valid for <<<SplitPCM=1>>>hw:0`, and the installed board UCM
  was verified to expose the devices (see
  [`ucm-temp-journal-audio.txt`](../../log/2026-12-18-audio-wcd9370/board/ucm-temp-journal-audio.txt)
  and [`tA-SUMMARY.txt`](../../log/2026-12-18-audio-wcd9370/board/tA-SUMMARY.txt)).
- `Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf`:
  - `SectionVerb`: set `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia3` and
    `MultiMedia4 Mixer TX_CODEC_DMA_TX_3`; for DMIC also
    `MultiMedia2 Mixer VA_CODEC_DMA_TX_0` (1 on enable, 0 on disable,
    `fa50c54`).
  - `SectionDevice."Headphones"`: include the upstream `wcd937x` and
    `rx-macro` Headphone enable/disable sequences; in EnableSequence also
    clear AUX/LO (`AUX_RDAC Switch 0`, `LO Switch 0`, `RX INT2_1 MIX1 INP0`
    `ZERO`, `RX INT2_2 MUX` `ZERO`, `RX_MACRO RX1 MUX` `ZERO`); values
    `PlaybackPCM "hw:${CardId},2"`, `PlaybackMixerElem "HP"`,
    `JackControl "Headphone Jack"`, `ConflictingDevice ["Line Out"]`.
  - `SectionDevice."Headset Mic"`: include `wcd937x` and `tx-macro` Headphone
    Mic sequences; `CapturePCM "hw:${CardId},3"`, `CaptureMixerElem "ADC2"`,
    `JackControl "Mic Jack"`.
  - `SectionDevice."Mic"` (`fa50c54`): comment `On-board digital microphone
    (LPI_DMIC1)`; includes `/codecs/qcom-lpass/va-macro/DMIC0EnableSeq.conf`,
    `DMIC0DisableSeq.conf`, `DMIC1EnableSeq.conf`, `DMIC1DisableSeq.conf`;
    `CapturePriority 100`, `CapturePCM "hw:${CardId},1"`.
  - `SectionDevice."Line Out"`: stereo end-to-end AUX path (7.2 names):
    Enable `RX_MACRO RX0 MUX=AIF1_PB`, `RX INT2_1 MIX1 INP0=RX0`,
    `RX_MACRO RX1 MUX=AIF1_PB`, `RX INT2_2 MUX=RX1`, `AUX_RDAC Switch=1`,
    `LO Switch=1`, while clearing HPH/HPHR and `RX INT1_1 MIX1 INP0=ZERO`;
    Disable clears the same RX0/RX1/INT2 controls, `AUX_RDAC Switch 0`,
    `LO Switch 0`. Values `PlaybackPCM "hw:${CardId},2"`,
    `ConflictingDevice ["Headphones"]`.

Do not port 1.7's `RX_RX3 Digital Volume`: 7.2 has no such control. Candidate
line-out gain controls are the INT2 `RX_RX2 Digital Volume` / `RX_RX2 Mix
Digital Volume`; gain A/B was not run, so do not document any control as a
verified line-out gain instruction.

---

## 5. Topology alias

`q6apm` loads `qcom/<card driver_name>/<card name>-tplg.bin` (via
`audioreach_tplg_init`). With `model = "Quectel-Pi-H1"` that is
`qcom/qcm6490/Quectel-Pi-H1-tplg.bin`. The stock rootfs only ships
`qcm6490/QCM6490-IDP-tplg.bin`, so ship a board rootfs symlink:

```
boards/quectel-pi-h1/rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin -> QCM6490-IDP-tplg.bin
```

(That is the verified committed state. A standalone custom `.bin`/merged
topology is unverified; see §7.)

---

## 6. Build, repackage, flash, verify

Host iteration is a normal pipeline run; see [build](../build/SKILL.md) and
[vendor-packaging](../vendor-packaging/SKILL.md).

```bash
BOARD=quectel-pi-h1
STAMPS_ONLY=1 ./build-firmware.sh "$BOARD"   # see which stages are stale
./build-firmware.sh "$BOARD"                 # kernel deb -> kmods -> vendor deb -> rootfs -> UKI -> images
```

Trap: after a kernel deb rebuild, `out/$BOARD/rootfs.tar` still contains the
old kernel/modules/DTBs until stage 5 reinstalls the local-repo debs. In the
measured bring-up a stale UKI still carried the old DTB (`model QCM6490-IDP`,
gpio-hog) and the old rootfs tree held the old DTB. Do not copy vmlinuz/DTB into
`out/$BOARD/flash/rootfs`; let stage 5 repack `rootfs.tar` (incremental
`tools/update-rootfs.sh`, or `FORCE_ROOTFS=1` full debos) and stage 6 rebuild
the UKI from the kernel package's DTB. Verify before flashing:

```bash
BOARD=quectel-pi-h1
KVER=7.2.0-qcom-next-20260826
# kernel version published in the local repo
awk '/^Package: linux-image-/{p=1} p&&/^Version:/{print; exit}' "out/$BOARD/local-repo/Packages"
# kernel version recorded as installed in the rootfs tar
tar -xOf "out/$BOARD/rootfs.tar" ./var/lib/dpkg/status |
  awk '/^Package: linux-image-/{p=1} p&&/^Version:/{print; exit}'
# board UCM, topology alias and WCD937x modules present in the rootfs tar
tar -tf "out/$BOARD/rootfs.tar" | grep -E \
  "usr/lib/modules/$KVER/kernel/sound/soc/codecs/snd-soc-wcd937x(-sdw)?\.ko|Quectel-Pi-H1/HiFi\.conf|Quectel-Pi-H1-tplg\.bin"
# DTB hash in rootfs tar vs kernel deb (must match and be non-zero)
DEB=$(ls "out/$BOARD"/local-repo/linux-image-*_arm64.deb)
tar -xOf "out/$BOARD/rootfs.tar" "./usr/lib/linux-image-$KVER/qcom/qcs6490-quectel-pi-h1.dtb" | md5sum
dpkg-deb --fsys-tarfile "$DEB" | tar -xOf - "./usr/lib/linux-image-$KVER/qcom/qcs6490-quectel-pi-h1.dtb" | md5sum
# module hash in rootfs tar (./usr/lib/modules) vs deb (./lib/modules)
for m in snd-soc-wcd937x snd-soc-wcd937x-sdw; do
  rel="kernel/sound/soc/codecs/$m.ko"
  tar -xOf "out/$BOARD/rootfs.tar" "./usr/lib/modules/$KVER/$rel" | md5sum
  dpkg-deb --fsys-tarfile "$DEB" | tar -xOf - "./lib/modules/$KVER/$rel" | md5sum
done
```

Compare the two version strings (they must match) and each DTB/module hash pair.

Flash with [flash](../flash/SKILL.md). Then on the target (`ADB_SERIAL` as
above; run `wpctl` in the logged-in desktop session, not as root):

```bash
: "${ADB_SERIAL:?Set ADB_SERIAL to the board serial from adb devices}"
: "${DESKTOP_USER:?Set DESKTOP_USER to the logged-in desktop user}"

adb -s "$ADB_SERIAL" shell 'cat /proc/asound/cards'
# expect: 0 [QuectelPiH1] qcm6490 - Quectel-Pi-H1
adb -s "$ADB_SERIAL" shell 'alsaucm -c hw:0 dump text' | head -60
# expect devices under HiFi: Headphones, Headset Mic, Mic, Line Out
DESKTOP_UID=$(adb -s "$ADB_SERIAL" shell "id -u $DESKTOP_USER" | tr -d '\r')
adb -s "$ADB_SERIAL" shell "runuser -u $DESKTOP_USER -- env XDG_RUNTIME_DIR=/run/user/$DESKTOP_UID wpctl status"
# expect Built-in Audio [alsa], real sink and source, no "Dummy Output";
# the sink/source names depend on the active profile; PipeWire lists
# "On-board digital microphone (LPI_DMIC1)"

# remaining commands on the target (adb -s "$ADB_SERIAL" shell '...' or console)
printf 'set _verb HiFi\nset _enadev "Line Out"\n' | alsaucm -c hw:0 -b -
rc=$?; echo "SET_ENADEV_RC=$rc"   # expect SET_ENADEV_RC=0
amixer -D hw:0 cget name='AUX_RDAC Switch'
amixer -D hw:0 cget name='RX INT2_1 MIX1 INP0'
amixer -D hw:0 cget name='RX INT2_2 MUX'
timeout 20 speaker-test -D hw:0,2 -c2 -t sine -l1   # exit 0
timeout 10 arecord -D hw:0,3 -f S16_LE -r 48000 -c2 -d 5 /tmp/cap.wav
# mono -c1 fails: "Channels count non available"; use -c2
timeout 10 arecord -D hw:0,1 -f S16_LE -r 48000 -c2 -d 5 /tmp/dmic.wav
# DMIC (PCM1) should record; analyze RMS/peak after dropping the first 0.5 s
grep -E '^ gpio142' /sys/kernel/debug/gpio
```

Measured state, carefully scoped:

- **Jack**: a single boot-time insertion capture reported `Plug type 4` and
  `Headphone Jack` / `Mic Jack` `on`
  ([`t1-idle-diag-later.txt`](../../log/2026-12-18-audio-wcd9370/board/t1-idle-diag-later.txt)).
  A separate 6-action unplug/replug capture on another boot recorded 0/6
  events and no MBHC interrupts
  (`log/2026-12-18-audio-wcd9370/board/jack-SUMMARY.txt`, working log
  currently untracked); repeatable hotplug is **not** verified.
- **Capture**: baseline `s2c` capture was stereo 48 kHz, ch0 RMS 297.381 lsb /
  peak 28450, ch1 0.000 with the headset mic
  ([`s2c-summary.txt`](../../log/2026-12-18-audio-wcd9370/board/s2c-summary.txt)).
- **DMIC** (`fa50c54`): `arecord -D hw:0,1 -f S16_LE -r 48000 -c2` succeeds
  on PCM1 (48 kHz stereo). After dropping the first 0.5 s, silence measured
  RMS 307.7 / 307.7 lsb and peak 3451 / 3462. In the `stim-2` speech clip the
  maximum 0.25 s RMS was ~983 / 977 vs ~180 baseline; 1 of 4 segments was
  clearly audible, showing pickup response. PipeWire lists `On-board digital
  microphone (LPI_DMIC1)`. The repo `HiFi.conf` md5 matched the board
  temporary UCM (`c9ca891...`).
- **gpio142**: `out low` was measured in the idle state after jack detection
  with the Headphones profile active
  ([`t1-SUMMARY.txt`](../../log/2026-12-18-audio-wcd9370/board/t1-SUMMARY.txt));
  it was `out high` while the Line Out path was active and in the old
  always-on-hog image
  ([`lineout-SUMMARY.txt`](../../log/2026-12-18-audio-wcd9370/board/lineout-SUMMARY.txt)).
  This is a path-state observation, not proof the PA only switches for audible
  playback.

### Acceptance criteria

| Check | Expected |
|---|---|
| `/proc/asound/cards` | `0 [QuectelPiH1] qcm6490 - Quectel-Pi-H1` |
| `dmesg` | both `wcd937x_codec ... bound sdw:...:4` and `...:3`; `input: Quectel-Pi-H1 Headset Jack` |
| `wpctl status` (desktop session) | Built-in Audio device, real sink and source depending on selected profile, no Dummy Output; `On-board digital microphone (LPI_DMIC1)` exposed |
| `alsaucm -c hw:0 dump text` | HiFi with Headphones, Headset Mic, Mic, Line Out |
| Line Out route | `alsaucm` rc 0, `AUX_RDAC Switch=on`, `LO Switch=on`, `RX INT2_1 MIX1 INP0=RX0`, `RX INT2_2 MUX=RX1`, `RX_MACRO RX0/RX1 MUX=AIF1_PB` |
| gpio142 | measured `out low` in the observed post-detection idle state with Headphones active; `out high` while the Line Out path is active (not proof of audible-only gating) |
| playback/capture | `speaker-test -D hw:0,2` and `arecord -D hw:0,3 -c2` exit 0, no q6apm graph errors |
| DMIC capture | `arecord -D hw:0,1 -f S16_LE -r 48000 -c2` exits 0; silence RMS ~307.7/307.7, speech 0.25 s max RMS ~983/977 vs ~180 baseline |

---

## 7. Pitfalls and unverified work

1. **`spa.alsa: Failed to get the verb HiFi` / `spa.alsa: No UCM verb is valid
   for <<<SplitPCM=1>>>hw:0`**: measured with the stock QCM6490-IDP UCM, which
   drives WSA/VA controls this card lacks
   ([`ucm-temp-journal-audio.txt`](../../log/2026-12-18-audio-wcd9370/board/ucm-temp-journal-audio.txt)).
   Ship `conf.d/qcm6490/Quectel-Pi-H1.conf` whose filename matches the card
   name and whose DTS `model` is `Quectel-Pi-H1`; the board UCM was verified to
   expose Headphones, Headset Mic and Line Out and remove Dummy Output
   ([`tA-SUMMARY.txt`](../../log/2026-12-18-audio-wcd9370/board/tA-SUMMARY.txt)).
   The board test temporarily replaced the stock conf; do not assume an
   automatic fallback between the two beyond what was measured.
2. **`MultiMedia1 Playback: ASoC: no backend DAIs enabled for MultiMedia1
   Playback, possibly missing ALSA mixer-based routing or UCM profile`**: a
   separate warning from an unused `MultiMedia1` frontend (not wired in this
   card's links/routing); it is not the invalid-UCM-verb error. It appears on
   the same boot line range in
   [`ucm-temp-journal-audio.txt`](../../log/2026-12-18-audio-wcd9370/board/ucm-temp-journal-audio.txt).
3. **No card / PCM opens but no sound**: `q6apm` needs a topology file named
   after the card model; missing `Quectel-Pi-H1-tplg.bin` alias means the
   firmware/topology request fails (§5).
4. **Stale DTB/modules after kernel rebuild**: regressing to the old DTB drops
   the audio nodes (and the gpio-hog returns). Always let stage 5 repack the
   rootfs and stage 6 rebuild the UKI; verify `/proc/device-tree/sound/model`
   is `Quectel-Pi-H1`. Never copy files into `out/$BOARD/flash/rootfs`.
5. **Line-out noise/stutter**: the measured good variant combines the DTS
   port-4 `sinterval 0x07` change and the stereo RX0/RX1 UCM route (§2.4, §4);
   deleting the property only restores kodiak's default, and the two changes
   were not isolated as independent causes. Do not use the always-on gpio-hog:
   it showed `gpio142 out high` in the old image
   ([`lineout-SUMMARY.txt`](../../log/2026-12-18-audio-wcd9370/board/lineout-SUMMARY.txt));
   with the shipped simple-audio-amplifier aux-dev/DAPM configuration,
   gpio142 measured `out low` in the post-detection idle state with Headphones
   active and `out high` while the Line Out path was active. That is
   path-state evidence, not proof it is gated only on audible playback.
6. **Open profile split (measured, not fixed)**: Headphones and Line Out still
   appear as two WirePlumber profiles (`HiFi (Headphones, Headset Mic)` and
   `HiFi (Headset Mic, Line Out)`). One hypothesis, not proven, is that ACP
   splits outputs sharing `PlaybackPCM hw:${CardId},2`. Removing
   `ConflictingDevice` did not merge them. Before jack detection WirePlumber
   may pick the Line Out profile first and keep gpio142 high until it switches
   to Headphones — treat as an open idle-PA risk when no headset is plugged in.
7. **1.7 controls differ**: do not port `RX_RX3 Digital Volume` (absent in
   7.2). Candidate line-out gain controls are the INT2 `RX_RX2 Digital
   Volume` / `RX_RX2 Mix Digital Volume`; gain A/B was not run, so treat all
   line-out gain controls as untested. Do not copy 1.7's `pa-gpios` vendor
   hack or PAL/AGM configuration.
8. **ARECORD mono fails**: `-c1` on `hw:0,3` returns `Channels count non
   available`; use `-c2` (measured).
9. **Tooling**: `pactl` was not present on the tested image; use
   `wpctl status`, `alsaucm`, `amixer`. `pw-dump` can dump device state when
   installed (whether it is present was not checked).

**Explicitly unverified (do not claim or document as working):**

- Jack repeatable hotplug: only one boot-time insertion classification was
  observed (`Plug type 4`/jack controls on); the separate 6-action unplug/replug
  capture recorded 0/6 events and no MBHC interrupts
  (`log/2026-12-18-audio-wcd9370/board/jack-SUMMARY.txt`, working log
  currently untracked).
- `0007-sound-soc-wcd937x-separate-hph-pa-off-from-clsh-collapse.patch`: OCP/
  class-H 5 ms delay; the causal claim is a 1.7 hypothesis with no 7.2 OCP or
  rail-current measurement; untracked/unverified.
- `0008`-`0010` MBHC jack patches (poll fallback, ADC classification before
  report, suspend/shutdown/remove lifecycle): untracked/unverified on hardware.
- HDMI/DP audio, HDMI DAI links, audio-only LT9611 binding, USB-C SBU mux
  changes, and any merged/custom topology `.bin`: unverified.
- Line-out gain A/B (INT2 `RX_RX2` candidates) and clipping: not run.
- Other boards; this skill records Quectel Pi H1 evidence only.
