---
name: vendor-packaging
description: >-
  The one channel for board resources in this SDK: a .deb in
  out/<board>/local-repo, published with repo_put and installed by the rootfs
  build through the recipe's local apt repository (aptlocalrepo). Covers the
  producers (kernel deb, one deb per boards/<board>/kmods/*.conf, vendor deb
  with FIRMWARE_FILES + boards/<board>/rootfs/, separate btrfs-only deb) and
  why copying files into the rootfs, using a debos overlay, or the retired
  out/kmod directory is forbidden. Use when adding a driver, a chip firmware blob or a systemd unit to
  the image, or when asked "how does this .ko / .bin get in", "加驱动", "固件怎么
  进镜像".
---

# vendor-packaging: vendor resources are debs in the local apt repo

Read [modularity](../modularity/SKILL.md) first: one authoritative producer per
resource, published only through `repo_put`.

One channel, no exceptions. Anything that is not a plain Debian package coming
from the Debian or QLI mirrors is built into a `.deb` here, published into
`out/<board>/local-repo/`, and installed by debos through the recipe's
`aptlocalrepo` hook.

Forbidden, in every case:

- `cp`/`install` into `out/<board>/flash/rootfs/` (or any other post-build
  copy). It bypasses ownership, `depmod`, dependency tracking and leaves no
  record of what the image is supposed to contain.
- A debos overlay per file. The overlay mechanism is for boot-chain tweaks, not
  for shipping vendor blobs.
- The retired `out/kmod` directory. It was a second channel with different
  ownership and no `Depends:`; it no longer exists. `make-flash-image.sh` does
  not install modules any more.

## 1. The producers

| Producer | Script | Package | Contents |
|---|---|---|---|
| kernel | `tools/build-kernel-deb.sh <board>` | `linux-image-$KVER`, `linux-headers-$KVER` | `vmlinuz`, **every** module, DTBs, headers (`linux-libc-dev` deliberately not published) |
| driver | `tools/build-kmods.sh <board> [name…]` | `<board>-kmod-<module>` | one out-of-tree module per `boards/<board>/kmods/<name>.conf` |
| vendor | `tools/build-vendor-debs.sh <board>` | `$VENDOR_PKG` (`quectel-pi-h1-vendor`) | `FIRMWARE_FILES` → `/lib/firmware/`, plus everything under `boards/<board>/rootfs/`; optional `PREBUILT_DEBS_DIR` debs are published unchanged |
| btrfs-only | `tools/build-vendor-debs.sh <board>` | `$BTRFS_PKG` (`quectel-pi-h1-snapctl`) | `boards/<board>/rootfs-btrfs/` (`BTRFS_ROOTFS_DIR`), built only when `ROOTFS_FS=btrfs` |

`build-firmware.sh <board>` runs those producers in order, then `repo_index`,
then the rootfs. Running them by hand is fine and is how you iterate; the
order matters because each later package `Depends:` on the kernel at exactly
`$KDEBVER`.

**Keep coupled features in their own `.deb`.** A self-contained feature with
its own scripts, units and hooks should be a separate package that can be
installed, upgraded and removed as a unit (conditionally by `ROOTFS_FS` when it
is filesystem specific), not folded into the vendor deb and not scattered into
the board `rootfs/` overlay. The btrfs-only `$BTRFS_PKG` below is the reference
case.

## 2. Publishing — `repo_put`

Every producer ends with `repo_put <deb>…` (`tools/lib.sh`), never with a bare
`cp`:

```bash
# what every producer ends with; the deb may already be in $REPO
repo_put out/<board>/local-repo/quectel-pi-h1-vendor_2_arm64.deb
```

`repo_put` deletes every older deb of the same **package name** in `$REPO`,
copies the new one in, and regenerates the index. Both halves matter:

- stale revisions cannot accumulate and confuse apt's candidate selection;
- a `file://` source without a `Packages` index is silently dropped by
  `apt-get update`, so a missing index fails much later, in an action that looks
  unrelated.

`repo_index` = `dpkg-scanpackages --multiversion . > Packages && gzip -9kf
Packages`. `repo_packages` prints the package names for `build-firmware.sh`'s
`-t kernelpackages:` list.

## 3. Out-of-tree drivers — `boards/<board>/kmods/<name>.conf`

A descriptor is a sourced shell file:

```bash
KMOD_SRC=boards/<board>/kmods/src/yt6801
KMOD_MAKE_ARGS='KDIR=$KBUILD'     # $KBUILD = out/<board>/kernel/obj
KMOD_AUTOLOAD=yes                 # write etc/modules-load.d/<module>.conf
KMOD_ENABLED=yes                  # no = kept in the tree, never built
```

| Variable | Meaning |
|---|---|
| `KMOD_SRC` | driver source directory under `boards/<board>/kmods/src/`, relative to the SDK root |
| `KMOD_MAKE_ARGS` | make arguments; `$KBUILD` is the kernel object tree |
| `KMOD_AUTOLOAD` | `yes` installs `/etc/modules-load.d/<module>.conf` |
| `KMOD_ENABLED` | `no` skips the driver (the directory list is the build list) |

Package layout, all fixed by the script:

```
lib/modules/$KVER/updates/<module>.ko      (not stripped: BTF matches the kernel we built)
etc/modules-load.d/<module>.conf           when KMOD_AUTOLOAD=yes
DEBIAN/control      Depends: linux-image-$KVER (= $KDEBVER)
DEBIAN/postinst     depmod -a $KVER  (failure tolerated: the module dir may be empty)
```

The script builds out of a copy under `out/<board>/kmod-build/<name>` so the
tracked sources stay clean, inside `$KMOD_IMAGE` as the calling uid, against
`out/<board>/kernel/{src,obj}` mounted at their own paths. It refuses to run
without a kernel object tree and points at `tools/build-kernel-deb.sh` — a
module built against any other kernel has the wrong vermagic and does not load.

vermagic is checked before packaging (`modinfo -F vermagic` must start with
`"$KVER "`); the build fails rather than shipping a module the board rejects
with `module verification failed` or `disagrees about version of symbol`.

## 4. Chip firmware and board files — the vendor deb

```bash
# boards/<board>/board.env
VENDOR_PKG=quectel-pi-h1-vendor
VENDOR_VER=2
FIRMWARE_FILES="
boards/quectel-pi-h1/firmware/LT9611UXD.bin
boards/quectel-pi-h1/firmware/lt9611uxc_fw.bin
"
```

- `FIRMWARE_FILES` are copied to `/lib/firmware/` under their base name, which
  must be what `request_firmware()` asks for. One file per blob, under
  `boards/<board>/firmware/`.
- `boards/<board>/rootfs/` is copied **verbatim** to `/` — systemd units in
  `etc/systemd/system/`, their `multi-user.target.wants/` symlinks (relative on
  purpose), `/etc` snippets. `cp -a` keeps symlinks as symlinks and
  `dpkg-deb --root-owner-group` makes the result `root/root`; the script also
  normalises modes (`chmod -R go-w`) so the build host's umask cannot leak into
  the image.
- `boards/<board>/rootfs-btrfs/` (`BTRFS_ROOTFS_DIR`) is **not** part of the
  vendor deb: `build-vendor-debs.sh` packs it into its own package `$BTRFS_PKG`
  (version `${BTRFS_VER}+${KDEBVER}`) only when `ROOTFS_FS=btrfs`. That package
  `Depends: linux-image-$KVER (= $KDEBVER), btrfs-progs` and carries
  `Replaces`/`Breaks: $VENDOR_PKG (<< ${VENDOR_VER}+${KDEBVER})` so an
  incremental upgrade from an older vendor deb that still owned these paths
  hands ownership over cleanly. On `ext4` the package is not built, any stale
  `$REPO/${BTRFS_PKG}_*.deb` is deleted, and `build-firmware.sh` filters
  `$BTRFS_PKG` out of `KPKGS`, so ext4 images never install it (they also carry
  no `snapctl`, initramfs volume-selector hook, `quectel-pi-h1-snap-boot.service`
  or `btrfs-progs`; the recipe gates `btrfs-progs` and the initramfs `btrfs`
  module line on `rootfsfs=btrfs`). `vendor_hash` in `build-firmware.sh`
  includes `ROOTFS_FS`, `BTRFS_ROOTFS_DIR` and its contents, `BTRFS_PKG` and
  `BTRFS_VER`, so switching filesystem or editing the files rebuilds the deb.
- `Depends: linux-image-$KVER (= $KDEBVER)`, so the vendor deb cannot be
  installed against a different kernel.
- No kernel modules here any more: in-tree drivers (LT9611UXD, waveshare panel)
  are built by the kernel deb, out-of-tree ones by `build-kmods.sh`.

Debug or scratch `.bin` files must not live in those directories — everything
found is packaged.

### Prebuilt / third-party debs

`PREBUILT_DEBS_DIR` in `board.env` is optional. When set, `build-vendor-debs.sh`
requires the directory, validates every `*.deb` before any `repo_put`, then
publishes each unchanged with `repo_put` and regenerates the index;
`vendor_hash` includes the directory contents, variable value and
`PREBUILT_DEBS_REQUIRE_KERNEL` so changing them triggers stages 3 and 5.

Prebuilt packages tied to the board/kernel should depend on
`linux-image-$KVER (>= $KDEBVER-at-build)`. The validator accepts that package
name with a bare name or any version constraint (`=`, `>=`, `>>`, `<=`, `<<`)
that the current `$KDEBVER` satisfies; a wrong `KVER`, an unsatisfied
constraint or any other `linux-image-*` dependency fails fast, naming the deb
and expected package. Setting `PREBUILT_DEBS_REQUIRE_KERNEL=yes` additionally
requires every prebuilt deb to carry a `linux-image-$KVER` dependency; generic
boards may omit the flag. Because the constraint is a floor, bumping
`BOARD_KERNEL_REV` alone does not require rebuilding the prebuilt deb; rebuild
it only when `KVER` changes or when a kernel ABI change breaks the existing
module. Their version and filename should encode the kernel/board revision at
build time (for example
`camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb`). A
future fixed build of the same package should use a higher Debian version so
apt upgrades to it normally.

## 5. What the recipe does with the repo

`debian/recipes/rootfs.yaml`, after the kernel packages and before the desktop
packages:

```yaml
{{- if ne $aptlocalrepo "none" }}
  - action: run
    description: Setup bind mount of local APT repository
    ...
mount --bind {{$aptlocalrepo}} "${ROOTDIR}/media/apt-local-repo"
# then /etc/apt/sources.list.d/apt-local-repo.sources (Trusted: yes) and
# /etc/apt/preferences.d/local-kernel.pref (Pin-Priority: -1 for kernels)
```

`build-firmware.sh` passes `aptlocalrepo:/recipes/out/<board>/local-repo` in
container mode, or the host absolute path with `USE_NATIVE=1`, and lists every
package in the repo through `-t kernelpackages:` (the name is historical: it is
now "every local deb", kernel first).

The local repo is a **build-time** bind mount. It is not a source on the booted
board, so `apt upgrade` there cannot install a newer vendor deb — that is
reflash territory, see `rootfs-update §3`.

## 6. Acceptance criteria

| Check | Command | Expected |
|---|---|---|
| ownership | `dpkg-deb -c out/<board>/local-repo/*.deb \| grep -v 'root/root'` | no output |
| symlinks kept | `dpkg-deb -c out/<board>/local-repo/*vendor.deb \| grep '^l'` | the `multi-user.target.wants` links, still relative |
| kernel dep | `dpkg-deb -I out/<board>/local-repo/*.deb \| grep Depends` | `linux-image-$KVER` (`= $KDEBVER` for kmod/vendor debs; `>=` or bare allowed for prebuilt debs) |
| index fresh | `grep -c '^Package:' out/<board>/local-repo/Packages` | equals the number of debs |
| no stray copies | `git grep -n 'install .*\.ko' -- build-firmware.sh tools/make-flash-image.sh` | no output |
| in the image | `dpkg -l 'quectel-pi-h1-*'` on the board | vendor + kmod debs `ii` (plus `quectel-pi-h1-snapctl` on btrfs only) |
| btrfs-only deb | `dpkg-deb -c out/<board>/local-repo/quectel-pi-h1-snapctl_*.deb` | the 7 snapctl/snap-boot entries, no firmware dir; absent on ext4 builds |
| loaded at boot | `lsmod \| grep yt6801`, `depmod -n` | present, no manual `modprobe` |
