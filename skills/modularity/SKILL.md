---
name: modularity
description: >-
  Highest-priority engineering discipline for this SDK: single source of truth
  (every board fact lives only under boards/<board>/), where a new file
  belongs, module boundaries and decoupling of shared scripts and recipes, and
  the rule that shared code names no board, SoC, chip or hardware constant.
  Read this before adding or moving any file, wiring two build stages
  together, shipping a resource into the image, or changing build-firmware.sh,
  tools/*.sh, debian/recipes or versions.env. A violation is a blocking defect;
  see add-board for the board procedure and vendor-packaging for the deb
  channel.
---

# modularity: one fact, one place, one owner

This skill is the rule for how this SDK is structured: what may live in shared
code, where a new file belongs, and how modules talk to each other. It does not
describe a procedure; it decides whether a change is acceptable. Procedure
lives in [add-board](../add-board/SKILL.md) and
[vendor-packaging](../vendor-packaging/SKILL.md), and open debts live in
[known-issues](../known-issues/SKILL.md).

## 0. Priority

This discipline ranks with the Debs-only rule (`AGENTS.md`, Iron rule 1). It
sits above convenience and above any temporary workaround.

A change that hardcodes a board, SoC, chip or hardware constant in shared code,
duplicates a board fact, re-implements a policy another package already owns,
or bypasses the deb channel is a **blocking defect**, not a style preference.
Do not ship it "and clean up later"; either move the fact to its owner, or
record the debt as described in section 6.

The tree still carries known violations (for example the board path in
`tools/get-bootaa64.sh`, the board display blacklist in
`debian/recipes/rootfs.yaml` and duplicated container defaults). They are
tracked in [known-issues](../known-issues/SKILL.md) as debts, not accepted as
compliant. This skill defines the rule; it does not claim the tree is clean.

## 1. Single source of truth: a board is one directory

Everything board-specific lives under `boards/<board>/`. The board facts are:

- identity: board name, SoC, `compatible`, DTB, kernel revision and patches;
- package names and versions: vendor deb, kmod debs, board source packages,
  install prefixes and library directories;
- hardware identifiers: GPIO numbers, PWM channels, I2C addresses, LED / hwmon
  / regulator nodes, UDC and USB gadget names, `request_firmware()` blob names;
- storage and partition facts: partition labels, ESP size, logical block size,
  storage backend (`ufs` / `emmc`), firehose programmer;
- board-specific policy, if any: debug credentials, factory flags, default
  services.

Shared code must stay board-, SoC- and chip-agnostic: `build-firmware.sh`,
`fetch-upstream.sh`, `tools/*.sh`, `versions.env` and `debian/recipes/*.yaml`
read values through `board.env` (via `tools/lib.sh:sdk_init`) or a CLI
argument. No literal board name, chip name, node name or hardware constant.

Corollaries:

- **One fact, one definition.** A second default for the same variable (the
  same value defaulted in `config.env` and again in `tools/lib.sh`, or two
  scripts defaulting the same image tag to different values) is duplication
  even when the values happen to agree today.
- **Derived values are derived**, never restated: package prefixes, install
  paths, versions and programmer names come from `$BOARD` / `board.env`.
- **No dead or undocumented variables.** Every variable in `board.env` is read
  by a script or documented as metadata, and the variable table in
  [add-board](../add-board/SKILL.md) lists every variable the scripts consume.

## 2. Where a new file belongs

Find the row before writing anything. If no row fits, define the location or
the `board.env` variable first, update this table and
[add-board](../add-board/SKILL.md) in the same change, then add the file.

| Kind of file | Location | Installed / consumed by |
|---|---|---|
| board device tree | `boards/<board>/dts/` | `KERNEL_DTS`, copied into the kernel tree |
| kernel patch, in-tree driver source, config fragment | `boards/<board>/kernel/patches/`, `kernel/drivers/`, `kernel/board.config` | `KERNEL_PATCH_DIRS`, `KERNEL_FILES`, `KERNEL_CONFIG_FRAGMENTS` |
| out-of-tree driver | `boards/<board>/kmods/<name>.conf` + `kmods/src/<name>/` | `tools/build-kmods.sh` -> `<board>-kmod-<module>` deb |
| chip firmware blob | `boards/<board>/firmware/` + `FIRMWARE_FILES` | vendor deb -> `/lib/firmware/` |
| static rootfs file (systemd unit, udev rule, `modprobe.d`, script, config) | `boards/<board>/rootfs/` | vendor deb, installed verbatim |
| filesystem-specific rootfs file | `boards/<board>/rootfs-btrfs/` | separate `$BTRFS_PKG` deb, only when `ROOTFS_FS=btrfs` |
| board-built source package (daemon, helper, topology) | `boards/<board>/sources/<name>/` | own deb through `tools/build-source-debs.sh` + `repo_put` |
| board binary cache (PE stub, `bootaa64.efi`, firehose programmer) | `boards/<board>/hw/` (git-ignored) | referenced through `board.env` or a CLI argument |
| reusable parameterised build capability | `tools/<verb>.sh <board>` | called by `build-firmware.sh` or directly |
| board documentation (schematic map, GPIO/I2C table, known-good state) | `boards/<board>/README.md`, `boards/<board>/docs/` | reference |
| reproducible evidence (commands + raw output) | `log/<date>-<topic>/README.txt` | evidence for a claim |
| reusable operating guide | `skills/<name>/SKILL.md` | skill index |

Never drop a file at the repo root, in `out/`, under `debian/<board>/` or in a
shared directory because it had nowhere obvious to go.

## 3. Module boundaries and decoupling

- **One producer, one job.** A script or package builds exactly one thing and
  ends with `repo_put` (`repo_index` follows); it does not own other stages'
  artefacts, and it does not delete other packages' files.
- **Talk through declared contracts.** Stages communicate through `board.env`
  variables, CLI arguments and the documented `out/<board>/` layout only. A
  stage must not reach into another stage's private temp directory, internal
  package name or retired output path. If a path is not part of a contract, it
  is not an interface.
- **One authoritative implementation per policy.** A behaviour (LED state,
  fan control, power sequencing, mode switching) lives in exactly one package
  or one script. Two implementations in two packages or two languages that both
  write the same node will overwrite each other and behave according to start
  order; the second one is a defect, not a fallback.
- **Constants have one source.** A node name, UDC name, package prefix, libdir
  or version repeated in several files is a copy waiting to go stale; derive it
  or read it from a single variable.
- **Never bypass the deb channel.** Resources reach the rootfs as a deb
  published by `repo_put` and installed via the recipe's `aptlocalrepo`. No
  copy into the rootfs, no per-file overlay, no manual `rm -f` + `dpkg-deb`
  publishing that skips the index.
- **One pipeline, or a labelled experiment.** A second build flow for another
  distro or board generation must be scoped as an independent experiment in
  the docs, not quietly duplicate stages of the main pipeline while bypassing
  its rules.

## 4. New-board portability acceptance

Adding a board is adding `boards/<board>/` (`board.env` plus the optional
`hw/` and subdirectories above) and changing nothing else. A change to a shared
file is allowed only when it adds a general capability driven by `board.env`
or a CLI parameter and leaves existing boards' behaviour unchanged.

| Check | Command | Expected |
|---|---|---|
| shared code names no board or hardware constant | grep in section 5 | only allowlisted lines (section 5); empty once the known-issues debts are fixed |
| board is discovered, not assumed | `./build-firmware.sh` with two boards present | exits asking for a board name |
| docs and skills stay consistent | `tools/check-skills.sh` | `check-skills: 0 error(s), 0 warning(s)` |
| only expected files changed | `git diff --stat` | board directory plus the generic capability that needed it |

## 5. Pre-commit checklist

Run before committing any change to shared files:

```bash
# 1. no board / SoC / chip / hardware constant introduced into shared code
grep -rnE 'quectel-pi-h1|Quectel Pi H1|qcs6490|qcm6490|lt9611|wcd9370|aw8010|a600000\.usb|debos-trixie:[0-9]' \
  build-firmware.sh fetch-upstream.sh tools/*.sh debian/recipes versions.env
# expected: no new lines. Lines listed in the allowlist below are tolerated;
# everything else that shows up is existing debt in skills/known-issues/SKILL.md.

# 2. the shell you touched still parses
bash -n <script>

# 3. skill index, links and AGENTS.md are consistent
tools/check-skills.sh

# 4. no stray build output or binary added
git status --porcelain
```

Allowlist rules: a hit may be tolerated only when it is one of

1. a comment or doc string, not executed code;
2. upstream metadata (for example an upstream pin in `versions.env`);
3. an explicitly SoC-scoped diagnostic tool that is not on the
   `build-firmware.sh` path (for example the ramdump wrapper).

Each allowed hit is written into this section with `file:line` and the reason.
Current hits in shared code are **not** allowlisted: they are the open debts
recorded in [known-issues](../known-issues/SKILL.md).

## 6. When debt must remain

If a change genuinely cannot satisfy the rule in the same commit:

1. add a row to the matching table in `skills/known-issues/SKILL.md`: ID,
   `file:line` evidence, impact, fix direction;
2. record the commands and raw output in `log/<date>-<topic>/README.txt`;
3. point at the row from the commit message.

A workaround with neither a known-issues row nor a log entry is a defect.

## 7. Anti-patterns

Each pattern below has been observed in this tree's audit and is written as a
rule, so it applies to any board or SoC.

| Anti-pattern | Why it blocks | Where it belongs |
|---|---|---|
| shared recipe writes one board's driver blacklist or session wrapper | every board inherits hardware logic it does not have | `boards/<board>/rootfs/...`, shipped by the vendor deb |
| shared script hardcodes `debian/<board>/hw/...` and takes no `<board>` argument | a second board still writes the first board's path | `tools/<script>.sh <board>`, `sdk_init`, `${BOARD_DIR}/hw` |
| partition labels, ESP size, block size, storage backend or debug password written in the image assembly script | a board with another partition table or eMMC must edit shared code | new `board.env` variables, derived from `RAWPROGRAM` where possible |
| board binary cache under `debian/<board>/hw/` while the rest lives in `boards/<board>/` | two locations for one board, split ignore rules and handover | `boards/<board>/hw/` |
| one policy implemented twice (AT command in a daemon vs an init script; C code vs shell script) writing the same node | behaviour depends on start order; the two drift | one authoritative implementation, everyone else calls it |
| a node name (UDC, USB gadget, hwmon, I2C address) repeated in several files | copying the board directory needs a per-file hunt and one miss fails silently | one `board.env` value or one board-owned script, referenced by variable |
| board source package script hardcodes the board name, install prefix or version, and publishes with `rm -f` + `dpkg-deb` | new board ships the old board's package name and an unindexed repo | derive from `$BOARD`; publish through `repo_put` / `repo_index` |
| a second parallel build flow that installs into the rootfs directly | drifts from the main pipeline and bypasses the deb channel | label it as an experiment, or move it into `boards/<board>/` and the deb channel |
| the same fact defaulted twice (config file and script; two scripts, two container tags) | the value in effect depends on the call path | one default, defined once |
| evidence lives only in a git-ignored `log/` while skills cite it | a clean clone cannot verify the claim | track the evidence, or cite a re-runnable command |

## 8. Acceptance and what is not verified

- This skill is documentation: nothing here builds an image or validates
  hardware behaviour. A change obeys it when the section 5 commands pass and
  the review finds no duplicated fact, no board constant in shared code and no
  second implementation of a policy.
- The existing debts named in section 0 are real and still open in
  [known-issues](../known-issues/SKILL.md); this document does not fix them.
- The new skill becomes discoverable to agents only in a new session, and
  `tools/check-skills.sh` proving the index and links is the only automated
  check of this guide itself.
