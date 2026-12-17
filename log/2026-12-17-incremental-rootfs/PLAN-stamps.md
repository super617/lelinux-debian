# Per-component change detection in build-firmware.sh — contract (2026-12-17)

Goal: `./build-firmware.sh <board>` rebuilds only components whose inputs
changed (plus their dependants). Lead already added to tools/lib.sh (do not
change it): `inputs_hash <file|dir|literal>...`, `stamp_fresh <name> <hash>`,
`stamp_write <name> <hash>`, `stamp_get <name>`. Stamps: out/<board>/stamps/.
`FORCE_ALL=1` makes every stamp_fresh false. Keep FORCE_KERNEL / FORCE_ROOTFS.

Pattern per component (write the stamp only after success, never on failure):
```
h=$(inputs_hash ...)
if stamp_fresh NAME "$h" && <artifact exists>; then say "     NAME unchanged, skipped"
else build...; stamp_write NAME "$h"; fi
```

| stamp name | inputs | artifact | when changed |
|---|---|---|---|
| kernel | versions.env, kernel pins (KERNEL_SRCREV KERNEL_TAG KVER KDEBVER as literals), every path in KERNEL_PATCH_DIRS, KERNEL_FILES (sources, read board.env for its format), KERNEL_DTS, KERNEL_CONFIG_FRAGMENTS, BOARD_KERNEL_REV, tools/build-kernel-deb.sh, tools/lib.sh | image+headers deb in $REPO | build-kernel-deb.sh (replaces the old "deb exists" test; FORCE_KERNEL=1 still forces) |
| kmod-<conf name> | that conf, the source dir it names, $(stamp_get kernel), tools/build-kmods.sh, Dockerfile.kmod | its deb in $REPO | build only that driver (build-kmods.sh already takes [drv]) |
| vendor | FIRMWARE_FILES entries, boards/<board>/rootfs/, VENDOR_PKG/VENDOR_VER, tools/build-vendor-debs.sh | vendor deb in $REPO | build-vendor-debs.sh |
| rootfs-pkgs | $REPO/Packages + existing rootfs.stamp content | rootfs.tar | incremental update-rootfs.sh (current logic); full debos path unchanged and decided first by rootfs.stamp |
| images | rootfs.tar (hash it by `stat -c '%s %Y'`, not content: 5 GB), board DTB / UKI inputs (tools/make-uki.sh, tools/make-flash-image.sh, board flash/ dir, board.env) | UKI + flash/efi.img + system-small.img + rawprogram0.xml | stage 6 |

Notes:
- Kernel stamp change => all kmod stamps change (kernel hash is an input).
- Stage 4 repo_index always runs (cheap).
- If the full debos path runs, drop the images stamp result (rootfs.tar changes
  anyway via mtime).
- Print, per stage, "rebuilt (inputs changed)" or "unchanged, skipped".
- Board-agnostic: everything from board.env variables, no board names.

Rules: edit tool only, English, comments <= 2 lines, do not touch tools/lib.sh
or boards/ (another worker owns boards/quectel-pi-h1/**). Do not run the full
build, debos, docker builds or flash.

Verification the worker runs: `bash -n` all touched scripts, shellcheck if
present, and a dry check printing each hash: add `STAMPS_ONLY=1` mode to
build-firmware.sh that computes and prints every component's hash + fresh/stale
and exits before stage 1. Run it twice: hashes identical. Then `touch` nothing
but change one literal (e.g. VENDOR_VER=x env override if supported, else a
scratch copy) and show only that component flips.
