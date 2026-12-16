---
name: vendor-packaging
description: >-
  How board-level vendor resources reach the Debian image: build them into a
  .deb and let the rootfs build install it through the recipe's local apt
  repository (aptlocalrepo). Covers which resources take this path (in-tree
  kernel modules and chip firmware that the QLI kernel package does not ship),
  which take the existing out/kmod channel instead (out-of-tree drivers from
  build-kmods.sh), and why copying files into the rootfs after the build or
  inventing a debos overlay is forbidden. Use when adding a driver or firmware
  file to the image, or when asked "how does this .ko / .bin get in".
---

# vendor-packaging: vendor resources go in as packages, not as copied files

This is the rule. Read it before adding anything to the image that is not a
regular Debian package.

---

## 1. The two supported channels — pick one, never invent a third

| Resource | Channel | Mechanism |
|---|---|---|
| in-tree kernel modules (built in `le2.1/kernel`, e.g. `lontium_lt9611uxd.ko`) | **deb → local apt repo** | `tools/build-vendor-debs.sh` + recipe `aptlocalrepo` |
| chip firmware (e.g. `LT9611UXD.bin`) | **deb → local apt repo** | same package, same pass |
| out-of-tree vendor drivers (`tools/build-kmods.sh`, e.g. `yt6801`) | `out/kmod/<module>/` | `make-flash-image.sh` installs to `updates/`, writes `modules-load.d`, runs `depmod` |

Both channels end with the file present in the image and loaded at boot. The
difference is who owns the install: a package (deb) or the image builder
(`out/kmod`). Do not hand-copy `.ko` or `.bin` files into `out/flash/rootfs/`,
and do not create a debos overlay for them — those two habits are exactly what
this skill exists to stop. Both bypass ownership, `depmod`, dependency
tracking, and leave no record of what the image should contain.

## 2. The deb channel

### 2.1 Inputs

```
boards/<board>/kmods.conf     one .ko file per line, path relative to le2.1/kernel
le2.1/meta-quectel/recipes-quectel/gpu-drm/files/<chip>-firmware/*.bin
                              chip firmware, filename must match request_firmware()
```

`kmods.conf` lines are **paths to `.ko` files**, not module names and not `.c`
sources — `tools/build-vendor-debs.sh` reads the first column as a path and
obtains the module name with `modinfo -F name`. A module name or a `.c` path
there dies with "missing <path> (build it in le2.1/kernel first)".

**Chip firmware lives next to its driver**, in that chip's own subdirectory
(`files/lt9611uxd-firmware/LT9611UXD.bin`, `files/lt9611uxc-firmware/lt9611uxc_fw.bin`).
The same file backs both channels: the Yocto recipe's `SRC_URI` and
`build-vendor-debs.sh`'s `FW_GLOB`, so there is exactly one copy per blob and it
cannot drift between build systems. The script packs every `*-firmware/*.bin`
it finds into `/lib/firmware/`; keep debug or unrelated `.bin` files out of
those directories.

There is no top-level `firmware/` directory. Board DTS files belong to the board
(`boards/<board>/`), firmware belongs to the chip — putting either in a shared
`firmware/` bucket is what made the layout ambiguous before.

### 2.2 Build the package

```bash
./tools/build-vendor-debs.sh            # -> out/local-repo/<pkg>_<ver>_arm64.deb
```

Host requirements: `dpkg-deb`, `dpkg-scanpackages` (dpkg-dev), `fakeroot`,
`modinfo` (kmod), and `aarch64-linux-gnu-objcopy` (binutils-aarch64-linux-gnu).
Without the cross objcopy the `.BTF` strip step fails, and the error you get is
not obviously about toolchains.

The package also carries a `Packages` index next to the `.deb`; apt cannot use a
`file://` source without it, and a missing index fails the build much later at
an unrelated-looking action.

What the package contains and why:

- modules under `/lib/modules/<kver>/updates/`, the LE2.1/Yocto convention
  Debian honours and which takes priority over `kernel/`
- `/etc/modules-load.d/<module>.conf` so it loads at boot
- firmware under `/lib/firmware/`, named after the chip
- `Depends: linux-image-<kver>` so it cannot be installed against another kernel
- `postinst` runs `depmod -a <kver>`
- `.BTF` is stripped from the module: QLI's kernel rejects a module built
  against the Yocto tree with `failed to validate module BTF: -22`

Ownership is fixed at build time by `dpkg-deb --root-owner-group`; never rely on
`chown` in a later stage.

### 2.3 Install it from the recipe

The recipe already has the hook, it just has to be enabled:

```yaml
{{- if ne $aptlocalrepo "none" }}
  - action: apt
    description: Install vendor drivers and chip firmware (local apt repo)
    recommends: false
    packages:
      - quectel-pi-h1-vendor
{{- end }}
```

`tools/run-debos.sh` mounts the SDK at `/recipes`, so `build-firmware.sh` passes
`aptlocalrepo:/recipes/out/local-repo` (container) or the host absolute path
when `USE_NATIVE=1`.

The `apt action` must run **after** the kernel package is installed, otherwise
the `Depends:` cannot be satisfied.

## 3. The out/kmod channel (out-of-tree drivers only)

`tools/build-kmods.sh <drv>` compiles a third-party tree into `out/kmod/<drv>/`.
`tools/make-flash-image.sh` then installs every `out/kmod/*/*.ko` into
`lib/modules/<kver>/updates/`, writes `modules-load.d/<name>.conf` when the file
matches its directory name, and runs `depmod`.

The directory name MUST be the module name (`lontium_lt9611uxd`), not the file
base name, or autoload is skipped silently. This channel exists for trees the
kernel does not build; do not use it for modules that already build inside
`le2.1/kernel`.

## 4. Checklist

- [ ] resource is either in `boards/<board>/kmods.conf` + a
      `gpu-drm/files/<chip>-firmware/*.bin` (deb) or produced by
      `build-kmods.sh` (`out/kmod`)
- [ ] `./tools/build-vendor-debs.sh` produces the package, `dpkg-deb -c` shows
      files owned by `root/root`
- [ ] recipe installs it only when `aptlocalrepo` is set, after the kernel
- [ ] no `install`/`cp`/`chown` of `.ko` or `.bin` in `build-firmware.sh`,
      `make-flash-image.sh` or any debos overlay
- [ ] after flashing: `depmod -n` lists the module, `modules.alias` has an entry,
      and the device probes at boot with no manual `modprobe`
