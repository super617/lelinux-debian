# HDMI audio stable endpoint: first PoC contract

Scope: test only whether a stable, disconnected HDMI codec endpoint can coexist
with the WCD/DMIC sound card. This is NOT the UXC/UXD integration or release.
The later provider API, HPD/ELD, DRM helper changes, GNOME visibility, and DP
are separate gates; do not invent or claim them here.

Inputs: log/2026-12-21-dp-hdmi-audio/{PLAN.md,REVIEW.txt,
HDMI-ADAPTIVE-DESIGN.md}; skills/surgical-edits, known-issues, kernel-build,
audio-wcd9370. Preserve all pre-existing dirty/untracked changes and patches.
Do not touch the legacy 1.7 repository or either board. Do not flash, reboot,
install packages, replace files in rootfs, or modify userspace UCM/topology.

One board-owned kernel source is permitted as a new file under
boards/quectel-pi-h1/kernel/drivers/hdmi-audio-proxy/ and a new standalone
board patch under a separate experimental patch directory, not the normal
patch directory. The worker must propose exact files before editing. A temporary
build tree may be used only in a fresh separate directory under /tmp and must
not change source/out, local repo, active board.env, stamps or existing debs.
The standard board build process must not be invoked while 0008-0010 and 0011
are present. No global names or singletons across arbitrary nodes.

PoC endpoint requirements:
- A platform driver binds a stable OF node and registers an hdmi-codec child;
  component identity must resolve via its parent's OF node. No fake bridge,
  EDID/ELD, HPD, firmware sysfs, or placeholder physical LT9611.
- No provider: hook_plugged_cb may report false; startup/get_eld/prepare
  fail cleanly with a documented negative errno; shutdown is harmless. No
  hardcoded connected state or fake capabilities. No debug knobs.
- Resource lifetime must be safe across platform registration failure, unbind,
  component removal and callbacks. Check hdmi-codec registration requirements.
- Do not wire it into the production sound card yet. ASoC card PCM, ACP probe
  and Dummy Output behavior remain untested until a separately reviewed gate.

Verification: review exact diff; use pinned kernel source and correct toolchain
for a compile-only test in an isolated tree, verify no other files changed; at
minimum compile the module, inspect symbols and describe results. No claims of
runtime success. If isolation or build API cannot be proven safe, stop with a
specific blocker and do not modify the main tree. Provide rollback steps and
raw command outputs under the log directory.
