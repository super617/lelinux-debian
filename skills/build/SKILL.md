---
name: build
description: >-
  Build Debian firmware whose kernel comes from a pinned Qualcomm Linux (LE/QLI)
  release: rootfs, arm64 UKI with an embedded board DTB, and the flash assets.
  Covers LE/QLI version pinning (read LINUX_VERSION/SRCREV from meta-qcom, then
  pin concrete Debian packages instead of the rolling metapackage) and the
  measured pitfalls: x86 UKI stub, fakeroot ownership, vendor DTB vs kernel
  version, console= ordering. Use when asked to "build the Debian image",
  "build the firmware", "rebuild rootfs/UKI", or "which kernel does LE 2.1 use".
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

| Item | Value | Where it comes from |
|---|---|---|
| `meta-qcom` tag | `qli-2.1.1` = `b094cfc` (2026-10-01) | `le2.1/meta-qcom` |
| Kernel version | **7.2** | `recipes-kernel/linux/linux-qcom-next_git.bb:13` `LINUX_VERSION ?= "7.2"` |
| Kernel SRCREV | `d49c3386...` = tag `qcom-next-7.2-20260826` | same file `:22` |
| QLI apt snapshot | `20261001T000000Z` | `deb.debusine.qualcomm.com` |
| Debian package | `linux-image-7.2.0-qcom-next-20260826` | snapshot `Packages` |

**The critical trap**: `linux-image-qcom-next` is a **rolling metapackage**.
What it resolves to changes over time even inside one snapshot. On 2026-12-11 it
resolved to `7.3.0-rc2+...20260930`, which is *not* the 2.1 kernel. You must pin
the real package names:

```bash
KVER_PKG=linux-image-7.2.0-qcom-next-20260826,linux-headers-7.2.0-qcom-next-20260826
```

Resolved metapackage per snapshot (measured):

| Snapshot | `linux-image-qcom-next` resolves to | Is it 2.1? |
|---|---|---|
| `20261001T000000Z` | `7.2.0+20260826` | **yes** |
| `20261101T000000Z` | `7.3.0+git20261030` | no |
| `20261201T000000Z` | `7.4.0~rc3+git20261124` | no |

---

## 2. Layout

```
build-firmware.sh               one-shot: rootfs -> UKI -> flash assets
debian/
  qcom-deb-images/              upstream debos recipes (full clone required)
    debos-recipes/
      rootfs-quectel-pi-h1.yaml          our recipe (snapshot + 7.2 kernel pinned)
      qualcomm-linux-debian-rootfs-variant.yaml   desktop package lists
      overlays/                   dtb-loader etc. (REQUIRED, see pitfall 1)
  quectel-pi-h1/
    make-uki.sh                   builds arm64 UKI with embedded DTB
    hw/linuxaa64.efi.stub         arm64 PE stub, auto-downloaded (pitfall 2)
le2.1/
  meta-qcom/                    qli-2.1.1
  kernel/                       qcom-next-7.2-20260826
  ws/                           full kas layer stack, pinned to base.lock.yml
  meta-quectel/                 vendor layer: conf/layer.conf + eth-pcie-drv
                                recipes and their sources under files/
firmware/                       board DTB baseline used inside the UKI
tools/
  run-debos.sh                  debos container entry
  make-flash-image.sh           rootfs.tar -> efi.img + system.img + rawprogram
  build-kmods.sh                out-of-tree driver build
  Dockerfile.debos              debos build container
  Dockerfile.kmod               cross-toolchain container (gcc 14.2)
skills/                         these documents
```

---

## 3. Host requirements — container or native

The pipeline can run either way. `USE_NATIVE=1` selects native; default is
containers.

| Step | Needs | Container image |
|---|---|---|
| rootfs (debos) | debos ≥ 1.1.5, mmdebstrap ≥ 1.5.7, qemu-user-static | `debos-trixie:3` |
| UKI (ukify) | `systemd-ukify` (systemd ≥ 252) | `debos-trixie:3` |
| out-of-tree driver | aarch64 gcc **14.x** (kernel was built with 14.2) | `qcs6490-kmod:1` |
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
USE_NATIVE=1 ./tools/build-kmods.sh yt6801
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

Four stages:

| Stage | Action | Output |
|---|---|---|
| 1/4 | debos builds rootfs (Debian 13 + QLI packages) | `out/rootfs.tar` |
| 2/4 | extract `./boot` and `os-release` | `out/rootfs-x/` |
| 3/4 | `ukify` wraps kernel+initrd+DTB into a UKI | `out/linux-quectel-pi-h1.efi` |
| 4/4 | assemble FAT + ext4 images and rawprogram XML | `out/flash/*` |

Available knobs:

```bash
SNAPSHOT=20261001T000000Z   # QLI apt snapshot
KVER_PKG=linux-image-...    # kernel packages to pin
VARIANT=gnome|console|minimal|xfce|weston|weston-multimedia
OUT=out                     # artifact dir
SYSTEM_GIB=10               # system.img size (rootfs + headroom)
```

`VARIANT=gnome` adds ~1.8 GB and roughly doubles build time versus `console`.

---

## 5a. When you must change the kernel itself

The QLI kernel is a prebuilt apt package — there is no source in the rootfs and
`build-firmware.sh` never compiles it. For board features that need a change,
rebuild the kernel and ship it as your own deb. Source is never kept in the tree;
it is cloned at build time.

```
le2.1/meta-quectel/recipes-kernel/linux/files/*.patch     git-tracked patches
out/kernel-build/                                        clone target (gitignored)
```

```bash
# 1. clone @ the exact tag QLI built, apply every patch, build, pack deb
./tools/build-kernel-deb.sh        # ~2-2.5 h on 32 threads (Image + modules + dtbs)

# CLONE_ONLY=1 applies the patches and stops, for checking whether they still
# apply against a newer tag without paying for a full build:
CLONE_ONLY=1 ./tools/build-kernel-deb.sh

# 2. build the image; apt picks the higher +quectel1 version from out/local-repo
KVER_PKG="linux-image-7.2.0-qcom-next-20260826,linux-headers-7.2.0-qcom-next-20260826" \
  ./build-firmware.sh
```

**Rebuild everything, not just `Image`.** The msm driver is a module
(`CONFIG_DRM_MSM=m`), so `dsi_bind` lives in `msm.ko`, not in `vmlinuz`. A build
that compiles only `Image` while copying `.ko` files from the QLI package
produces a kernel in which **the patch is not present at all** — and it boots,
which makes it look like the patch did not work rather than like it was never
compiled. Verify with:

```bash
aarch64-linux-gnu-nm out/kernel-build/vmlinux | grep -w dsi_bind   # empty
nm <pkg>/lib/modules/<ver>/kernel/drivers/gpu/drm/msm/msm.ko | grep dsi_bind
```

`build-kernel-deb.sh` therefore runs `make Image modules dtbs`, installs the
modules with `modules_install`, installs DTBs with `dtbs_install`, and copies
`include/`, `arch/arm64/include/`, `scripts/`, `Makefile` and `Module.symvers`
into the headers package — the same layout the QLI `linux-headers` package ships.
Nothing is taken from the QLI package except `/boot/config-<ver>`, which is the
configuration baseline (it is what Yocto's defconfig + `prune.config` +
`qcom.config` merge produces, so the ABI matches what the board already runs).

The upstream procedure is documented in the `qcom-kernel-qcom-next-build` skill:
clone `qualcomm-linux/kernel`, run `make defconfig`, merge
`arch/arm64/configs/prune.config` and `arch/arm64/configs/qcom.config` with
`scripts/kconfig/merge_config.sh`, then `make Image dtbs modules`. This SDK does
not re-merge those fragments; it uses the merged `.config` from the QLI package,
which is that same result and cannot drift from what the board already boots.
Use the fragment route only when building a configuration QLI never shipped.

**Do not hand-edit the kernel tree with `sed`/`python`.** The clone is thrown
away and re-fetched, so an edit that is not a patch file simply vanishes. A
patch that no longer applies fails loudly (`CLONE_ONLY=1` is the cheap way to
find out) instead of silently producing a kernel that does not contain your
change.

---

## 6. PITFALLS

### Pitfall 1 — debos overlay paths resolve relative to the recipe

`overlays/dtb-loader` lives in the upstream repo. If your recipe sits anywhere
else, debos fails at run stage (a `--dry-run` will *not* catch this):

```
Overlaying /recipes/overlays/dtb-loader on ...
Action failed: lstat /recipes/overlays/dtb-loader: no such file or directory
```

⇒ Keep `rootfs-quectel-pi-h1.yaml` inside `debian/qcom-deb-images/debos-recipes/`.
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
`boards/quectel-pi-h1/qcs6490-quectel-pi-h1.dts`, copied into
`le2.1/kernel/arch/arm64/boot/dts/qcom/` by `fetch-upstream.sh` and compiled
there by `make-uki.sh`.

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
| DTB only | `make-uki.sh` + `make-flash-image.sh`, reflash **efi only** | ~1 min |
| Kernel modules | `build-kmods.sh` + `make-flash-image.sh`, reflash **system** | ~3 min |
| Desktop packages | full `build-firmware.sh` | 40-60 min |
| Kernel version pin | full `build-firmware.sh` | 40-60 min |

Because the DTB is inside the UKI (512 MiB FAT), DTB iteration does **not**
require rebuilding `system.img`.

---

## 8. Build verification

```bash
# kernel inside rootfs is the QLI 2.1 one
tar -tf out/rootfs.tar | grep vmlinuz
# expect: ./boot/vmlinuz-7.2.0-qcom-next-20260826

# UKI architecture
python3 -c "import struct;d=open('out/linux-quectel-pi-h1.efi','rb').read();\
pe=struct.unpack('<I',d[0x3c:0x40])[0];print('PE=0x%04x'%struct.unpack('<H',d[pe+4:pe+6])[0])"
# expect: PE=0xaa64

# UKI sections must include .dtb
# image ownership must be root
debugfs -R "stat /usr/bin/sudo" out/flash/system-small.img | grep -E "User:|Mode:"
# expect: User: 0 ... Mode: 04755
```

---

## 9. Yocto (QLI image) side — optional

The full LE 2.1 layer stack is checked out and pinned to `ci/base.lock.yml`:

```bash
cd le2.1/ws
export PATH="$HOME/.local/bin:$PATH"
kas build meta-qcom/ci/qcs6490-rb3gen2-core-kit.yml
```

Dry-run validated: 6307 tasks resolve. Note this produces a **QLI/Yocto** image,
not Debian, and its kernel `uname -r` is plain `7.2.0` — modules from it will not
load on the Debian kernel (see `skills/kmod-integrate-SKILL.md` §0).
