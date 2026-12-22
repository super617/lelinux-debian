# DP/HDMI audio recovery: review contract

Goal: first restore normal WCD9370 output and DMIC without Dummy Output, then
show HDMI/DP desktop outputs according to HPD without regressing existing audio.
HDMI must adapt to both LT9611UXD and LT9611UXC carriers, and to panel-owned
DSI without suppressing WCD or DMIC. Only after that, test DP video/audio with
an appropriate USB-C DP sink.

Target: adb serial 44afa12f only. Never touch ebaf82c6. Preserve all existing
uncommitted changes and experiments; no git checkout, resets, deletions, or
unrelated edits. Existing board UCM differs from the SDK and is an experiment.

The leader prematurely prepared topology/UCM fallback changes and patch 0011,
and ran one image build; that build did not include untracked patches 0008-0010.
The generated image is a candidate, not approved for flashing. The current
source tree again includes those patches, so an unrestricted rebuild would not
reproduce the candidate. Do not build or flash until the lead approves a
reproducible isolation method and the reviewed design.

## Gate 1: independent review, no modifications

1. Review UCM/topology and PipeWire behavior, evidence and regressions, including
   whether jack availability actually hides desktop sinks and whether fallback
   can cause sound leakage or break concurrent playback.
2. Review patch 0011 and LT9611UXD HPD, jack lifetime, initial state, audio-only
   mode and scope to this board; inspect the real kernel code, not old notes.
3. Review reproducibility and the safe next board-debug A/B, including package
   version collisions, current UCM backup/restore and no changes to other board.

Every finding must cite exact files/lines and distinguish source inference from
measured results. No worker may edit files, alter target state, reload services,
install packages, rebuild, reboot or flash at this gate. Independent read-only
adb calls must be explicitly limited to serial 44afa12f.

## Gate 2: baseline-only board A/B approved by leader

On 44afa12f only, back up the active UCM and board/package state on host and
board; verify backup checksums. Temporarily install the exact committed HEAD UCM
without display sections, restart only user p's WirePlumber, and capture the
result. Do not change the topology or kernel. If no improvement, restore the
exact backup and restart WirePlumber. If successful, retain the temporary UCM,
report that it is nonpersistent, and measure playback/capture without asserting
physical audibility or acoustic response without evidence. Record raw results
in this directory. Do not modify SDK source, install packages, reboot or flash.

The display candidate is rejected pending a revised design: profile activation
can enable both display paths regardless of jack state, fallback may leak audio,
HDMI's placeholder exposes unsafe firmware sysfs, default ELD is not real sink
EDID, and patch 0011 is not board scoped. Jack availability does not itself
prove desktop node removal. Do not run the candidate image.

The lead assigns disjoint file ownership and objective tests after reviewing the
findings. Use project skills, exact edit tool only for existing files; English
and at most two lines of new comments. Archive affected files first. Any board
resources must be installed by deb packaging; debug experiments must be
reversible and never be represented as the final image. Do not claim hardware
success without measured plug/unplug and headphone/DMIC regression evidence.

## HDMI adaptive review gate

Review UXD, UXC and panel-owned DSI separately. The existing HDMI DAI references
only UXD, so card binding on UXC/panel must not be assumed. Identify actual codec
registration, HPD/ELD and arbitration behavior on both chips before approving
any implementation; test each carrier when available. Never use the 1.7 board
without explicit user authorization. Do not claim cross-chip support from a
single-board result.

## Acceptance

- No display connected: the WCD playback path and DMIC remain visible and work;
  no Dummy Output; DP/HDMI absent from the desktop output selection.
- With each capable sink connected: its corresponding control and desktop output
  track connect/disconnect; verify audio/video separately, not just enumeration.
- Retest headphones and DMIC, including on unplug, and check PCM/graph errors.
- Record all commands, outputs and the exact image/package identity under this
  log directory. Explicitly mark unavailable hardware tests as unverified.
