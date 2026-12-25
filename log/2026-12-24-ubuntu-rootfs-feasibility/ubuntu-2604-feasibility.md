# Ubuntu 26.04 (arm64) rootfs feasibility for QCS6490 / Quectel Pi H1

Task: evaluate whether an Ubuntu 26.04 arm64 rootfs can be added as an
independent alternative to this SDK's Debian 13 (trixie) rootfs, without
changing the Debian build path. All probes were network metadata or read-only
local commands; no image was built/flashed, no tracked SDK files were edited.
Metadata indexes were fetched into `/tmp/ubuntu2604-meta/` only.

## 1. Verified archive facts (Ubuntu 26.04 / resolute)

Commands:
```bash
curl -sS http://ports.ubuntu.com/ubuntu-ports/dists/resolute/Release
curl -sS http://ports.ubuntu.com/ubuntu-ports/dists/resolute-updates/Release
curl -sS http://ports.ubuntu.com/ubuntu-ports/dists/resolute-security/Release
curl -sS -o ... http://ports.ubuntu.com/ubuntu-ports/dists/<suite>/<comp>/binary-arm64/Packages.gz
```

Observed:
- `Suite: resolute`, `Version: 26.04`, `Codename: resolute`,
  `Date: Thu, 23 Apr 2026 17:07:15 UTC`,
  `Architectures: amd64 amd64v3 arm64 armhf i386 ppc64el riscv64 s390x`,
  `Components: main restricted universe multiverse`.
- `resolute-updates` and `resolute-security` exist (`Date: 2026-12-24`);
  `resolute-backports` and `resolute-proposed` Release return HTTP 200.
- `ubuntu-base-26.04-base-arm64.tar.gz` and `ubuntu-base-26.04.1-base-arm64.tar.gz`
  are listed under `https://cdimage.ubuntu.com/ubuntu-base/releases/26.04/release/`.
- Packages indexes for `main`, `universe`, `restricted`, `multiverse` were
  fetched (`resolute`, `-updates`, `-security`, arm64).

Key package versions from the arm64 `Packages` metadata (latest seen across
`resolute`, `resolute-updates`, `resolute-security`):

| Package | Ubuntu 26.04 version | Verified note |
|---|---|---|
| `libc6` | `2.43-2ubuntu2`; updates/security `2.43-2ubuntu2.9` | glibc 2.43 line |
| `libstdc++6` / `libgcc-s1` | `16-20260322-1ubuntu1` / `...1.1` | gcc-16 runtime |
| `libglib2.0-0t64` | `2.88.0-1` / `2.88.0-1ubuntu0.1` | Depends `libc6 (>= 2.43)` |
| `libxml2-16` | `2.15.2+dfsg-0.1ubuntu0.3` | **`libxml2` binary package is absent in resolute** |
| `libcamera0.7` | `0.7.0-1ubuntu2` | **`libcamera0.4` is absent in resolute** |
| `libcamera-tools` / `libcamera-v4l2` / `libcamera-ipa` | `0.7.0-1ubuntu2` | universe/main; depend on `libcamera0.7` |
| `gstreamer1.0-libcamera` | `0.7.0-1ubuntu2` | depends `libcamera0.7` |
| `systemd` | `259.5-0ubuntu3` / updates `259.9-0ubuntu0.1` | Depends `libc6 (>= 2.41)` |
| `systemd-boot-efi` / `systemd-ukify` | `259.5-0ubuntu3` / `259.9-0ubuntu0.1` | universe |
| `pipewire` / `pipewire-pulse` | `1.6.2-1ubuntu1.3` | main |
| `wireplumber` | `0.5.13-1ubuntu1.1` | main |
| `libspa-0.2-libcamera` | `1.6.2-1ubuntu1.3` | Depends `libcamera0.7` |
| `libspa-0.2-bluetooth` | `1.6.2-1ubuntu1.3` | main |
| `gnome-shell` | `50.1-0ubuntu1.5` | main |
| `gdm3` | `50.3-0ubuntu0.2` | main |
| `gnome-initial-setup` | `50.0-0ubuntu7.2` | main |
| `gnome-snapshot` | `50.0-0ubuntu1` | main (present) |
| `xdg-desktop-portal` | `1.21.1+ds-1ubuntu3.2` | main |
| `xdg-desktop-portal-gnome` | `50.0-0ubuntu1` | main |
| `gstreamer1.0-plugins-base` / `-good` | `1.28.2-1ubuntu0.6` / `...0.7` | main |
| `gstreamer1.0-packagekit` | `1.3.4-3ubuntu1.2` | main |
| `cups` | `2.4.16-1ubuntu1.6` | main |
| `evolution-data-server` | `3.56.2-8` | main |
| `qbootctl` | `0.2.2-1build1` | universe |
| `rmtfs` / `tqftpserv` | `1.1.1-2` / `1.1.1-1` | universe |
| `network-manager` / `wpasupplicant` / `sudo` | `1.54.3-2ubuntu3.2` / `2:2.11-0ubuntu5` / `1.9.17p2-1ubuntu3.3` | main |
| `initramfs-tools` / `dracut` / `linux-base` / `kmod` / `apparmor` | `0.151ubuntu1` / `110-11ubuntu0.1` / `4.15ubuntu5` / `34.2-2ubuntu2` / `5.0.2-...` | available |
| `ubuntu-keyring` | `2023.11.28.1build1` | main; container currently lacks it |

## 2. GLIBC_2.43 question

- Metadata confirms Ubuntu 26.04 ships glibc **2.43** (`libc6` version
  `2.43-2ubuntu2*`). By glibc's versioned-symbol convention this provides
  `GLIBC_2.43` symbols; this is inferred from package version metadata, not
  read from a downloaded Ubuntu `.deb` (per task, no package disk download).
  Marked **metadata-verified / binary-unverified**.
- Local board evidence:
  - Debian trixie rootfs `out/quectel-pi-h1/flash/rootfs/usr/lib/aarch64-linux-gnu/libc.so.6`
    is `libc6 2.41-12+deb13u6`; `strings ... | grep '^GLIBC_2.4'` shows max
    `GLIBC_2.41`.
  - The `camx-camera` deb's 291 files were scanned with `readelf -V`; max
    required symbol is `GLIBC_2.38`, none require `GLIBC_2.43`. Its executables
    (`cam-server`, `camx-v4l2-bridge`, `qmmf-cam`) need up to `GLIBC_2.38`.
  - Therefore the premise "QLI 2.1 Kodiak userland requires GLIBC_2.43" is
    **not locally independently verified** (no 2.1 Kodiak userland binaries
    were found in the SDK tree). If that external requirement is real, stock
    Debian trixie (2.41) would not satisfy it while Ubuntu 26.04 (2.43) does;
    this should be confirmed against an actual QLI 2.1 binary before relying
    on it. **Unverified on hardware/package.**

## 3. CamX / kernel / board deb compatibility

### camx-camera deb (read-only `dpkg-deb`)
```text
Package: camx-camera
Version: 1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1
Architecture: arm64
Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-20quecpih1),
         libc6, libgcc-s1, libstdc++6, libglib2.0-0t64, libxml2, libcamera0.4
```
- Exact kernel dependency matches SDK kernel deb version; as long as the same
  SDK-built kernel deb is published to the Ubuntu image's local repo, this
  part is suite-independent.
- Runtime paths are Debian/Ubuntu usrmerge-compatible (`/usr/lib/aarch64-linux-gnu`,
  `/usr/lib/firmware/qcom/qcm6490/CAMERA_ICP_170.elf` etc.); systemd units
  use `/etc/systemd/system`, `/lib/systemd/system` symlinks, `/usr/lib/systemd/system-sleep`.
  Verified files in deb: `/etc/ld.so.conf.d/99-camx-qti.conf`,
  `/etc/systemd/system/cam-server.service`, `property-vault.service`,
  `/usr/lib/firmware/qcom/qcm6490/CAMERA_ICP_170.elf`, kernel modules under
  `/lib/modules/7.2.0-qcom-next-20260826/{extra,updates}`.
- ELF linker check:
  - `cam-server`: NEEDED `libqmmf_recorder_service.so.1`, `libstdc++.so.6`,
    `libgcc_s.so.1`, `libc.so.6`; max `GLIBC_2.38`.
  - `camx-v4l2-bridge`: NEEDED QMMF client/metadata libs, libc/libstdc++; max
    `GLIBC_2.38`.
  - `qmmf-cam`: NEEDED **`libcamera.so.0.4` and `libcamera-base.so.0.4`**,
    libevent, libyaml, libc/libstdc++; max `GLIBC_2.38`.
- **Hard dependency-name blockers on stock Ubuntu 26.04**:
  1. `Depends: libcamera0.4` — resolute has only `libcamera0.7` (soname
     `libcamera.so.0.7`), no `libcamera0.4`. `qmmf-cam` also cannot run against
     0.7 without a compat library or rebuild.
  2. `Depends: libxml2` — resolute renamed the binary package to `libxml2-16`
     (soname still `libxml2.so.2`). The ELF requirement is satisfiable, but
     apt will reject the deb's `Depends: libxml2` unless repackaged or a local
     dummy/provides package is added (not recommended; prefer repackaging
     Ubuntu-specific build with `libxml2-16`).
- Soft/coexistence notes: same multiarch path `/usr/lib/aarch64-linux-gnu`
  and `/usr/lib/firmware`; no conflicts found in deb metadata. `camx-camera`
  does not ship `/usr/bin/cam`.

### Kernel deb and UKI
- Kernel deb control (`dpkg-deb -I`) has no `Depends:` (payload packages
  `vmlinuz`, modules, DTBs; Debian initramfs dependencies are supplied by the
  recipe). It is plain arm64 ELF/kernel payload and can be installed on
  Ubuntu when `initramfs-tools`, `kmod`, `linux-base`, `apparmor` are present
  (all exist in resolute).
- Kernel package version must remain exactly
  `7.2.0-qcom-next-20260826-20quecpih1`; every local kmod/vendor/camx deb pins
  that exact version.
- UKI (`tools/make-uki.sh`) is distro-agnostic: it reads
  `/boot/vmlinuz-$KVER`, `/boot/initrd.img-$KVER`,
  `/usr/lib/linux-image-$KVER/$DTB`, and `/usr/lib/os-release` from the
  rootfs. Ubuntu ships `/usr/lib/os-release`. It uses the cached Debian
  `systemd-boot-efi` 257 `linuxaa64.efi.stub` and validates PE machine `aa64`
  plus `.dtb` section. Ubuntu's `systemd-boot-efi` 259 (universe) is available
  if a separate stub is later wanted, but not required for first PoC.

## 4. debootstrap / debos / apt support

Probed read-only in existing container image `debos-trixie:3`:
```text
mmdebstrap 1.5.7
debos 1.1.5-1+deb13u1
debootstrap 1.0.141
debootstrap scripts present: ... noble, oracular, plucky, questing ... (no resolute)
/usr/share/keyrings: Debian keyrings only; no ubuntu-archive-keyring.gpg
```
- `mmdebstrap --help` supports `--keyring=file|directory` and `signed-by=`
  mirror options, so mmdebstrap can bootstrap Ubuntu if an Ubuntu keyring is
  installed/staged. `debos`' mmdebstrap action would need a recipe/image with
  `ubuntu-keyring` present (or a keyring overlay / custom debos image).
- Host `/usr/share/debootstrap/scripts` also has no `resolute` script.
- Therefore stock `debos-trixie:3` + current recipe cannot bootstrap resolute
  unchanged: **hard tooling blocker until keyring + resolute-capable
  debootstrap/mmdebstrap invocation is added**. mmdebstrap is likely usable
  without a debootstrap script, but this is **unverified** until tested.

### QLI apt repo
```bash
curl -sSL https://deb.debusine.qualcomm.com/qualcomm/qli/dists/trixie/Release  # 200, Origin: Qualcomm, Label: qli
curl -sSL https://deb.debusine.qualcomm.com/qualcomm/qli/dists/forky/Release   # 200
curl .../dists/resolute/Release                                                # 404
```
- QLI repo currently publishes **trixie** and **forky** suites only; no
  `resolute` suite. Direct Packages path attempt returned 404 (the repo is
  debusine-backed; board apt caches were used for prior package audit, see
  `log/2026-12-23-npu-investigation/agent2-apt-repo.md`).
- Consequence: Ubuntu recipe must not use `Suites: resolute` against QLI.
  QLI-only packages installed by the Debian recipe (`fastrpc-support`,
  `fastrpc-tests`, `userspace-resource-manager`, `liburm1`, `fastrpc-tests`,
  `qcom-fastcv-utils`, `camx-dkms`/`camx-firmware-*` if requested) are absent
  from Ubuntu 26.04 archive (except some universe alternatives below) and
  cannot be cleanly apt-installed as a resolute suite. Cross-suite `trixie`
  QLI packages on resolute are **not recommended** (mix Debian/Ubuntu lib
  dependencies and QLI pin assumptions).

### Recipe-level blockers in `debian/recipes/rootfs.yaml` / `variant.yaml`
`rootfs.yaml` is Debian-specific in several places, not just `$suite`:
- mirror `http://deb.debian.org/debian`, Debian keyring
  `/usr/share/keyrings/debian-archive-keyring.gpg`, components
  `main contrib non-free non-free-firmware`, Debian backports pin file.
- QLI apt source emitted with `Suites: {{ $suite }}` and Debian sources
  snapshot rewrite. For Ubuntu, QLI has no resolute suite; Debian snapshot
  logic does not apply.
- Debian priority selectors (`?priority(important)`,
  `?priority(standard)`), `dpkg-divert` of `/usr/sbin/update-initramfs`, Debian
  package names.
- Package-list mismatches against Ubuntu 26.04 archive:
  - Missing from archive (and QLI resolute unavailable):
    `fastrpc-support`, `fastrpc-tests`, `thermald` (Ubuntu archive has no
    thermald package; check `resolute`), `userspace-resource-manager`,
    `firmware-atheros`, `firmware-qcom-soc`, `chromium` (Ubuntu ships only
    snap wrapper `chromium-browser 2:1snap1-0ubuntu4`, no native chromium deb),
    and the `weston-multimedia` QLI/DKMS set (`kgsl-dkms`, `adreno-*`,
    `camx-dkms`, `camx-firmware-*`, `qti-camera-server`,
    `camx-server-runtime-all`, `camx-nhx`, `qcom-fastcv-utils`,
    `iris-vpu-dkms`, `audioreach-*`, `tinyalsa`).
  - Present under renamed/different package: `libxml2` -> `libxml2-16`;
    `libcamera0.4` -> `libcamera0.7`; firmware split into
    `linux-firmware` + `linux-firmware-qualcomm-misc/-wireless/-graphics`
    (resolute main), `firmware-qcom-dsp` and `hexagon-dsp-binaries` exist in
    multiverse/universe, but `fastrpc-support` is absent from archive.
  - Present with compatible names: `libglib2.0-0t64`, `libstdc++6`,
    `libgcc-s1`, `systemd`, `systemd-boot-efi`, `systemd-ukify`, `pipewire`,
    `wireplumber`, `libspa-0.2-libcamera`, `libspa-0.2-bluetooth`,
    `gnome-shell`, `gdm3`, `gnome-initial-setup`, `gnome-snapshot`,
    `xdg-desktop-portal*`, `gstreamer1.0-libcamera`, `libcamera-tools`,
    `libcamera-v4l2`, `qbootctl`, `rmtfs`, `tqftpserv`, most desktop packages.
- `variant.yaml` GNOME package list mostly resolves on resolute except
  `chromium`; `xfce` has Debian-only placeholder `xserver-xorg-input-all-` /
  `video-all-` names. `weston-multimedia` is QLI/Qualcomm-specific.
- Ubuntu archive differences in firmware/dkms: Ubuntu's snapshot kernel
  packages are not used (local kernel deb + local-kernel pin concept must be
  kept), and Ubuntu `linux-image-generic` must not be installed. Ubuntu's
  `snapd`/`snap` model is available but not required for a minimal image.

## 5. Compatibility matrix (stock Ubuntu 26.04 arm64 vs SDK needs)

| Requirement | Resolute (Ubuntu 26.04) | Verdict for SDK |
|---|---|---|
| arm64 archive + security/updates | present, version 26.04, codename resolute | **pass** |
| glibc >= 2.43 (QLI 2.1 Kodiak claim) | libc6 2.43-2ubuntu2* | **pass if requirement is real** (binary not checked; local metadata only) |
| Debian trixie userland baseline | libc6 2.41 local; Ubuntu 2.43 | Ubuntu is newer; ABI backward compatible for existing CamX (`<=2.38`) |
| CamX executable libc/libstdc++ | `GLIBC_2.38` max, `libstdc++6` | **pass** |
| `libxml2` package name | renamed `libxml2-16` (soname `libxml2.so.2`) | **hard apt dependency mismatch** (`Depends: libxml2`); repackage/shim needed |
| `libcamera0.4` package/soname | only `libcamera0.7` (`libcamera.so.0.7`); `qmmf-cam` needs `.0.4` | **hard blocker for stock camx deb**; supply compat lib or rebuild |
| `libglib2.0-0t64`, `libgc`, `libstdc++6` | present (glib 2.88) | **pass** |
| systemd / units / udev / modprobe | systemd 259.9, kmod 34.2 | **pass** (unit files are distro-neutral) |
| PipeWire + libcamera SPA + WirePlumber | 1.6.2 + 0.5.13 | **pass** (uses libcamera0.7, not 0.4) |
| GNOME / GIS / xdg-portal / gstreamer | GNOME 50.1, GIS 50.0, portal 1.21.1, GStreamer 1.28.2 | **pass** present; `chromium` native missing (snap wrapper only) |
| `gnome-snapshot` | present 50.0 | **pass** |
| `fastrpc-support`, QLI packages | absent from Ubuntu archive; QLI has trixie/forky only | **blocker for QLI-dependent features / weston-multimedia**; rebuild from meta-qcom or omit in PoC |
| `firmware-qcom-soc` / `firmware-atheros` / `thermald` | absent under these names (Ubuntu uses `linux-firmware-*`; has `firmware-qcom-dsp`, `hexagon-dsp-binaries`; no thermald found) | **soft blocker**; board vendor deb already supplies board blobs (`LT9611*`, `bdwlan30`, etc.) |
| kernel deb / local repo / UKI | distro-agnostic; initramfs-tools + linux-base + kmod present | **pass structurally**, unverified on hardware |
| QLI apt repo | no resolute suite (trixie/forky only) | **blocker** for using QLI repo directly |
| debos/mmdebstrap/debootstrap | mmdebstrap 1.5.7 supports keyring; container lacks ubuntu-keyring; debootstrap has no resolute script | **tooling work required** |
| first-boot account/GIS | GIS 50.0 available; recipe users/groups neutral | **pass structurally**, unverified |

## 6. Adding `UBUNTU` independently (build.sh / artifact/recipe design)

Constraint: `quectel_build/compile/build.sh` currently rejects `UBUNTU` and
forces `DEBIAN`/`LINUX`; `build-firmware.sh` assumes Debian trixie, recipe
`debian/recipes/rootfs.yaml` is Debian-specific, and artifacts live in
`out/<board>/`. Debian default builds must remain byte-for-byte unchanged.

Recommended clean split (no edits made by this research):

1. **Extend only the config dimension in `quectel_build/compile/build.sh`**:
   accept `UBUNTU` in `buildconfig` OS validation, record
   `QUECTEL_OS_DIM=UBUNTU` (keep `DEBIAN` default and `LINUX` legacy alias
   exactly as-is). `buildenv`/`help` should print the OS dimension as
   `UBUNTU (Ubuntu 26.04 resolute arm64 rootfs)` only when selected.
   Do not make `DEBIAN` take any new branch.
2. **Separate Ubuntu recipe, never edit Debian recipe**:
   add `debian/recipes-ubuntu/rootfs.yaml` (or `ubuntu/recipes/rootfs.yaml`)
   with Ubuntu `http://ports.ubuntu.com/ubuntu-ports` sources for
   `resolute`, `resolute-updates`, `resolute-security` and components
   `main restricted universe multiverse`, signed by a staged Ubuntu keyring
   (`ubuntu-keyring`), no Debian backports/priorities, no QLI `resolute`
   source. Use a separate Ubuntu variant list (`variant-ubuntu.yaml`) that
   starts with `console`/`minimal` and maps GNOME/desktop packages explicitly;
   omit `chromium` or substitute an explicitly chosen package. The recipe
   should use the shared `aptlocalrepo` hook for local debs exactly as the
   Debian recipe does, and pin `linux-image-*`/`linux-headers-*` out of
   Ubuntu's own kernel packages if Ubuntu archive kernel metapackages are
   reachable (or simply do not install them).
3. **Separate board/env override and artifacts**:
   keep `boards/quectel-pi-h1/board.env` untouched for Debian. Add an
   optional `boards/<board>/ubuntu.env` (sourced only for UBUNTU) holding
   `UBUNTU_SUITE=resolute`, mirror/keyring, variant defaults, and any
   Ubuntu-specific values; let `board.env` remain the common hardware facts.
   Use a separate artifact root for UBUNTU, e.g. `OUT=$QSDK_ROOT/out/<board>-ubuntu`
   (or `out/<board>/ubuntu`), and separate package staging dir
   (`quectel_build/<version>-ubuntu` or equivalent) so `out/<board>/`,
   `rootfs.stamp`, `local-repo`, `rootfs.tar`, UKI and `flash/` of Debian are
   never overwritten or invalidated. Stamps must include the distro/suite
   and Ubuntu recipe hashes.
4. **Entry point**:
   in `buildall()` branch only when `QUECTEL_OS_DIM=UBUNTU` to call a new
   dedicated Ubuntu orchestrator/recipe path (e.g.
   `tools/build-ubuntu-firmware.sh <board>` or a `--rootfs ubuntu` mode that
   stages a separate recipe), passing the separate `OUT` and `REPO`; leave
   `./build-firmware.sh` Debian code path untouched. `buildpackage()` selects
   the Ubuntu artifact directory when the config OS is UBUNTU (and keeps
   Debian default package dir/name unchanged).
5. **Acceptance for the split**:
   - `buildconfig ... DEBIAN STD` followed by `STAMPS_ONLY=1` / a build
     produces the exact same `out/quectel-pi-h1` paths and recipe inputs as
     before (hash/diff check).
   - `buildconfig ... UBUNTU STD` writes only separate recipe/artifact dirs;
     `git status` shows no Debian artifact changes.
   - Both can coexist in the tree without one recipe hashing the other's
     files.

## 7. Low-risk PoC plan (not yet run)

Order (stop at first blocker and record evidence):

1. **Metadata-only scaffold (no hardware)**: create Ubuntu recipe/script
   behind the separate `UBUNTU` branch; stage `ubuntu-keyring` and verify
   `mmdebstrap --keyring=... --variant=minbase resolute` with
   `http://ports.ubuntu.com/ubuntu-ports` works in an updated debos image.
   Do **not** reuse `debian/recipes/rootfs.yaml`.
2. **Minimal bootable rootfs**: build `minimal`/`console`-equivalent Ubuntu
   rootfs with only: `init`, `systemd`, `udev`, `kmod`, `initramfs-tools`,
   `linux-base`, `apparmor`, `network-manager`, `netbase`, `sudo`,
   `ca-certificates`, `libglib2.0-0t64`, `libgcc-s1`, `libstdc++6`,
   `libxml2-16`, `libcamera0.7` (no `camx-camera` yet). Install the SDK kernel
   deb, vendor deb, and kmod debs from a separate local apt repo
   (`KPKGS` list must include exact `linux-image-7.2.0-qcom-next-20260826`).
   Generate rootfs tar with proper `root:root` ownership and then build UKI.
3. **Install camx-camera as a controlled test**: first try `apt-get -s install
   ./camx-camera_...deb` — expect dependency failure on `libxml2` and
   `libcamera0.4`; record it. Then try a **separate Ubuntu-local repackage**
   (not editing the upstream deb blindly): change only `Depends` to
   `libxml2-16` if acceptable, and provide a local `libcamera0.4` compatibility
   package (or rebuild/link `qmmf-cam` against `libcamera0.7`). Keep this
   package in the Ubuntu local repo only; do not change Debian camx deb.
4. **Verify rootfs + UKI off-board** (before any flash):
   - `dpkg-deb -c` ownership `root/root`;
   - UKI PE machine `0xaa64`, `.dtb` section present, OS release embedded;
   - rootfs has `/boot/vmlinuz-7.2.0-qcom-next-20260826`,
     `/boot/initrd.img-7.2.0-qcom-next-20260826`,
     `/usr/lib/linux-image-7.2.0-qcom-next-20260826/qcom/qcs6490-quectel-pi-h1.dtb`;
   - `apt-cache policy` shows local package versions; `dpkg -l` shows
     exact kernel/vendor/kmod/camx versions;
   - `systemd-analyze verify` on installed unit files (chroot/qemu available).
5. **Hardware validation** (only after lead approves flashing):
   serial boot to login/systemd `running`, `uname -r` =
   `7.2.0-qcom-next-20260826`, `cat /etc/os-release` = Ubuntu 26.04,
   `df`/mounts clean, `apt-get update` and local-repo package upgrades work,
   `lsmod` shows vendor modules + `v4l2loopback` + `camera_qcm6490`,
   `/dev/video*`, cam-server/camx-v4l2-bridge service states, camera capture
   smoke test, GNOME/GIS first boot if desktop variant is added.
6. **Do not do first**: full GNOME desktop build before minimal boot; adding
   QLI `trixie` packages into resolute; blindly editing Debian
   `rootfs.yaml`/`variant.yaml` with conditionals (risk to byte-for-byte
   Debian behavior); adding a QLI apt source with `Suites: resolute`
   (404); copying files into rootfs instead of local debs (violates Iron
   rule 1).

## 8. Expected failure points / open items

- Hard: Ubuntu package-name/dependency mismatches for `camx-camera`
  (`libxml2`, `libcamera0.4`), and QLI packages/firmware absent for
  `resolute`.
- Tooling: `debos-trixie:3` has no Ubuntu keyring and no `resolute`
  debootstrap script; must add `ubuntu-keyring` and validate mmdebstrap
  resolute bootstrap.
- Soft: no native `chromium` deb (snap wrapper only), no `thermald`,
  `firmware-qcom-soc`/`firmware-atheros` package names; substitute Ubuntu
  `linux-firmware-*` or rely on board vendor deb for board-specific blobs.
- Unverified: exact `GLIBC_2.43` requirement of QLI 2.1 Kodiak userland;
  Ubuntu 26.04 rootfs boot/UKI/camx behavior on QCS6490 Quectel Pi H1;
  whether mmdebstrap resolute bootstrap works without a new debos image;
  whether Ubuntu GNOME 50 first-boot flow matches Debian GIS expectations.
