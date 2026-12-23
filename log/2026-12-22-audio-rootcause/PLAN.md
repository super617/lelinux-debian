# Audio root-cause investigation (2026-12-22)

Scope: Quectel Pi H1 (QCS6490, adb serial ebaf82c6), kernel 7.2.0-qcom-next-20260826
`#19quecpih1`, PipeWire 1.6.9, WirePlumber 0.5.12, WCD9370 + LPASS RX/TX macro.

Lead owns board access, builds and final patches. Workers are read-only analysis:
do not run adb, do not build, do not modify tracked files. Write only your assigned
file under `log/2026-12-22-audio-rootcause/`.

Current measured failure state:
- Headphones: left ear silent, right ear plays left-channel audio (music/pink noise).
- 4-pole OMTP/European headset; MBHC originally found cross connection and set
  `us-euro` GPIO8 high (EU). 4-pole jack still logs `Headphone Jack=off`,
  `Mic Jack=off`; register `0x305b=0x30` has plug bit set.
- After unplug/replug at 16:53, dmesg shows `jack inserted` followed by
  `Impedance detect ramp error, c1=2, x1=0x0`; jack never reports available.
- ACP `[Out] Headphones` and `[In] Headset Mic` are `available: no`; profile is
  `HiFi (DisplayPort, HDMI, Headset Mic, Line Out, Mic)` (index 2). A manual
  `wpctl set-profile 49 1` briefly created Headphones sink but it reverted to
  index 2; default sink stayed HDMI. Both Headphones and Line Out have no sound
  in this state; LO disappeared as a sink while profile 1 was active.
- Local tree has uncommitted experiments; do not trust working tree blindly.
  Base commits: a5413c9 (UCM), 2cf4a51 (rootfs packages), current uncommitted
  WirePlumber config `boards/quectel-pi-h1/rootfs/etc/wireplumber/wireplumber.conf.d/50-quectel-acp.conf`.

Worker outputs:
- `kernel-analysis.md`: WCD937x/LPASS RX/SoundWire/MBHC source analysis, exact
  root causes and minimal patch proposal.
- `pipewire-analysis.md`: PipeWire/WirePlumber/ACP/UCM profile/route/volume
  analysis, exact root causes and minimal config/UCM fix.
- `vendor-analysis.md`: schematic + Android BSP mixer_paths + PM/QLI reference
  comparison, expected mixer/route state and hardware/OMTP findings.

Sources:
- Kernel source: `out/quectel-pi-h1/kernel/src/`
- Kernel patches: `boards/quectel-pi-h1/kernel/patches/0007..0010`
- PipeWire 1.6.9: `/tmp/pw-src/`
- WirePlumber 0.5.12: `/tmp/wp-src/`
- Rootfs UCM base: `out/quectel-pi-h1/flash/rootfs/usr/share/alsa/ucm2/`
- Board UCM overrides: `boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/`
- Board DTS: `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`
- Schematic: `boards/quectel-pi-h1/docs/Quectel-Pi-H1_SCH_V1.3_20251128.pdf`
- Android BSP reference: `/home/igni/Downloads/qpi-h1-android16/device/quectel/quecpi/audio/`
- Prior logs: `log/2026-12-18-audio-wcd9370/`, `log/2026-12-21-lineout-route-fix/`,
  `log/2026-12-22-lineout-ucm/`
