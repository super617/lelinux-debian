# Stereo / us-euro + MBHC threshold fix (task #6, 2026-12-23)

Narrow offline task: no adb, no kernel build, no flash. All board facts below
come from the lead's existing measurements and the audio-rootcause log set.

## Root cause evidence

### 1. GPIO8 low: earpieces in series / mono sum

The `us-euro` GPIO (TLMM GPIO8, DTS `us-euro-gpios = <&tlmm 8 GPIO_ACTIVE_HIGH>`)
drives the two SGM3718 crossovers U0702/U0703 on the 3.5 mm jack (schematic
sheet 6, see `vendor-analysis.md` §2). With GPIO8 parked LOW the switches sit
in the US/CTIA position, which on this board puts the earpieces in series
(mono sum): the left PCM channel comes out of both ears and the right channel
is inaudible in both ears. That is the measured "440 Hz left file audible in
both ears, 880 Hz right file silent" symptom.

The driver previously requested `us-euro` with `GPIOD_OUT_LOW` and only toggled
it from `swap_gnd_mic()` on a cross-connection detection, so the stereo path
never got selected at probe.

### 2. GPIO8 high + `hs_thr` 2000 mV: HEADSET at 1787 mV, stereo separated

Setting GPIO8 HIGH moves the crossovers to the EU/OMTP state (independent
HPH_L / HPH_R paths). The 4-pole headset then measures 1787 mV on the MBHC
ADC. With the driver default `cfg->hs_thr = 1700`, that reading falls in the
headphone band and the jack is not classified as HEADSET. Raising the board
headset threshold to 2000 mV classifies the 1787 mV reading as HEADSET
(`Headphone Jack=on`, `Mic Jack=on`), and the stereo board test with a
left-440 Hz / right-1000 Hz signal separated into L440/R1000 on the correct
ears.

`wcd937x_probe()` sets `cfg->hs_thr = 1700` and then calls
`wcd_dt_parse_mbhc_data()`, which overwrites it from
`qcom,mbhc-headset-vthreshold-microvolt` (`microvolt / 1000`). Keeping the
2000 mV board policy in DT leaves the driver default at 1700 for other boards.

## Deliverables

### Patches (`boards/quectel-pi-h1/kernel/patches/`)

- `0018-sound-soc-wcd-mbhc-v2-skip-false-cross-connection-swap.patch`
  Regenerated from `/tmp/wcd-mbhc-v2.c.step1` to the current out source: on
  `mbhc_plug_state` boards ignore the cross-connection result and skip the
  repeated cross-conn check in the correction loop, leaving the ADC-first
  classification path intact (`wcd_mbhc_compute_impedance()` stays in the base
  from 0009). No debug `dev_info` hunks.
- `0020-sound-soc-wcd937x-default-us-euro-high.patch`
  Single-line change in `wcd937x_probe()`:
  `GPIOD_OUT_LOW` -> `GPIOD_OUT_HIGH` for `us-euro-gpios`.
- Existing, unchanged and relied on:
  `0007` (HPH PA / L17B OCP settle), `0008` + `0009` (MBHC poll fallback and
  ADC-first classification), `0010` (MBHC suspend/shutdown lifecycle),
  `0019` (SoundWire channel-map clamp fixing the right-channel loss).

### Board DTS (`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`)

Under the `wcd9370: audio-codec-0` node:

```dts
qcom,mbhc-headset-vthreshold-microvolt = <2000000>;
```

The driver's `out/quectel-pi-h1/kernel/src/.../wcd937x.c` `cfg->hs_thr` was
reverted from 2000 to 1700 so the threshold reaches the codec only through DT.

## Verification (no build / adb / flash)

- `0018` against a temp copy of `/tmp/wcd-mbhc-v2.c.step1`:
  `patch -p1 --dry-run` rc=0; `git apply --check` rc=0; applying it produces a
  file identical (`diff -u` empty) to the current out `wcd-mbhc-v2.c`.
- `0020` against a temp copy of
  `git -C out/quectel-pi-h1/kernel/src show HEAD:sound/soc/codecs/wcd937x.c`:
  `patch -p1 --dry-run` rc=0; `git apply --check` rc=0. Reverse/forward
  round-trip on the current post-0007..0019 out file also rc=0 and matches the
  working tree byte-for-byte.
- `grep` confirms no debug prints in the `0018` patch, `cfg->hs_thr = 1700` in
  the out source, and the DTS node carries the 2000000 property.
- Not verified here (lead owns): kernel module build, boot, board stereo/headset
  retest, and full image rebuild/flash.
