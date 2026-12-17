---
name: build
description: >-
  Build Debian firmware for one board: kernel deb, driver debs, vendor deb,
  rootfs, arm64 UKI with an embedded board DTB, and the flash assets. Covers the
  six-stage pipeline (./build-firmware.sh <board>), rolling vs pinned rootfs, and
  the measured pitfalls: x86 UKI stub, fakeroot ownership, vendor DTB vs kernel
  version, console= ordering. Use when asked to "build the Debian image", "build
  the firmware", "rebuild the rootfs/UKI", "出镜像", "编镜像". Not for the
  kernel itself (see kernel-build) or for a new board (see add-board).
---

# build: building Debian firmware with a Qualcomm Linux (LE/QLI) kernel

How to produce a flashable Debian image whose kernel comes from a pinned
Qualcomm Linux (LE/QLI) release, for a Qualcomm QCS/QRB board.

The pipeline is board-agnostic; everything board-specific is a device-tree file
plus a few build variables. Values marked **validated** below were measured on
Quectel Quectel Pi H1 (QCS6490) on 2026-12-14 — use them as the worked example for
pinning a different LE/QLI release, and see the top-level README for the
board-addition checklist.

Every pitfall listed here was hit on real hardware, not theorised.

---

## 1. What "LE/QLI 2.1" pins

One line: `META_QCOM_TAG` in `versions.env`. Everything kernel-related is
derived from `le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next_git.bb` by
`tools/lib.sh:kernel_pins` — see `kernel-build §1` for the table. Nothing in
the tree types a kernel version.

| Item | Value for QLI 2.1 | Derived from |
|---|---|---|
| `meta-qcom` tag | `qli-2.1.1` (2026-10-01) | `META_QCOM_TAG` |
| Kernel version | **7.2** | `LINUX_VERSION ?=` in the recipe |
| Kernel tag | `qcom-next-7.2-20260826` | `# tag:` in the recipe |
| Kernel SRCREV | `d49c3386…` | `SRCREV ?=` in the recipe |
| `uname -r` | `7.2.0-qcom-next-20260826` | `$KVER` |
| Debian version | `7.2.0-qcom-next-20260826-5quecpih1` | `$KDEBVER = $KVER-$BOARD_KERNEL_REV` |
| QLI apt snapshot | `20261001T000000Z` | `SNAPSHOT` (pinned mode only) |

**The trap this replaces**: `linux-image-qcom-next` is a *rolling metapackage*.
What it resolves to drifts even inside one snapshot — on 2026-12-11 it pointed at
`7.3.0-rc2`, which is not the 2.1 kernel. Measured, per snapshot:

| Snapshot | `linux-image-qcom-next` resolves to | Is it 2.1? |
|---|---|---|
| `20261001T000000Z` | `7.2.0+20260826` | **yes** |
| `20261101T000000Z` | `7.3.0+git20261030` | no |
| `20261201T000000Z` | `7.4.0~rc3+git20261124` | no |

The metapackage is never installed: the image runs the kernel this SDK builds
(`kernel-build`) and `/etc/apt/preferences.d/local-kernel.pref` pins every
`linux-image-*` / `linux-headers-*` / `linux-libc-dev` at `Pin-Priority: -1`, so
the QLI repo cannot supply or upgrade one (`rootfs-update §2`).

---

## 2. Layout

```
build-firmware.sh               one-shot: kernel -> drivers -> vendor deb -> rootfs -> UKI -> flash
versions.env                    upstream pins (META_QCOM_TAG, debos recipes, rolling/pinned)
boards/<board>/                 EVERY board fact (see add-board); scripts name no board
  board.env                     the only machine-readable board definition
debian/recipes/                 debos recipes, shared by every board
  rootfs.yaml                   rootfs: snapshot/local repo/kernel pin
  variant.yaml                 desktop package lists
debian/<board>/hw/              arm64 PE stub cache (bootaa64.efi)
le2.1/
  meta-qcom/                    qli-2.1.1 (the kernel pin lives here)
tools/
  lib.sh                        sdk_init/repo_put/repo_index/kernel_pins
  build-kernel-deb.sh           kernel -> linux-image + linux-headers debs
  build-kmods.sh                one deb per boards/<board>/kmods/*.conf
  build-vendor-debs.sh          chip firmware + boards/<board>/rootfs -> vendor deb
  make-uki.sh                   arm64 UKI with the embedded board DTB
  make-flash-image.sh           rootfs.tar -> efi.img + system-small.img + rawprogram
  run-debos.sh                  debos container entry
skills/                         these documents
out/<board>/                    artifacts: local-repo/, kernel/, rootfs.tar, UKI, flash/
```

---

## 3. Host requirements — container or native

The pipeline can run either way. `USE_NATIVE=1` selects native; default is
containers.

| Step | Needs | Container image |
|---|---|---|
| rootfs (debos) | debos ≥ 1.1.5, mmdebstrap ≥ 1.5.7, qemu-user-static | `debos-trixie:3` |
| UKI (ukify) | `systemd-ukify` (systemd ≥ 252) | `debos-trixie:3` |
| out-of-tree driver | aarch64 gcc **14.x** (kernel was built with 14.2) | `qcs6490-kmod:4` |
| image assembly | `fakeroot`, `mke2fs`, `mtools` | host (no container) |
| building a board DTB | host `dtc` only | host (no container) |

**Container mode** works on any host. `fetch-upstream.sh` builds both images once.

**Native mode** needs a host that already satisfies every version above — in
practice **Debian 13** (debos 1.1.5, systemd 257, gcc 14). Ubuntu 22.04 does not:
debos is 1.0.0, systemd 249 has no `ukify`, cross gcc is 11.

```bash
# Debian 13 host
sudo apt install debos mmdebstrap systemd-ukify gcc-aarch64-linux-gnu \
     binutils-aarch64-linux-gnu qemu-user-static binfmt-support \
     fakeroot mke2fs-tools mtools dosfstools e2fsprogs xmlstarlet \
     python3-defusedxml python3-jsonschema python3-pexpect \
     ca-certificates curl git make bc flex bison libelf-dev libssl-dev

USE_NATIVE=1 ./build-firmware.sh
USE_NATIVE=1 ./tools/build-kmods.sh quectel-pi-h1 yt6801
```

Native-mode gotchas:

- On an **ARM64 host** set `CROSS_COMPILE=` — builds are then fully native and
  substantially faster; no cross packages needed.
- mmdebstrap still wants root; run the rootfs stage with `sudo`, but keep the
  image-assembly stage on `fakeroot` only (it must not run as real root).
- `run-debos.sh` validates the `debos` binary's ELF magic, because a `.deb`
  archive accidentally installed as `debos` produces the confusing error
  `syntax error near unexpected token 'newline'`.

## 4. Host packages (both modes)

```bash
sudo apt install -y docker.io qdl adb fakeroot \
  mke2fs-tools mtools fdtput dtc
```

- `qdl` >= 2.1 (verified with `v2.7-44-ga00d81b`)
- No root needed for image assembly (**but `fakeroot` is mandatory** — pitfall 3)
- Disk: ~15 GB free per build (rootfs.tar ~5 GB + system.img)

---

## 5. One-shot build

```bash
cd QCS6490-LE2.1-Debian-SDK
./build-firmware.sh                 # defaults: gnome desktop
VARIANT=console ./build-firmware.sh # smaller, use this to iterate fast
```

Six stages, all in `build-firmware.sh`:

| Stage | Action | Output |
|---|---|---|
| 1/6 | kernel deb, skipped when its input hash matches the `kernel` stamp | `out/<board>/local-repo/linux-image-*`, `linux-headers-*` |
| 2/6 | one deb per `boards/<board>/kmods/*.conf` | `out/<board>/local-repo/<board>-kmod-*.deb` |
| 3/6 | chip firmware + `boards/<board>/rootfs/` | `out/<board>/local-repo/<vendor>_*.deb` |
| 4/6 | `repo_index`, then assert `Packages` lists `linux-image-$KVER` at `$KDEBVER` | `out/<board>/local-repo/Packages` |
| 5/6 | full: debos builds the rootfs and writes `rootfs.stamp` (hash of recipes, variant, apt mode). Incremental, when the stamp matches: `tools/update-rootfs.sh` reinstalls only the local-repo debs into the existing tar (~3.5 min instead of a full debos run; verified 2026-12-17, `log/2026-12-17-incremental-rootfs/`) | `out/<board>/rootfs.tar` |
| 6/6 | `ukify` wraps kernel + initrd + board DTB, then FAT/ext4 images | `out/<board>/<UKI_NAME>`, `out/<board>/flash/*` |

Available knobs:

```bash
FORCE_KERNEL=1              # rebuild the kernel deb even when its input hash matches
FORCE_ROOTFS=1              # full debos rootfs even if rootfs.stamp matches
FORCE_ALL=1                 # ignore every stamp (stage 5 still updates the tar)
STAMPS_ONLY=1               # print each component's input hash + fresh/stale, then exit
VARIANT=gnome|console|minimal|xfce|weston|weston-multimedia
DEBIAN_MODE=rolling|pinned  # live mirrors vs snapshot.debian.org (rootfs-update)
SNAPSHOT=20261001T000000Z   # read only when pinned
OUT=out/<board>             # artifact dir (per board, not shared)
USE_NATIVE=1                # host debos/ukify/cross-gcc instead of containers
DEBOS_IMAGE=debos-trixie:3   # rootfs/UKI container, from tools/lib.sh
SYSTEM_GIB=10               # system.img size (rootfs + headroom)
JOBS=32                     # kernel build parallelism
```

`VARIANT=gnome` adds ~1.8 GB and roughly doubles build time versus `console`.

---

## 5a. When you must change the kernel itself

The kernel is always ours: stage 1 builds it from the `meta-qcom` pin + local
patches and publishes `linux-image` / `linux-headers` debs (`kernel-build`).
There is no QLI kernel in the image, so "patch the kernel" is a normal build —
the Debian revision is bumped once, in the commit that lands it (§5b).

```
boards/<board>/kernel/patches/*.patch          git-tracked diffs against the tag
boards/<board>/kernel/board.config              config fragment
boards/<board>/board.env  KERNEL_FILES/…/BOARD_KERNEL_REV
tools/build-kernel-deb.sh                        clone -> patch -> config -> deb
out/<board>/kernel/{src,obj}                    clone + objects (gitignored)
```

```bash
# a patch/fragment/DTS change is caught by the stage-1 input hash, so no version
# bump is needed to see it; BOARD_KERNEL_REV moves only in the landing commit
CLONE_ONLY=1  ./tools/build-kernel-deb.sh <board>   # do the patches still apply?
CONFIG_ONLY=1 ./tools/build-kernel-deb.sh <board>   # config merge + kernelrelease
./build-firmware.sh <board>                        # everything (hours)
```

**Rebuild everything, not just `Image`.** The msm driver is a module
(`CONFIG_DRM_MSM=m`), so `dsi_bind` lives in `msm.ko`, not in `vmlinuz`. A build
that compiles only `Image` while copying `.ko` files from the QLI package
produces a kernel in which **the patch is not present at all** — and it boots,
which makes it look like the patch did not work rather than like it was never
compiled. Verify with:

```bash
aarch64-linux-gnu-nm out/<board>/kernel/obj/vmlinux | grep -w dsi_bind   # empty
find out/<board>/kernel -name msm.ko -exec aarch64-linux-gnu-nm {} \; | grep dsi_bind
```

`build-kernel-deb.sh` therefore runs `bindeb-pkg` (Image + modules + dtbs, then
the Debian packaging), which produces `linux-image` (vmlinuz, every `.ko`,
DTBs), `linux-headers` (the layout the QLI headers package ships: `include/`,
`arch/arm64/include/`, `scripts/`, `Makefile`, `Module.symvers`) and
`linux-libc-dev` — the last one is deliberately **not** published to the local
repo, the Debian one is used.

The configuration is no longer taken from the QLI package. `build-kernel-deb.sh`
merges the same fragments `qcom-deb-images` uses and then the board's own; see
`kernel-build §2` for the order. Every fragment option that fails to survive is
reported in `out/<board>/kernel/dropped-fragments.txt`, and
`out/<board>/kernel/config-diff.txt` shows the diff against the QLI `.config`
when one is available under `out/<board>/flash/rootfs/boot/`.

**Do not hand-edit the kernel tree with `sed`/`python`.** The clone is reset and
re-fetched on every run, so an edit that is not a patch file simply vanishes. A
patch that no longer applies fails loudly (`CLONE_ONLY=1` is the cheap way to
find out) instead of silently producing a kernel that does not contain your
change.

---

## 5b. Stamps: what triggers a rebuild, and when versions move

Each stage hashes its inputs and compares them with a stamp in
`out/<board>/stamps/`; it rebuilds only when the hash changed, and writes the
stamp only after the build succeeded. One stamp per component: `kernel`,
`kmod-<driver>`, `vendor`, `rootfs-pkgs`, `images`. A new `kernel` hash also
invalidates every `kmod-*` stamp, because the kernel stamp is their input.

```bash
STAMPS_ONLY=1 ./build-firmware.sh <board>   # every component's hash + fresh/stale and the stage-5 path, no docker/debos
FORCE_ALL=1   ./build-firmware.sh <board>   # ignore all stamps (stage 5 stays incremental)
```

The incremental path needs no network: it refreshes only the local apt source
(`apt-get update` with `Dir::Etc::sourcelist=…/apt-local-repo.sources`) and, in
place of the recipe's closing `apt-get update`, deletes that source file and its
`/var/lib/apt/lists` entries. A dependency the local repo cannot satisfy is the
one case that falls back to a full `apt-get update` (warned, retried once).
Both tar producers write `out/<board>/rootfs.tar.id`, and the `images` stamp
hashes that file instead of the tar's size+mtime. The vendor deb is looked up
through the repo index (`Packages:` / `Filename:`) rather than a rebuilt name,
and `inputs_hash` ignores editor junk (`*.swp *~ *.orig *.rej .#*`).

**Versions move only in the commit that lands the change.** `BOARD_KERNEL_REV`,
`VENDOR_VER` and the kmod deb versions are bumped once, with the patch /
firmware / driver they belong to — not per local try. The stamps already detect
the edited input by content, and stage 5 installs the local repo's exact
versions (`--reinstall --allow-downgrades`), so a same-version rebuild still
reaches `rootfs.tar` and the images; bumping every iteration only churns
versions. The one exception is a **running board**: apt will not replace an
installed package with an equal version, so a same-version deb needs `dpkg -i`
or a reflash.

---

## 6. PITFALLS

### Pitfall 1 — debos overlay paths resolve relative to the recipe

`overlays/dtb-loader` lives in the upstream repo. If your recipe sits anywhere
else, debos fails at run stage (a `--dry-run` will *not* catch this):

```
Overlaying /recipes/overlays/dtb-loader on ...
Action failed: lstat /recipes/overlays/dtb-loader: no such file or directory
```

⇒ Keep the recipes in `debian/recipes/` and let `build-firmware.sh` stage them
into `debian/qcom-deb-images/debos-recipes/` on every run.
Also: the vendor snapshot in `deploy/vendor/` was **incomplete** (missing
`overlays/` and `local-debs/`) — always vendor the full clone.

### Pitfall 2 — UKI must be built with the arm64 PE stub

The build container is amd64, so `ukify` defaults to `linuxx64.efi.stub` and
produces a UKI with PE machine `0x8664`. An AArch64 UEFI cannot execute it: the
board **reset-loops with zero kernel log** (serial shows only PBL/UEFI).

```
$ python3 -c "import struct;d=open('out/linux-quectel-pi-h1.efi','rb').read();
  pe=struct.unpack('<I',d[0x3c:0x40])[0];print(hex(struct.unpack('<H',d[pe+4:pe+6])[0]))"
0x8664     # wrong - board will not boot
0xaa64     # correct
```

⇒ `make-uki.sh` passes `--stub .../linuxaa64.efi.stub` explicitly and **exits
non-zero if the resulting PE machine is not `aa64`**.

### Pitfall 3 — image assembly must run inside `fakeroot`

`rootfs.tar` contains `root:root` ownership and setuid bits (`/usr/bin/sudo` is
4755). Extracting with `tar --numeric-owner` as a normal user silently fails to
chown, so every file becomes uid 1000. The resulting image boots into
**emergency mode** with a wall of mount failures
(`dev-hugepages`, `dev-mqueue`, `run-lock`, `sys-kernel-debug`, `tmp.mount`) plus
`systemd-remount-fs.service failed`.

⇒ extract, edit, `depmod` and `mke2fs -d` must all happen in **one** `fakeroot`
session (fake ownership state is per-process-tree). `tools/make-flash-image.sh`
does exactly this and prints a verification line:

```
User:     0   Group:     0   Mode:  04755     # /usr/bin/sudo, must look like this
```

If you see `User: 1000`, the image is wrong — do not flash it.

### Pitfall 4 — kernel DTB vs board DTB

The board's `dtb_a` partition holds the *vendor 6.6* device tree. Feeding it to
the 7.2 kernel crashes at 7.9 s writing audio clock registers
(`lpass_audio_cc_sc7280_probe` → synchronous external abort → SError panic).

⇒ Embed a 7.2-compatible DTB **inside the UKI** (`.dtb` section,
`ukify --devicetree`). The kernel prefers it over `dtb_a`. Current baseline:
`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`, listed in
`KERNEL_DTS`, copied into `arch/arm64/boot/dts/qcom/` and registered in its
Makefile by `tools/build-kernel-deb.sh`; `tools/make-uki.sh` then embeds it from
`usr/lib/linux-image-$KVER/` inside the rootfs.

### Pitfall 5 — `console=` ordering decides where the login prompt lives

Linux takes the **last** `console=` as `/dev/console`. With
`console=ttyMSM0 console=tty0` systemd puts its console on HDMI, so the serial
port shows kernel logs only and typing does nothing. The error message misleads:

```
Cannot open access to console, the root account is locked.
```

⇒ Use `console=tty0 console=ttyMSM0,115200n8` (serial last = primary).

### Pitfall 6 — debos container tag

`debos-trixie:2` and `:3` have identical `debos`/`mmdebstrap` (1.1.5 / 1.5.7) but
**`:2` lacks `systemd-ukify`**. Use `:3`.

---

## 7. Rebuilding a single stage

| Change | Rebuild | Time |
|---|---|---|
| DTB only | `build-firmware.sh` (the DTS hash changes, so stage 1 rebuilds), reflash **efi only** | ~1 h + ~1 min |
| Kernel modules (out-of-tree) | `build-kmods.sh` + `build-firmware.sh`, reflash **system** | ~40 min |
| Desktop packages | full `build-firmware.sh` | 40-60 min |
| Kernel pin (`META_QCOM_TAG`) | `fetch-upstream.sh` + full build | hours |

Because the DTB is inside the UKI (512 MiB FAT), DTB iteration does **not**
require rebuilding `system.img` — but the DTB now comes from the kernel package,
so the kernel deb has to be rebuilt first.

---

## 8. Build verification

```bash
# the rootfs carries the kernel this SDK built, not the QLI one
tar -tf out/<board>/rootfs.tar | grep vmlinuz
# expect: ./boot/vmlinuz-7.2.0-qcom-next-20260826

# UKI architecture
python3 -c "import struct;d=open('out/<board>/linux-quectel-pi-h1.efi','rb').read();\
pe=struct.unpack('<I',d[0x3c:0x40])[0];print('PE=0x%04x'%struct.unpack('<H',d[pe+4:pe+6])[0])"
# expect: PE=0xaa64

# UKI sections must include .dtb
# image ownership must be root
debugfs -R "stat /usr/bin/sudo" out/<board>/flash/system-small.img | grep -E "User:|Mode:"
# expect: User: 0 ... Mode: 04755
```

---

## 9. Yocto (QLI image) side — not part of this SDK

This SDK is Debian-only: it tracks no Yocto layer of its own. Building a QLI
image is a separate exercise on the gitignored upstream clones:

```bash
cd le2.1/ws
export PATH="$HOME/.local/bin:$PATH"
kas build meta-qcom/ci/qcs6490-rb3gen2-core-kit.yml
```

Dry-run validated: 6307 tasks resolve. Note this produces a **QLI/Yocto** image,
not Debian, and its kernel `uname -r` is plain `7.2.0` — modules from it will not
load on the Debian kernel (see `skills/kmod-integrate/SKILL.md` §0).
