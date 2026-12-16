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
| Waveshare DSI panel board | flashed twice 2026-12-16; board returned to 9008 with no UART output, suspect USB_BOOT strap/cabling, unresolved |
| Board EBAF82C6 | flashed OK, never powered back after qdl reset (no UART at all) |

## Work order

1. S1, S2, S3 (stale artifacts).
2. F1 (stage selection) — the user asked for a `buildall`-style flow;
   `./build-firmware.sh <board>` already chains all stages.
3. I1, I2, B1–B4.
4. F2–F4, then I3/I4 investigations.

Each item is one commit, verified with the cheapest real check (`bash -n`,
`CONFIG_ONLY=1`, deb listing, `tar tf`); anything touching the recipe needs a
rebuild and a boot before it is called done.
