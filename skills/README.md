# SDK skills

Operational guides for this SDK, written from measured results on real hardware
(Quectel Pi H1, QCS6490) rather than from documentation alone. Every guide is
English, and every claim in one was produced by a command you can re-run.

They follow the Agent Skills layout: an agent that discovers `.agents/skills/`
(→ this directory) sees only `name` + `description` at startup and loads a
`SKILL.md` when a task matches. Read `skill-authoring/SKILL.md` before adding or
renaming one.

## Highest-priority engineering discipline

Read [modularity](modularity/SKILL.md) before adding, moving or wiring
anything. It ranks with the Debs-only rule (Iron rule 1) and sits above
convenience and temporary workarounds; violating it is a blocking defect.

- **One source of truth**: every board fact lives only under
  `boards/<board>/`; `build-firmware.sh`, `tools/*.sh`, `versions.env` and
  `debian/recipes/*` name no board, SoC, chip or hardware constant and read
  values from `board.env` or arguments.
- **A place for every file**: check the placement table in `modularity` before
  writing one; if no row fits, define the place or variable first and update
  the docs in the same change.
- **One policy, one owner**: no duplicated implementation, no duplicated
  default, no bypassing the deb channel (`repo_put` / `repo_index`).
- **Adding a board means adding a directory**, never editing shared code.
- Debt that must stay goes into `skills/known-issues/SKILL.md` and
  `log/<date>-<topic>/README.txt`; never a silent workaround.

## Index — find the skill by what you need

| You need to… | Skill |
|---|---|
| read first: module boundaries, where a file belongs, board-agnostic shared code, decoupling rules | [modularity](modularity/SKILL.md) |
| know what is still broken or left to do before changing anything (`已知问题`, `继续改造`) | [known-issues](known-issues/SKILL.md) |
| know which SoC/board and which peripheral chips are really supported, with evidence (`支持哪些芯片`, "is the QCA1023 supported") | [supported-chips](supported-chips/SKILL.md) |
| build the whole image (`./build-firmware.sh <board>`), or understand the seven stages | [build](build/SKILL.md) |
| build or patch the kernel (`编内核`, "my patch is not in `msm.ko`") | [kernel-build](kernel-build/SKILL.md) |
| iterate on one driver without rebuilding the image (`驱动调试`, `单编 ko`, "为什么我的改动没生效") | [kernel-driver-debug](kernel-driver-debug/SKILL.md) |
| split multi-file work across agents, write delegation contracts, run independent review/acceptance gates, or handle a failed fix and verified handoff | [reliable-swarm-workflow](reliable-swarm-workflow/SKILL.md) |
| add an out-of-tree driver, or fix a module that will not load (`加驱动`) | [kmod-integrate](kmod-integrate/SKILL.md) |
| get a driver, a firmware blob or a systemd unit into the image (the deb channel) | [vendor-packaging](vendor-packaging/SKILL.md) |
| decide rolling vs pinned rootfs, or what `apt upgrade` on the board may move (`滚动更新`, `锁版本`) | [rootfs-update](rootfs-update/SKILL.md) |
| bring up a second board (`加板子`) | [add-board](add-board/SKILL.md) |
| move to a newer Qualcomm Linux release (`升级LE`) | [upgrade-qli](upgrade-qli/SKILL.md) |
| flash the board, enter EDL, or recover a board that does not boot | [flash](flash/SKILL.md) |
| btrfs rootfs subvolume switching, snapshot/rollback, on-demand `snapctl init` (`btrfs 子卷切换`, `回滚`) | [btrfs-snapctl](btrfs-snapctl/SKILL.md) |
| debug display: black screen, no `/dev/dri`, LT9611 | [display](display/SKILL.md) |
| audio: no sound, `No UCM verb is valid`, Dummy Output, WCD9370/AW8010 line out | [audio-wcd9370](audio-wcd9370/SKILL.md) |
| AT/ATCI factory debug: no AT response, `ATI`/`AT+QMAC`/`AT+QFCT`, factory flag / 产测, ACM gadget, fan/pwmfan control | [atci-factory-debug](atci-factory-debug/SKILL.md) |
| collect/parse a crash ramdump with `qdl ramdump`, recover panic dmesg, read SBL1/PMIC OCP/LDO17 reset evidence | [ramdump-parse](ramdump-parse/SKILL.md) |
| modify a tracked file without breaking it | [surgical-edits](surgical-edits/SKILL.md) |
| add or edit a skill | [skill-authoring](skill-authoring/SKILL.md) |
| FAQ / lessons learned / known conclusions, CamX to V4L2 zero-copy, `cam-server` crash, imbalanced dma-buf put, PipeWire/Snapshot MPLANE issues | [sdk-faq](sdk-faq/SKILL.md) |

### Upstream skills (owned by `qcom-deb-images`, not copied here)

The pinned clone `debian/qcom-deb-images/` (fetched by `./fetch-upstream.sh`)
ships its own skills for work inside that tree. Use them as they are; this SDK's
skills only point at them, so they never drift from upstream.

| You need to… | Upstream skill |
|---|---|
| add a board to upstream's flash recipe board list | `debian/qcom-deb-images/skills/qcom-deb-add-board/SKILL.md` |
| bump a board's boot binaries in that recipe | `debian/qcom-deb-images/skills/qcom-deb-update-boot-binaries/SKILL.md` |
| bump the pinned `qcom-ptool` / `qcom-dtb-metadata` | `debian/qcom-deb-images/skills/qcom-deb-update-deps/SKILL.md` |

Not the same as [add-board](add-board/SKILL.md): ours adds a `boards/<board>/`
directory to this SDK; upstream's edits a recipe this SDK does not flash with.

### Discovery

`.agents/skills` and `.claude/skills` both link to this directory. Agents load
the skill list at session start, so open a new session after adding a skill.
`tools/check-skills.sh` verifies frontmatter, this index, `AGENTS.md`, links and
the symlinks; run it before committing any skill change.

## Entry commands

```
./fetch-upstream.sh                 fetch pinned upstream trees + build containers (once per pin)
./build-firmware.sh <board>         full build: kernel -> drivers -> vendor deb -> rootfs -> UKI -> images
  FORCE_KERNEL=1                    rebuild the kernel deb even if it is in the local repo
  VARIANT=console                   smaller/faster rootfs variant
  USE_NATIVE=1                      host debos/ukify/cross-gcc instead of the containers

tools/build-kernel-deb.sh <board>   kernel deb (CLONE_ONLY=1 / CONFIG_ONLY=1 to stop early)
tools/build-kmods.sh <board> [drv…] one deb per boards/<board>/kmods/*.conf
tools/build-vendor-debs.sh <board>  chip firmware + boards/<board>/rootfs -> vendor deb
tools/build-source-debs.sh <board>  board sources/<name> -> one deb each
tools/update-rootfs.sh <board>      incremental local-repo update of rootfs.tar
tools/make-uki.sh <board>           arm64 UKI with the embedded board DTB
tools/make-flash-image.sh <board>   rootfs.tar -> efi.img + system-small.img + rawprogram0.xml
tools/lib.sh                        shared: sdk_init, kernel_pins, repo_put, repo_index
tools/run-debos.sh                  debos container entry (called by build-firmware.sh)
tools/get-qdl.sh                    build + install qdl (flash/SKILL.md)
tools/get-bootaa64.sh               extract the vendor-signed ESP loader
tools/bench-ethernet.sh             iperf3 NIC benchmark (kmod-integrate)
tools/ramparse.sh <dump> [vmlinux]   parse a QCS6490 ramdump (ramdump-parse)
tools/ramdump_pmic_check.py <dump>  scan DDR segments for SBL1/OCP/LDO lines
qdl ramdump -o <dir> [filter,...]   collect crash dump from 05c6:900e (ramdump-parse)
tools/check-skills.sh               skill discovery lint (skill-authoring)
qdl -s ufs -i . <firehose> rawprogram0.xml     flashing (flash/SKILL.md)
```

## Board files

Board facts are not duplicated in the skills. Each board has one directory under
`boards/<board>/` holding everything the pipeline reads:

```
boards/<board>/
  board.env       every fact the pipeline uses (variables listed in add-board §1)
  README.md       schematic sheet map, GPIO/I2C map, known-good state
  dts/            board device tree
  kernel/         board.config fragment + patches/ + drivers/ (in-tree sources)
  kmods/          one .conf per out-of-tree driver; kmods/src/ holds the sources
  rootfs/         files shipped verbatim in the vendor deb
  flash/          rawprogram0.xml + fstab.extra
```

- `boards/quectel-pi-h1/` — Quectel Pi H1 (QCS6490), the only board so far.

When a skill says "check the board file", it means `boards/<board>/README.md`.
Shared scripts name no board; if adding one requires editing a script, see
`add-board §2`.

## Library use

With `~/.agents/skills/` or a project-level `<repo>/.agents/skills/`, an agent
loads `name` + `description` at startup and reads the full `SKILL.md` only when a
task matches. Force one with `/skill:build`, `/skill:kernel-build` or
`/skill:flash`.

To make these available in every project instead of this checkout only:

```bash
ln -s "$PWD/skills" ~/.agents/skills/lelinux-debian
```
