# Research: SDK/kernel coupling and Ubuntu 26.04 rootfs feasibility

## Goal
Answer two questions with file/command evidence, no SDK changes beyond this log:
1. How tightly is this Debian SDK coupled to its kernel, and where is the rootfs distro-coupled?
2. Can an Ubuntu 26.04 (arm64) rootfs be tried, and what blocks/verification steps exist?

## User constraints added
- `quectel_build/compile/build.sh` already takes an OS argument (`DEBIAN`, legacy `LINUX`); it currently rejects `UBUNTU`.
- Research how an Ubuntu 26.04 rootfs can be added as an **independent** path: `UBUNTU` accepted alongside `DEBIAN`, Debian default flow/behavior/artifacts unchanged.
- Prefer separate Ubuntu rootfs recipe/config/artifact paths over branching shared Debian code.

## Split and ownership
- Worker A (`ubuntu-kernel-coupling`) owns `log/2026-12-24-ubuntu-rootfs-feasibility/kernel-coupling.md`.
  Read `AGENTS.md`, skills `build`, `kernel-build`, `rootfs-update`, `vendor-packaging`, `flash`, `upgrade-qli`; inspect `build-firmware.sh`, `tools/lib.sh`, `tools/build-*.sh`, `tools/make-*.sh`, `tools/run-debos.sh`, `debian/recipes/*.yaml`, `boards/quectel-pi-h1/board.env`, `versions.env`, `fetch-upstream.sh`.
  Deliverable: coupling table (hard/soft), exact `path:line` or command citations for kernel deb/DTB/UKI/vermagic/module paths/local-repo/flash/debos/apt; what changes if rootfs distro changes; `build.sh` OS-dimension/`UBUNTU` handling review and how to keep Debian untouched. Do not build/flash/edit tracked files.
- Worker B (`ubuntu-rootfs-feasibility`) owns `log/2026-12-24-ubuntu-rootfs-feasibility/ubuntu-2604-feasibility.md`.
  Read same context as needed; inspect the CamX deb dependencies/files in `/home/igni/Downloads/H1-QCS6490-CAMX` and SDK board rootfs/debos recipe; probe Ubuntu 26.04 arm64 archive availability/package versions (curl/apt metadata only, no disk download), glibc/GNOME/PipeWire/systemd compatibility, debos/debootstrap support, likely blockers/PoC steps, and how `UBUNTU` should coexist independently with `DEBIAN` in `build.sh`. Do not build images or flash the board; do not edit tracked files.
- Lead: review both reports, verify key citations/commands, answer in Chinese and decide next PoC.

## Implementation contract (added after user: "要ubuntu26.04", independent, coexist with Debian)
Goal: add an independent Ubuntu 26.04 arm64 rootfs path; Debian path/artifacts unchanged.
- New `ubuntu/` scripts + `build-firmware-ubuntu.sh` write only `out/<board>-ubuntu26.04/`.
- `quectel_build/compile/build.sh`: accept `UBUNTU` as sibling of `DEBIAN`; dispatch `buildall` to `./build-firmware-ubuntu.sh <board>` only for UBUNTU; use Ubuntu out/package dir for buildpackage/flash only for UBUNTU; keep DEBIAN/LINUX/default exact.
- Reuse shared kernel/vendor/kmod debs read-only from `out/<board>/local-repo` (fallback build into Ubuntu OUT if missing).
- Public acceptance: `bash -n`; `buildconfig ... DEBIAN` unchanged; `buildconfig ... UBUNTU` accepted; build produces `out/<board>-ubuntu26.04/{rootfs.tar,linux-<board>.efi,flash/}`; filesystem is Ubuntu 26.04 resolute arm64 with SDK kernel, boots/initial test done by lead.

## Approval
User approved implementation ("ok 试试看吧"). Defaults: first version = minimal Ubuntu 26.04 console + SSH (GNOME later); camx-camera deferred; kernel/vendor/kmod debs reused read-only from `out/<board>/local-repo`; artifacts in `out/<board>-ubuntu26.04/` and `quectel_build/<version>-ubuntu26.04/`; lead may flash `44afa12f` for boot test and restore Debian image on failure.

## Verification rules
- Every claim must cite a command output or `path:line`.
- Label unverified/assumed items explicitly.
- English in log files; comments <=2 lines; no bulk edits.
