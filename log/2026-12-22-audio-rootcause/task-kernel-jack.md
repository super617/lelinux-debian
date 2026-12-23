# task-kernel-jack deliverable

Patch: `boards/quectel-pi-h1/kernel/patches/0018-sound-soc-wcd-mbhc-v2-skip-false-cross-connection-swap.patch`
Base: `/tmp/wcd-mbhc-v2.c.step1` (post-0009/0010 tree state, no experimental hunks).
Scope: `sound/soc/codecs/wcd-mbhc-v2.c` only; no build, no adb, no debug `dev_info`.

## What the patch does

1. Poll boards (`mbhc_cb->mbhc_plug_state`) classify by ADC first and drop the
   premature `wcd_mbhc_compute_impedance()` call, matching the measured
   `output_mv=1137`, `plug_type=1` (HEADSET) behavior.
2. Cross-connection swap on poll boards now runs only when the ADC classifies
   the plug as `MBHC_PLUG_TYPE_HEADPHONE` (the signature of a real GND/MIC swap:
   mic bias shorted to ground). If cross-conn is then detected, the existing
   `swap_gnd_mic()` callback flips the `us-euro` GPIO once and the ADC is
   re-read, promoting a correctly swapped CTIA headset to HEADSET.
   - This board's 4-pole OMTP headset already reads HEADSET (1137 mV), so the
     cross-conn check is skipped and GPIO8 stays LOW (verified experimental state).
   - A CTIA headset on a board parked on the wrong GPIO side reads HEADPHONE and
     still gets swapped, so swap is not hard-disabled for all poll boards.
3. The 3-second correction loop skips its repeated cross-conn check on poll
   boards (same as the verified experimental branch), preventing a second
   false swap after the ADC-first decision. Non-poll boards keep the original
   ordering and loop logic unchanged.

## Verification (no build, no adb)

Temp tree = `/tmp/verify-0018/sound/soc/codecs/wcd-mbhc-v2.c` (copy of step1):

```
$ patch -p1 --dry-run -d /tmp/verify-0018 < boards/.../patches/0018-sound-soc-wcd-mbhc-v2-skip-false-cross-connection-swap.patch
checking file sound/soc/codecs/wcd-mbhc-v2.c
exit=0

$ (cd /tmp/verify-0018 && git apply --check boards/.../patches/0018-...patch)
exit=0
```

Also applied 0008 -> 0009 -> 0010 -> 0018 to the vanilla tree file; the final
`wcd-mbhc-v2.c` matches the patched scratch file byte-for-byte. Unverified on
hardware by this worker; the lead's existing board test covers the ADC-first
path, while the CTIA swap branch is source-reviewed only.
