# Incremental rootfs (stage 5) — contract

## Problem
`./build-firmware.sh` re-runs the whole debos recipe (mmdebstrap + every apt
step + pack) on every run, even when only the kernel/kmod/vendor debs changed.

## Goal
Stage 5 has two paths:

- **full** (current behaviour): debos `rootfs.yaml` -> `out/<board>/rootfs.tar`.
  Taken when `FORCE_ROOTFS=1`, when `rootfs.tar` is missing, or when the
  rootfs stamp differs (see below).
- **incremental**: reuse `out/<board>/rootfs.tar`, unpack it, install/upgrade
  only the local-repo packages (`$KPKGS`) from `$REPO`, purge kernel images
  whose version is not `$KVER`, regenerate the initramfs, restore the apt
  state exactly as the recipe leaves it, repack `rootfs.tar` (and refresh the
  dtbs tarball the recipe produces, if any). Stage 6 is unchanged.

## Stamp
`out/<board>/rootfs.stamp` = sha256 over: contents of `debian/recipes/*.yaml`,
`VARIANT`, `DEBIAN_MODE`, `SNAPSHOT` (pinned only). Written only after a
successful full build. Mismatch => full path. Local-repo deb changes do NOT
affect the stamp (that is the incremental case).

## Interfaces
- New `tools/update-rootfs.sh <board>`; env in: `KPKGS` (comma list), `VARIANT`.
  Uses `sdk_init` from `tools/lib.sh` for `$OUT $REPO $KVER`.
- Runs as root inside the same container image as `tools/run-debos.sh`
  (`debos-trixie:2`, `--privileged`) unless `USE_NATIVE=1` (then needs sudo /
  root). arm64 chroot relies on host binfmt qemu-aarch64, same as debos.
- Work dir `out/<board>/rootfs-inc/` (removed at the end); write the new tar
  to `rootfs.tar.new` then `mv` (never leave a half tar as `rootfs.tar`).
- Mirror the recipe's own steps for: local repo bind mount + apt source file
  (same path/name the recipe uses), initramfs generation (`update-initramfs`
  / the recipe's command), removal of the local source, `apt-get update`,
  DTB tarball. Read `debian/recipes/rootfs.yaml` for the exact commands; do
  not invent new ones. Mount/unmount proc/sys/dev with a trap cleanup.
- `build-firmware.sh` stage 5: decide full vs incremental, print which and
  why. New env `FORCE_ROOTFS=1`. Document in its header comment.

## Rules
edit tool only for existing files; English; comments <= 2 lines; no board
names in shared code. Do NOT run `./build-firmware.sh`, debos or any long
build. Verify with `bash -n` and `shellcheck` if present.
