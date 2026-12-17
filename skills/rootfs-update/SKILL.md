---
name: rootfs-update
description: >-
  Decide how a built Debian rootfs tracks upstream: DEBIAN_MODE=rolling (live
  Debian trixie + QLI mirrors, the default) or DEBIAN_MODE=pinned (every apt
  source rewritten to SNAPSHOT). Covers what `apt upgrade` on the board can and
  cannot move, why the kernel never comes from QLI (local-kernel.pref,
  Pin-Priority -1), how a new kernel reaches a board (a new local deb, then
  reflash or `apt install ./linux-image-*.deb`), and the in-image
  `apt-snapshot-toggle` helper. Use when asked "rolling or pinned", "pin the
  rootfs", "why did apt upgrade change my system", "the board must be
  reproducible", "滚动更新", or "锁版本".
---

# rootfs-update: rolling vs pinned, and what apt can move afterwards

Scope: how the Debian userland tracks upstream, and what an `apt upgrade` on a
booted board actually does. The kernel is only mentioned where it is special —
for building it see `kernel-build`, for the image see `build`.

---

## 1. The switch

`versions.env`:

```bash
: "${DEBIAN_MODE:=rolling}"                 # rolling | pinned
: "${SNAPSHOT:=20261001T000000Z}"           # only read when pinned
```

| Mode | apt sources in the image | Use it when |
|---|---|---|
| `rolling` (default) | `deb.debian.org` + live QLI/backports mirrors | development, bring-up, "give me the newest trixie" |
| `pinned` | every source rewritten to `snapshot.debian.org/archive/debian/<SNAPSHOT>/` | a build must be reproducible, an image must be re-buildable months later, or you are bisecting a userland regression |

`build-firmware.sh` passes `-t snapshot:$SNAPSHOT` **only** in pinned mode; the
recipe's `$snapshot` defaults to empty, which is upstream's rolling behaviour.

A pinned build is not offline: the snapshot archive is a server. It is
reproducible, not hermetic.

## 2. What apt on the board can move

| Package class | Can `apt upgrade` move it? | Why |
|---|---|---|
| Debian userland (libc, systemd, GNOME, …) | **yes** in rolling mode | they come from the live mirrors |
| QLI userspace packages | **yes** in rolling mode | QLI apt source in the image |
| `linux-image-*`, `linux-headers-*`, `linux-libc-dev` | **no, never** | `/etc/apt/preferences.d/local-kernel.pref` pins them at `Pin-Priority: -1` |
| vendor debs (`<board>-vendor`, `<board>-kmod-*`) | no | they exist only in `out/<board>/local-repo`, which is a build-time bind mount, not a source on the board |

The pin file is a normal conffile written by the recipe, so it is part of the
image:

```bash
cat /etc/apt/preferences.d/local-kernel.pref
# Package: linux-image-* linux-headers-* linux-libc-dev
# Pin: release o=Qualcomm
# Pin-Priority: -1

apt-cache policy linux-image-7.2.0-qcom-next-20260826 | grep -A1 Qualcomm
# expect: -1  <the QLI source>, i.e. never a candidate
```

`Pin-Priority: -1` means "never a candidate", so the QLI repository (which does
carry its own prebuilt kernel) can neither install nor upgrade one. A rolling
image therefore never silently changes kernel version under a running userland —
the failure mode this pin exists to prevent.

## 3. How a new kernel reaches a board

There is no kernel upgrade path through apt on the board, by design. A new
kernel is a new image:

```bash
tools/build-kernel-deb.sh <board>          # -> out/<board>/local-repo/linux-image-*
./build-firmware.sh <board>                # rootfs + UKI + flash assets
```

No bump needed: stage 1 sees the changed kernel input by hash, and stage 5
reinstalls the local repo's exact versions into the rootfs, so the same deb
version still reaches the image. `BOARD_KERNEL_REV` moves only in the commit
that lands the change — see `kernel-build §3`. On a booted board an equal
version is only replaced by `dpkg -i` or a reflash, which is the debug path below.

For a **kernel-only** experiment (no rootfs rebuild) you may copy the deb to a
booted board and install it by hand, then reflash efi + system when the result
is confirmed. This is a debug path, not a supported upgrade path:

```bash
adb push out/<board>/local-repo/linux-image-*.deb /tmp/
adb shell 'sudo dpkg -i /tmp/linux-image-*.deb'
adb shell 'sudo reboot'                    # the UKI on efi still embeds the old DTB
```

The last line is the trap: the UKI carries `Image`, initrd **and** the board
DTB. Installing a new kernel deb on a running board gives you a new `vmlinuz`
and new modules but the old DTB from efi, so `uname -r` and the device tree
disagree until efi is reflashed too.

## 4. `apt-snapshot-toggle` (pinned images only)

Pinned builds install a small helper into the image:

```bash
sudo apt-snapshot-toggle disable    # switch to live mirrors (rolling behaviour)
sudo apt-get update
sudo apt-snapshot-toggle enable     # back to the SNAPSHOT sources
```

It only flips `Enabled:` in `/etc/apt/sources.list.d/*.sources`
(`snapshot_*` on, everything else off, and the reverse). It does not touch the
kernel pin and it does not change `/etc/buildinfo`. Rolling images do not have
it — there is nothing to toggle.

## 5. Provenance

| Where | Contents |
|---|---|
| `/etc/buildinfo` | `BUILD_ID=`, `VARIANT_ID=`, and `SNAPSHOT=` in pinned mode |
| `apt-cache policy` | which source a package would come from, including the `-1` pin |
| `dpkg -l '<board>-vendor'` | vendor deb installed (version = `VENDOR_VER`) |
| `dpkg -l 'linux-image-*'` | must be exactly `$KDEBVER` from this SDK |

## 6. Acceptance criteria

| Check | Command | Expected |
|---|---|---|
| mode in the image | `grep '^SNAPSHOT' /etc/buildinfo` | absent (rolling) / `SNAPSHOT=<stamp>` (pinned) |
| kernel pinned | `apt-cache policy linux-image-$(uname -r)` | a `-1` priority line for the QLI source |
| sources | `grep -h '^URIs:' /etc/apt/sources.list.d/*.sources` | live mirrors, or `snapshot.debian.org/archive/debian/<stamp>` |
| toggle present | `command -v apt-snapshot-toggle` | path in pinned mode, empty in rolling |

## 7. Not verified on hardware

Both modes build; the `local-kernel.pref` pin and the toggle are new in the
2026-12-16 refactor. Neither has been re-validated by flashing an image and
running `apt upgrade` on a board yet. Until then, treat §2 as the intended
behaviour (it follows from `Pin-Priority: -1`) and confirm it on hardware with
`apt-cache policy` after the next flash.
