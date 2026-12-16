---
name: known-issues
description: >-
  The open defects and design debts of this SDK as of the last audit, each with
  its evidence, impact and the agreed fix direction, plus the order to work them
  in. Read it before starting any SDK change, before trusting a rebuilt deb or
  a "nothing changed" result, and when asked "what is left to do", "known
  issues", "已知问题", "还有什么没做", "继续改造", "TODO", or "why does the board
  run an old kernel/driver". Not a how-to for building (see build) or flashing
  (see flash).
---

# Known issues and design debts

Audit date: 2026-12-16, after the board refactor (commit `f62e6ed`). Evidence
for the build/boot facts lives in `log/2026-12-16-board-refactor/README.txt`.
**When you fix an item: delete its row here, say so in the commit message, and
add any new pitfall to the skill that owns that area.**

## 1. Stale-artifact risks (fix first: they make old output look new)

| ID | Issue | Evidence | Fix direction |
|---|---|---|---|
| S1 | `repo_put` (tools/lib.sh) silently replaces a deb with another one of the **same version** | 17:02 rebuild left `linux-image…-1quecpih1` with different bytes from the flashed one | refuse to overwrite an existing `Package_Version` with different content unless `FORCE=1`; or embed a build counter in the version |
| S2 | The kernel step is skipped when the debs exist; patches/config edits without a `BOARD_KERNEL_REV` bump reuse the old kernel | `build-firmware.sh` step 1 checks file presence only | stamp file with a hash of patches, `KERNEL_FILES`, DTS, fragments and `META_QCOM_TAG`; rebuild (or die "bump BOARD_KERNEL_REV") on mismatch |
| S3 | `config-diff.txt` compares against `out/flash/rootfs/boot/config-$KVER`, a leftover of the old flow | tools/build-kernel-deb.sh:162 | take the QLI config from the QLI linux-image deb (download it), or drop the report when absent, documented |

## 2. Structure / board-agnostic debts

| ID | Issue | Where | Fix direction |
|---|---|---|---|
| B1 | Board names in shared code | `debian/recipes/rootfs.yaml` (`/usr/lib/quectel-pi-h1/gis-session.sh`, first-boot unit), `tools/get-bootaa64.sh` (DEST path) | move board files into `boards/<board>/rootfs/` (vendor deb); give get-bootaa64.sh a `<board>` argument |
| B2 | Board binaries in two places: `boards/<board>/` and `debian/<board>/hw/` (stub, bootaa64.efi) | tools/make-uki.sh, tools/make-flash-image.sh | single `boards/<board>/hw/` (git-ignored binaries) |
| B3 | Container tags bumped by hand; `tools/run-debos.sh` defaults to `debos-trixie:2`, `tools/lib.sh` to `:3` | a Dockerfile fix without a tag bump is silently ignored (hit once) | tag = short hash of the Dockerfile; run-debos.sh sources lib.sh |
| B4 | Legacy tools and outputs still present | `tools/integrate-lt9611.sh`, `tools/yocto-build-driver.sh`; `out/{kernel-build,kernel-deb,kmod,drmmod,drmmod2,offtest,local-repo,flash,rootfs.tar,rootfs-x,*.efi}` | delete or move to `legacy/` with a note; clean `out/` top level |

## 3. Image correctness

| ID | Issue | Evidence | Fix direction |
|---|---|---|---|
| I1 | `/etc/machine-id` is filled in `rootfs.tar`; every board shares one id | `tar xOf rootfs.tar ./etc/machine-id` is 33 bytes | truncate it to empty at the end of the recipe (systemd generates it on first boot) |
| I2 | No default `FW_SRC` for the firehose programmer since outputs moved to `out/<board>/` | builder had to copy `prog_firehose_Qcm6490_ddr.elf` by hand | default FW_SRC from `board.env` (e.g. `boards/<board>/hw/`), clear error otherwise |
| I3 | `tee-supplicant.service` failed on boot | `systemctl --failed` on board 44AFA12F | not investigated |
| I4 | `WARNING kernel/sched/idle.c:269 do_idle` once on CPU5 at ~3.5 s, non-fatal | serial log of board 44AFA12F | compare with the QLI prebuilt kernel; try `cpuidle.off=1` as A/B |
| I5 | LT9611UXC boards get no display: the UXC module is never autoloaded, and when loaded it defers forever (`Waiting for LT9611UXD probe`) | UXC board log 2026-12-16 17:15; `lsmod` has no `lontium_lt9611uxc`, dmesg 0 UXC lines; `modprobe` by hand loads it and defers | see §6 below |
| I6 | adbd starts but no adb device appears on the host | `adb devices` empty while `lsusb` shows no gadget (board 44AFA12F booted fine) | check dwc3/typec role and UDC binding |

## 4. Missing features

| ID | Feature | Notes |
|---|---|---|
| F1 | Stage selection in `build-firmware.sh` (`STAGES=` / `--from N`), e.g. images only, rootfs only | today only `FORCE_KERNEL=1`; every run rebuilds kmods, vendor deb and the whole rootfs |
| F2 | Cached base rootfs (53 min -> ~3 min when only debs change) | researched and feasible: `log/2026-12-16-rootfs-cache/PLAN.md`; parked by the user |
| F3 | Record installed package versions per build in rolling mode | needed to diff two rolling builds |
| F4 | Skip the ~1 GB `linux-image-*-dbg` deb | most of the ~7 min incremental kernel time |

## 5. Not yet verified

| What | Status |
|---|---|
| `DEBIAN_MODE=pinned` build | never run |
| add-board flow with a second board directory | never run |
| Waveshare DSI panel board | flashed twice 2026-12-16; no UART output until the serial cable was reconnected, then boots to `login:`; display not testable (panel flex cable broken) |
| LT9611UXC path | never worked end to end; only the UXD variant (board 44AFA12F) was ever proven |
| Board EBAF82C6 | flashed OK, never powered back after qdl reset (no UART at all) |

## 6. LT9611 adaptive detection is broken on UXC boards

The design (`le2.1/meta-quectel/recipes-quectel/gpu-drm/files/ADAPTATIONS.md`,
sources in the same directory) is one DTB declaring all three display clients and
letting them arbitrate at runtime through the global `struct lcd_panel_info
lcd_info`, whose `detected` byte means:

| Value | Written by | Meaning |
|---|---|---|
| `-1` | default | undecided: the LT9611 probes defer |
| `1` | panel probe, I2C read OK | MIPI panel owns DSI, LT9611 bows out |
| `2` | panel probe, I2C read failed | no panel, mux stays on HDMI, LT9611 may probe |
| `3` | LT9611UXD error path | 0x41 got no answer, try UXC at 0x2b |

The variant is decided by which I2C address answers (0x2b = UXC, 0x41 = UXD),
and the DSI owner by `tlmm6` (low = LT9611, high = panel). Both LT9611 drivers
are built from vendor sources (`lontium-lt9611uxd.c`, ported;
`lontium-lt9611uxc-quectel.c`, also ported — the "not built yet" section of
ADAPTATIONS.md is stale).

Measured on the UXC board (2026-12-16 17:15, serial capture):

```
[   11.332997] lt9611uxd 0-0041: Failed to write unlock register: -6
[   11.342592] lt9611uxd 0-0041: failed to read chip id.      <- sets detected=3
[   11.359787] ws_touchscreen 3-0045: I2C read failed: 1      <- panel sets detected=2
[  223.907082] lt9611uxc 0-002b: Waiting for LT9611UXD probe   <- manual modprobe
```

Three independent defects:

1. **UXC is never autoloaded.** `lontium_lt9611uxc` is absent from `lsmod` and
dmesg at boot, although `/sys/bus/i2c/devices/0-002b/modalias` exists and a manual
`modprobe lontium-lt9611uxc` succeeds. Nothing loads it, and nothing in the UXD
failure path asks for it (`request_module` is missing).
2. **Last writer wins.** UXD sets `3` at 11.34 s, then the panel probe overwrites
it with `2` at 11.36 s. UXC requires exactly `3`, so it defers forever.
3. **`-EPROBE_DEFER` with nothing pending is a permanent defer.** UXD returns
`-ENODEV`, so it never probes again and `3` is never restored.

Board 44AFA12F works only because the UXD chip itself answers at 0x41; the
adaptive path that is supposed to cover UXC carriers has never run.

Fix direction: decide by I2C, not by a shared byte — each bridge does a one-byte
read of its own address and returns `-ENODEV` when nothing answers (that is a
fact about the board, not about probe order); keep `lcd_info` only for the DSI
mux handshake; and make the bridges load deterministically (`modules-load.d` or
`request_module` from the UXD failure path). `lcd_info` is defined in the UXD
module, so a carrier with UXC and the panel but no UXD would need the definition
moved to the panel driver.

## 7. Work order

1. S1, S2, S3 (stale artifacts).
2. I5 (LT9611 adaptive detection) — it is the only known case where a shipped
   board cannot drive its own display.
3. F1 (stage selection) — the user asked for a `buildall`-style flow;
   `./build-firmware.sh <board>` already chains all stages.
4. I1, I2, B1–B4.
5. F2–F4, then I3/I4/I6 investigations.

Each item is one commit, verified with the cheapest real check (`bash -n`,
`CONFIG_ONLY=1`, deb listing, `tar tf`); anything touching the recipe needs a
rebuild and a boot before it is called done.
