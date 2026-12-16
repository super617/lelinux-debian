# SDK skills

Operational guides for this SDK, written from measured results on real hardware
(Quectel Quectel Pi H1, QCS6490, 2026-12-14) rather than documentation alone.

They follow the Agent Skills layout, so an agent that discovers
`.agents/skills/` picks them up automatically (that path is a symlink to this
`skills/` directory).

| Skill | Use it when |
|---|---|
| [build/SKILL.md](build/SKILL.md) | You need to (re)build the firmware: rootfs, UKI, flash assets. LE/QLI version pinning, container vs native hosts, and the build pitfalls. §5a covers changing the kernel itself (patch + deb). |
| [flash/SKILL.md](flash/SKILL.md) | You need to put the image on a board: entering EDL, `qdl`, verification, iteration cost, rollback, and a symptom-to-cause table. |
| [kmod-integrate/SKILL.md](kmod-integrate/SKILL.md) | You need to add or port a third-party kernel driver: vermagic matching, cross-toolchain, API adaptation, autoload, PCIe enablement. |
| [display/SKILL.md](display/SKILL.md) | Screen stays black / no `/dev/dri`. The three independent failures (regulator `gpios`, UBWC machine compatible, `drm_bridge_alloc`), why out-of-tree DRM cannot work, the `dsi_bind` endpoint fallback patch, and how a plain `drm_panel` becomes a bridge via `devm_drm_of_get_bridge()`. |
| [skill-authoring/SKILL.md](skill-authoring/SKILL.md) | You are adding or editing a skill. Defines the required location, English-only rule, frontmatter contract and body structure. Read it first; it is the rule the other three follow. |
| [surgical-edits/SKILL.md](surgical-edits/SKILL.md) | You are about to modify any tracked file. Mandates the `edit` tool with unique old-text matches, bans python/sed -i/perl bulk rewrites, **fixes the two project-wide authoring rules (English-only code/scripts/skills, comments at most two lines)**, and states the config-block rules; two shipped-broken incidents document why. |
| [vendor-packaging/SKILL.md](vendor-packaging/SKILL.md) | You need a driver or firmware file in the image. Defines the two supported channels (deb + local apt repo for in-tree modules and chip firmware; `out/kmod` for `build-kmods.sh` trees) and forbids copying files into the rootfs or inventing a debos overlay. |
| [add-board/SKILL.md](add-board/SKILL.md) | You are bringing up a second board. Explains that `boards/<board>/` is documentation only and the pipeline is hardcoded to one board, lists every hardcoded fact to parameterise, and orders the work hardware-facts -> parameterise -> board artefacts -> flash efi first. |
| [upgrade-qli/SKILL.md](upgrade-qli/SKILL.md) | You are moving to a newer Qualcomm Linux release (2.1 -> 2.2). All pins live in `versions.env`; this skill orders the work: find the new values, test patches with `CLONE_ONLY=1`, diff the DTS baseline, check whether the display driver APIs moved, then rebuild kernel -> vendor modules -> image and verify vermagic on the board. |

Tools these skills refer to:

```
./build-firmware.sh              full build           (build/SKILL.md)
./build-firmware.sh USE_NATIVE=1 native host build    (build/SKILL.md §3)
./tools/build-kernel-deb.sh      kernel patch + Image + modules -> deb (build/SKILL.md §5a)
./tools/build-kmods.sh           out-of-tree driver build (kmod-integrate/SKILL.md)
./tools/build-vendor-debs.sh     in-tree driver + firmware -> deb + local repo (vendor-packaging/SKILL.md)
./tools/get-qdl.sh               build + install qdl  (flash/SKILL.md)
./tools/make-flash-image.sh      image assembly       (build + flash)
./tools/yocto-build-driver.sh    Yocto/QLI driver build (kmod-integrate)
./tools/bench-ethernet.sh        iperf3 NIC benchmark    (kmod-integrate)
qdl -s ufs -i . ...              flashing             (flash/SKILL.md)
```

## Board files

Board-specific facts are not duplicated in the skills. Each board has one file
under `boards/<board>/` containing its DTS, compatible strings, GPIO map, I2C
addresses and known-good state:

- `boards/quectel-pi-h1/` - Quectel Pi H1 (QCS6490)

When a skill says "check the board file", it means the matching directory here.
To add a board: new DTS plus `boards/<name>/README.md`, then list it in
`skills/display/SKILL.md` and this file.

## Library use

With `~/.agents/skills/` or a project-level `<repo>/.agents/skills/`, an agent
loads `name` + `description` at startup and only reads the full `SKILL.md` when a
task matches. Force one with `/skill:build`, `/skill:flash`, or
`/skill:kmod-integrate`.

To make these available in every project instead of this checkout only:

```bash
ln -s "$PWD/skills" ~/.agents/skills/lelinux-debian
```
