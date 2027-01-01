# AGENTS.md — working in this SDK

Build **Debian** firmware for Qualcomm boards on the **Qualcomm Linux (LE/QLI)
kernel**, without touching the vendor boot chain. One board directory drives
everything; the shared scripts name no board.

## First step, every task

Read `skills/README.md` and open the skill that matches the task. The skills are
written from real hardware results and contain the pitfalls that cost hours;
re-deriving them is how the same bug gets fixed twice. Before any SDK change,
also read `skills/known-issues/SKILL.md`: open defects, unverified paths, work order.

| Task | Skill |
|---|---|
| highest-priority engineering discipline: module boundaries, where a file belongs, board-agnostic shared code, decoupling | `skills/modularity/SKILL.md` |
| what is left to do, known defects | `skills/known-issues/SKILL.md` |
| which SoC/board and peripheral chips are actually supported (`支持哪些芯片`) | `skills/supported-chips/SKILL.md` |
| full build, rootfs, UKI, flash images | `skills/build/SKILL.md` |
| kernel, patches, config fragments | `skills/kernel-build/SKILL.md` |
| one driver, fast loop: build just the modules, push the `.ko`, reload | `skills/kernel-driver-debug/SKILL.md` |
| multi-step swarm work: task split, delegation contract, independent review, acceptance gates, failed-fix loop, handoff | `skills/reliable-swarm-workflow/SKILL.md` |
| out-of-tree driver, module will not load | `skills/kmod-integrate/SKILL.md` |
| any resource into the image (driver/firmware/unit) | `skills/vendor-packaging/SKILL.md` |
| rolling vs pinned userland, `apt upgrade` on the board | `skills/rootfs-update/SKILL.md` |
| add a board | `skills/add-board/SKILL.md` |
| move to a newer LE/QLI release | `skills/upgrade-qli/SKILL.md` |
| flash, EDL, recovery | `skills/flash/SKILL.md` |
| btrfs rootfs snapshots, subvolume switch, rollback, on-demand `snapctl init` | `skills/btrfs-snapctl/SKILL.md` |
| display / LT9611 / no `/dev/dri` | `skills/display/SKILL.md` |
| audio / WCD9370 / AW8010 line out / UCM / q6apm topology | `skills/audio-wcd9370/SKILL.md` |
| AT/ATCI factory debug: no AT port, `ATI`/`AT+QMAC`/`AT+QFCT`, `fct_done_flag`, ACM gadget, `fan_ctrl`/`pwmfan` | `skills/atci-factory-debug/SKILL.md` |
| collect/parse a crash ramdump with `qdl ramdump`, recover panic dmesg, read SBL1/PMIC OCP/LDO17 reset evidence | `skills/ramdump-parse/SKILL.md` |
| editing any tracked file | `skills/surgical-edits/SKILL.md` |
| writing a new skill | `skills/skill-authoring/SKILL.md` |
| FAQ / 已知结论 / lessons learned / troubleshooting, camx-v4l2 经验 (zero-copy), `cam-server` crash, imbalanced dma-buf put | `skills/sdk-faq/SKILL.md` |
| inside `debian/qcom-deb-images/` (its flash board list, boot binaries, ptool/metadata pins) | upstream `debian/qcom-deb-images/skills/qcom-deb-*/SKILL.md` and its `AGENTS.md`; do not copy them here |

Skills are discovered through `.agents/skills` and `.claude/skills` (both link to
`skills/`). Agents read the list at session start, so a new skill needs a new
session. Run `tools/check-skills.sh` after adding or renaming one.

## Highest-priority engineering discipline

[skills/modularity/SKILL.md](skills/modularity/SKILL.md) sets the module
boundaries, the file-placement table and the decoupling rules. It ranks with
Iron rule 1 and sits above convenience: a duplicated board fact, a board, SoC
or hardware constant in shared code, or a second implementation of one policy
is a blocking defect. Look up where a new file belongs before writing it, keep
shared code board-agnostic, and record any debt left behind in
`skills/known-issues/SKILL.md` and `log/<date>-<topic>/README.txt`.

## Iron rules

1. **Debs only.** Every board resource reaches the rootfs as a package built
   into `out/<board>/local-repo/` and installed through the recipe's
   `aptlocalrepo`. No `cp`/`install` into a rootfs, no per-file debos overlay.
2. **No board names in shared code.** `build-firmware.sh`, `tools/*.sh`,
   `debian/recipes/` and `versions.env` are board-agnostic; board facts live in
   `boards/<board>/board.env`.
3. **Surgical edits.** Modify existing files with the `edit` tool and a unique
   old-text match. No `sed -i`, `perl -pi`, `python` rewriting, `awk -i`.
4. **English only** in code, comments, scripts, recipes, skills and commit
   messages. Reply to the user in their language.
5. **Comments: two lines maximum.** The investigation, the measurements and the
   dead ends belong in `log/<date>-<topic>/README.txt`.
6. **Never claim what was not measured.** Mark unverified steps as unverified,
   in the same sentence, in the skill and in the log.
7. **Record and fix gaps.** A file that is needed at runtime but missing from
   the recipe gets a `log/<date>-<topic>/README.txt` and a fix in the build.

## Entry commands

```bash
./fetch-upstream.sh                 # upstream trees + containers (once per pin)
./build-firmware.sh <board>         # kernel -> drivers -> vendor deb -> rootfs -> UKI -> images
tools/build-kernel-deb.sh <board>   # kernel deb only (CLONE_ONLY=1 / CONFIG_ONLY=1)
tools/build-kmods.sh <board> [drv]  # one deb per boards/<board>/kmods/*.conf
tools/build-vendor-debs.sh <board>  # chip firmware + boards/<board>/rootfs
tools/make-uki.sh <board>           # arm64 UKI with the embedded board DTB
tools/make-flash-image.sh <board>   # efi.img + system-small.img + rawprogram0.xml
```

Artifacts land in `out/<board>/` (`local-repo/`, `kernel/`, `rootfs.tar`, the
UKI, `flash/`). Nothing generated is committed.

## Layout

```
versions.env        upstream pins (META_QCOM_TAG is the kernel pin)
build-firmware.sh   seven-stage orchestrator
boards/<board>/     board.env, dts/, kernel/ (patches, drivers), kmods/ (src), rootfs/, flash/, docs/
debian/recipes/     debos recipes (shared); debian/<board>/hw/ = PE stub cache
le2.1/              meta-qcom only (the kernel pin); gitignored upstream clones
tools/              the seven stages + helpers (lib.sh)
skills/             these guides
log/<date>-<topic>/ evidence: commands, raw output, README.txt
```
