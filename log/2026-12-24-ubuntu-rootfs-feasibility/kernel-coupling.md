# SDK/kernel coupling and rootfs distro coupling (QCS6490-LE2.1-Debian-SDK)

Read-only research. No build, flash or tracked-file edit was performed; only this
report was written. Artifact evidence under `out/quectel-pi-h1/` is from the
existing build in this checkout (dated 2026-12-24), not rebuilt for this study.

## Definitions used in the coupling tables

- **HARD** = breaks the build or boot if the rootfs is switched to Ubuntu 26.04
  while keeping the same SDK-built kernel, unless this point is changed.
- **SOFT** = survives the rootfs switch unchanged, or needs only a cosmetic /
  name / package-list adjustment, because it is kernel-side, filesystem-path
  generic, or standard dpkg/apt/systemd.
- Where a point is both kernel-critical and rootfs-soft, the table says so
  explicitly (kernel constraint in the "Class" column).

---

## 1. Kernel coupling points

| Coupling point | Exact evidence (`path:line`) | What it does | Class (rootfs switch) / Ubuntu 26.04 impact |
|---|---|---|---|
| Kernel pin / build source | `versions.env:15-17` (`QCOM_DEB_IMAGES_COMMIT`, `META_QCOM_TAG=qli-2.1.1`); `tools/lib.sh:22-39` (`kernel_pins`: `KERNEL_SRCREV`, `KERNEL_TAG`, `LINUX_VERSION`, `KERNEL_LOCALVERSION`, `KVER`, `KDEBVER` from `le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next_git.bb`); `tools/build-kernel-deb.sh:56-71` (clone/patch tag, assert `HEAD == KERNEL_SRCREV`); `tools/build-kernel-deb.sh:112-159` (config merge: defconfig + prune/qcom + `debian/qcom-deb-images/kernel-configs/*.config` + `le2.1/meta-qcom/.../configs/*.cfg` + board fragment + `LOCALVERSION_AUTO=n`, assert `kernelrelease == KVER`); `build-firmware.sh:76-90,225-236` (kernel input hash/stamp) | Builds kernel `7.2.0-qcom-next-20260826` from the QLI pin, never installs a QLI prebuilt kernel | **SOFT** for rootfs switch: kernel build stays the same and does not invoke Debian target userland. The host build container is `debian:trixie-slim` with gcc 14.2 (`tools/Dockerfile.kmod:1-13`), but that affects host toolchain only. Keeping the same kernel means this entire path can stay unchanged. |
| Vermagic / module ABI | `tools/build-kmods.sh:54-64` (requires `Module.symvers`, kernel source, and `obj/include/config/kernel.release == KVER`); `tools/build-kmods.sh:104-128` (builds with `LOCALVERSION=$KERNEL_LOCALVERSION`, rejects `modinfo -F vermagic` not starting `"$KV "`); `tools/build-kmods.sh:140-169` (modules under `/lib/modules/$KVER/updates/`, package `Depends: linux-image-$KVER (= $KDEBVER)`, postinst `depmod -a $KVER`); `tools/build-vendor-debs.sh:31-50` (prebuilt deb must pin exact `linux-image-$KVER (= $KDEBVER)`; `PREBUILT_DEBS_REQUIRE_KERNEL=yes` at `boards/quectel-pi-h1/board.env:47-51`); `tools/build-vendor-debs.sh:88-95` (vendor deb exact kernel dependency); `build-firmware.sh:43,226-231,289-293` (headers + image names, `KVER_PKGS`, `Module.symvers` gate) | Module ABI, old-kernel exclusion and local-repo dependency pinning | **SOFT-SAME-KERNEL / HARD-IF-KERNEL-CHANGES**: with the same kernel deb installed, Ubuntu's dpkg/apt can satisfy the exact `Depends:`; any kernel bump or Ubuntu kernel taking over breaks all modules. Prebuilt `camx-camera` also constrains rootfs library package names (`libglib2.0-0t64`, `libcamera0.4`, etc. — measured below), which is a separate **HARD** distro coupling. |
| UKI + embedded board DTB | `boards/quectel-pi-h1/board.env:28-29` (`DTB=qcom/qcs6490-quectel-pi-h1.dtb`), `:53-59` (`UKI_NAME`, `ESP_UKI_NAME`, `BOOT_TITLE`, `CMDLINE` with `console=tty0 console=ttyMSM0,115200n8` and `root=/dev/disk/by-partlabel/system`); `tools/make-uki.sh:18-30` (requires `$ROOTFS/boot/vmlinuz-$KVER`, `initrd.img-$KVER`, `/usr/lib/linux-image-$KVER/$DTB`); `tools/make-uki.sh:34-45` (arm64 PE stub cached at `debian/$BOARD/hw/linuxaa64.efi.stub`; fallback downloads Debian `systemd-boot-efi_257.13-1~deb13u1_arm64.deb` from `deb.debian.org`); `tools/make-uki.sh:55-82` (`ukify --stub --linux --initrd --devicetree --cmdline --os-release=@$ROOTFS/usr/lib/os-release`); `tools/make-uki.sh:85-103` (PE machine must be `aa64`, UKI must contain `.dtb` section); `build-firmware.sh:349-366` (extracts `./boot`, `./usr/lib/os-release`, `./usr/lib/linux-image-$KVER` from rootfs tar and runs `make-uki.sh`) | Boot image bundles kernel, initrd, board DTB, cmdline and `os-release` | **SOFT for rootfs switch** provided Ubuntu rootfs installs the same kernel deb, which provides `/boot/vmlinuz-$KVER`, `/boot/initrd.img-$KVER`, `/usr/lib/linux-image-$KVER/qcom/qcs6490-quectel-pi-h1.dtb` and `/usr/lib/os-release`; the `.osrel` string then becomes Ubuntu's (cosmetic). The cached arm64 stub makes the Debian fallback URL irrelevant unless the cache is missing. Kernel paths/Dtb are **HARD kernel dependencies**. |
| Kernel deb inside rootfs / local repo | `debian/recipes/rootfs.yaml:128-155` (bind-mount `$aptlocalrepo` at `/media/apt-local-repo`, writes `apt-local-repo.sources` with `URIs: file:///media/apt-local-repo`, `Suites: /`, `Trusted: true`, and `local-kernel.pref`: `Package: linux-image-* linux-headers-* linux-libc-dev`, `Pin: release o=Qualcomm`, `Pin-Priority: -1`); `debian/recipes/rootfs.yaml:667-677` (installs `$kernelpackages`); `debian/recipes/rootfs.yaml:888-904` (unmounts local repo, removes source, `apt-get update`); `build-firmware.sh:226-231,280-293,319-330` (expected deb filenames, assert `Packages` contains `linux-image-$KVER` at `$KDEBVER`, passes all repo packages as `-t kernelpackages:`); `tools/lib.sh:67-89` (`repo_put`, `dpkg-scanpackages`, `repo_packages`); `tools/update-rootfs.sh:115-128,133-161,189-197` (incremental apt source/install and exact installed version check) | Installs the SDK-built kernel and every local deb via apt | **HARD for this Debian recipe** (its `mmdebstrap`/Debian sources/pin assumptions); **SOFT for the local-repo mechanism itself** (apt `file://` source + `.deb` is distro-agnostic). On Ubuntu, `local-kernel.pref` pinning `release o=Qualcomm` only makes sense if the QLI source is present; otherwise harmless, but the recipe must be replaced/forked. Measured kernel deb has no `Depends:` field (`dpkg-deb -I`), while its maintainer scripts run Debian kernel hook directories (`/etc/kernel/{preinst,postinst,prerm,postrm}.d`, `/usr/share/kernel/...`, `INITRD=Yes` — measured from `dpkg-deb -e`). Ubuntu compatibility of those hooks is unverified. |
| DTS / driver injection | `boards/quectel-pi-h1/board.env:12-29` (`KERNEL_PATCH_DIRS`, `KERNEL_FILES` for `lontium-lt9611uxd.c`, `lcd_panel_info.h`, `panel-waveshare-dsi.c`, camera dtsi; `KERNEL_DTS`; `KERNEL_CONFIG_FRAGMENTS`); `tools/build-kernel-deb.sh:74-104` (copies `KERNEL_FILES` into clean kernel tree, `git apply` patches sorted by name, copies DTS into `arch/arm64/boot/dts/qcom/` and appends `dtb-$(CONFIG_ARCH_QCOM) += ...`); `tools/build-kernel-deb.sh:112-159` (config merge order). Out-of-tree: `boards/quectel-pi-h1/kmods/*.conf` (`goodix.conf`, `hdmi-codec-alias.conf`, `qcacld.conf`, `yt6801.conf`) selected by `tools/build-kmods.sh:20-48`; firmware `boards/quectel-pi-h1/board.env:35-45` -> `tools/build-vendor-debs.sh:64-70` (`usr/lib/firmware/`); board files `boards/quectel-pi-h1/rootfs/` -> `tools/build-vendor-debs.sh:73-80` (`/`) | In-tree display/camera drivers, board DTS and config are compiled into the kernel deb; out-of-tree drivers build against the same kernel tree | **SOFT for rootfs switch**: all inputs and outputs are kernel-side; Ubuntu rootfs simply receives the same debs. **HARD kernel coupling**: changes require rebuilding kernel/kmods from the same tree (no DKMS path for these). Board rootfs systemd/udev files assume systemd/udev, present in Ubuntu, but exact behavior on 26.04 is unverified. |
| Rootfs recipe apt sources / local repo | `debian/recipes/rootfs.yaml:84-102` (mmdebstrap Debian suite/components; mirrors `https://snapshot.debian.org/archive/debian/$SNAPSHOT/` or `http://deb.debian.org/debian`); `:199-231` (`debian.sources`: `deb.debian.org`, `trixie-updates`, `trixie-security`, Debian archive keyring); `:233-282` (`debian-backports.sources` + pin 900); `:295-338` (`qli.sources` at `https://deb.debusine.qualcomm.com/qualcomm/qli` + pin 1000); `:340-388` (snapshot rewrite only for source names `debian`, `debian-backports`, `qli`); `:390-407` (`rm /etc/apt/sources.list`, `apt-get -y full-upgrade --update`); `versions.env:19-29` (`DEBIAN_MODE`, `SNAPSHOT`); `build-firmware.sh:319-330` (hardcodes `-t suite:trixie`); `tools/update-rootfs.sh:20-24,196-197` | Bootstraps Debian trixie with Debian + backports + QLI apt sources, then installs local repo debs | **HARD**: all archive URLs, signing keyring, backports preferences, QLI origin pin and suite branches are Debian/QLI-specific. Switching to Ubuntu 26.04 invalidates these sources; a separate Ubuntu recipe/rootfs builder is required. |
| Flash assets | `boards/quectel-pi-h1/board.env:61-67` (`RAWPROGRAM`, `FIREHOSE`, `SYSTEM_GIB=8`, `FSTAB_EXTRA`); `boards/quectel-pi-h1/flash/rawprogram0.xml:3-4` (only `efi` at sector 6 and `system` at sector 138758); `boards/quectel-pi-h1/flash/patch0.xml:5` (no-op 1-byte patch); `boards/quectel-pi-h1/flash/fstab.extra:3` (`PARTLABEL=persist /var/persist`); `tools/make-flash-image.sh:23-37` (requires board flash vars); `:45-70` (unpacks rootfs in fakeroot, writes `/etc/fstab` with `root=/dev/disk/by-partlabel/system` and nofail ESP, appends board fstab); `:72-88` (rewrites passwords for users `root` and `debian` in `/etc/shadow`); `:90-100` (ext4 `system-small.img`); `:104-124` (512MiB FAT32 `efi.img` with UKI at `EFI/Linux/$ESP_UKI_NAME`, optional `bootaa64.efi`, `loader.conf`/`boot.conf`); `:126-145` (`rawprogram0.xml`/`patch0.xml`/firehose); `build-firmware.sh:349-366` (stage 6) | Produces qdl-flashable `efi.img`, `system-small.img`, `rawprogram0.xml` | **SOFT for boot path** (no GRUB; vendor UEFI loads UKI from ESP; rootfs ext4 mounted by PARTLABEL). **Minor HARD-ish assumptions**: `make-flash-image.sh:72-88` expects user names `root` and `debian` (Ubuntu defaults to `ubuntu`, but root is still patched and non-matching names are skipped); `/etc/fstab` assumes systemd-remount-fs semantics (Ubuntu has systemd, unverified). `BOOT_TITLE` (`board.env:57`) says `Debian 13` and becomes stale (cosmetic). |
| `/etc/build.prop` | No tracked SDK script/recipe writes it: `grep -rn --include='*.sh' --include='*.yaml' --include='*.env' --include='*.md' 'build\.prop' .` returned no matches outside the fetched upstream tree. It exists only as a 0-byte file inside the prebuilt `boards/quectel-pi-h1/debs/camx-camera_*.deb` (`dpkg-deb -c ... \| grep build.prop` -> `-rw-r--r-- root/root 0 ... ./etc/build.prop`), though it appears in the built rootfs (`out/quectel-pi-h1/flash/rootfs/etc/build.prop`, 0 bytes). The recipe-owned metadata file is `/etc/buildinfo`: `debian/recipes/rootfs.yaml:181-194` writes `BUILD_ID=`, `VARIANT_ID=` and optional `SNAPSHOT=` | Not a kernel coupling; vendor prebuilt artifact | **SOFT / no code coupling**. If Ubuntu rootfs does not ship `/etc/build.prop`, the prebuilt camx deb still supplies an empty one; no SDK script reads it. On Ubuntu, the relevant SDK metadata is still `/etc/buildinfo` (recipe writes it). |
| Kernel headers | `tools/build-kernel-deb.sh:190-205` publishes `linux-image-$KVER` and `linux-headers-$KVER`, deliberately not `linux-libc-dev`; `build-firmware.sh:43,289-293,319-323` puts headers in `KVER_PKGS` passed to rootfs; `debian/recipes/rootfs.yaml:148-154` pins `linux-headers-*`; `:658-665` installs kernel deps `apparmor`, `initramfs-tools` (suite `trixie`) else `dracut`, `kmod`, `linux-base`; `:667-677` installs `$kernelpackages`; measured built rootfs has `/usr/src/linux-headers-7.2.0-qcom-next-20260826` and `/lib/modules/7.2.0-qcom-next-20260826/build -> /usr/src/linux-headers-7.2.0-qcom-next-20260826` | Provides kernel build headers in rootfs and standard `/lib/modules/$KVER/build` link | **SOFT for rootfs switch** if the same headers deb is installed into Ubuntu; paths are standard Debian dpkg layout. **Check needed**: Ubuntu's own `linux-headers-*` / `linux-libc-dev` must not conflict or win (unverified). Out-of-tree drivers here are built from `out/<board>/kernel/obj` in the build container, not from rootfs headers (`tools/build-kmods.sh:51-64,104-118`), so Ubuntu headers are not needed for the SDK build itself. |
| Board/kernel checks (all fail-fast invariants) | `tools/build-kernel-deb.sh:69-70` (`HEAD == KERNEL_SRCREV`), `:159` (`kernelrelease == KVER`), `:202-203` (image+headers debs exist), `:212-221` (DTB hit + `msm.ko` vermagic/symbol sanity); `tools/build-kmods.sh:54-64` (symvers/Makefile/kernel.release), `:121-126` (vermagic); `tools/build-vendor-debs.sh:31-50,88-95` (kernel Depends exact); `build-firmware.sh:229-235` (kernel deb exists + `Module.symvers`), `:280-285` (`Packages` has `linux-image-$KVER` at `$KDEBVER`), `:349-355` (UKI/flash artifacts); `tools/make-uki.sh:18-30,85-103` (vmlinuz/initrd/DTB, PE `aa64`, `.dtb` section); `tools/update-rootfs.sh:156-180,185` (installed kernel = `$KDEBVER`, purge other kernels, `initrd.img-$KVER` exists); `debian/recipes/rootfs.yaml:148-154` (apt kernel pin), `:755-774` (only when `extract_dbg_vmlinux=true`: exactly one installed `linux-image-[0-9]*`); `quectel_build/compile/build.sh:228-243` (reads `out/<board>/kernel/kernelrelease.txt` or `local-repo/linux-image-*.deb` for `build-info.txt`) | Refuses mismatched kernel/deb/module/UKI combinations | **SOFT for rootfs switch** (these read SDK artifacts, not Ubuntu userland) as long as the same kernel debs are installed and `out/` still corresponds to the kernel. They are **HARD kernel-coupling guards**: they make arbitrary kernel/rootfs mixing impossible by design. |

---

## 2. Rootfs distro-specific coupling points

### 2.1 debos recipe / rootfs build toolchain
- Rootfs is a debos recipe using the `mmdebstrap` action, hardcoded to Debian
  suite `trixie`: `debian/recipes/rootfs.yaml:15-17,84-102`; rootfs entrypoint
  passes `-t suite:trixie`: `build-firmware.sh:319-330`.
- debos container is Debian trixie: `tools/Dockerfile.debos:1-14`
  (`FROM debian:trixie-slim`, installs debos/mmdebstrap/qemu-arm64/
  systemd-boot-efi/systemd-ukify); `tools/run-debos.sh:8-33` defaults to
  `debos-trixie:2` and runs `debos --disable-fakemachine --artifactdir ...`;
  `tools/lib.sh:17` defaults `DEBOS_IMAGE=debos-trixie:3`.
- Recipes are staged into the fetched `qcom-deb-images/debos-recipes/` tree
  because debos resolves relative overlay paths from the recipe directory:
  `build-firmware.sh:307-313`; that upstream tree and its `debos-recipes/overlays`
  are required by `fetch-upstream.sh:20-35` (pinned by
  `versions.env:15` `QCOM_DEB_IMAGES_COMMIT`). Changing rootfs distro therefore
  needs either a new recipe + debos image or a separate builder, not just a
  changed suite string.

### 2.2 Debian apt sources / snapshot / local repo
- Debian archive/security/updates/keyring: `debian/recipes/rootfs.yaml:199-231`
  (`deb.debian.org/debian`, `-updates`, `deb.debian.org/debian-security`,
  `/usr/share/keyrings/debian-archive-keyring.gpg`).
- Debian backports source and pin 900: `debian/recipes/rootfs.yaml:233-282`.
- QLI source `https://deb.debusine.qualcomm.com/qualcomm/qli` and QLI pin 1000:
  `debian/recipes/rootfs.yaml:295-338`.
- Snapshot mode rewrites only `debian`, `debian-backports`, `qli` and writes
  `snapshot_*.sources`: `debian/recipes/rootfs.yaml:340-388`; mode pins in
  `versions.env:19-29`; `rootfs.yaml:72-126` validates snapshot and drops
  mmdebstrap's apt config; `rootfs.yaml:906-913` restores live mirrors;
  `apt-snapshot-toggle` installed at `rootfs.yaml:157-179`; incremental path in
  `tools/update-rootfs.sh:20-24,196-197`.
- Local repo hook is generic apt (`rootfs.yaml:128-155,888-904`) but its
  `local-kernel.pref` assumes `Pin: release o=Qualcomm` and Debian
  `linux-libc-dev`; on Ubuntu, either omit/adapt QLI or verify no conflict.
- Current built rootfs evidence (not rebuilt): `out/quectel-pi-h1/flash/rootfs/etc/os-release`
  is `Debian GNU/Linux 13 (trixie)`, `debian.sources` has trixie-updates/security,
  `qli.sources` is present, and `local-kernel.pref` has the `o=Qualcomm` pin.

### 2.3 Package names / availability
- Foundational package names are Debian: `debian/recipes/rootfs.yaml:409-439`
  (`init`, `network-manager`, `rmtfs`, `tqftpserv`, `wpasupplicant`, `udev`,
  `systemd-timesyncd`, `wireless-regdb`, etc.).
- Useful/variant and QLI packages: `rootfs.yaml:472-505` (`adbd`, `fastrpc-support`,
  `hexagon-dsp-binaries`, `tee-supplicant`, `thermald`, etc.),
  `rootfs.yaml:514-528` (`fastrpc-tests`, `userspace-resource-manager` from QLI),
  `rootfs.yaml:555-609` (APT query `?origin(Debian)`/`?priority(...)` and
  Debian package list), `rootfs.yaml:658-703` (`apparmor`, `initramfs-tools`
  vs `dracut` branch, `kmod`, `linux-base`, `firmware-*`, optional `stubble`,
  `systemd-boot-efi`, `qbootctl`).
- Variant package lists are Debian suite-dependent: `debian/recipes/variant.yaml:1-16`
  allowed variants; `:39-60` xfce; `:62-155` GNOME with `if eq $suite "trixie"`
  package choices (`evince`, `gnome-system-monitor`, `gnome-terminal`, `totem`,
  `fonts-cantarell` vs `loupe`, `papers`, `ptyxis`, `resources`, `fonts-adwaita`,
  `ibus`); `:224-303` `weston-multimedia` installs QLI/DKMS packages
  (`kgsl-dkms`, `adreno-*`, `camx-dkms`, `camx-firmware-*`, `qti-camera-server`,
  `iris-vpu-dkms`, `audioreach-dkms`, etc.) and differs on `trixie`.
- Prebuilt vendor deb dependencies are Debian package names/versions, measured
  from `boards/quectel-pi-h1/debs/camx-camera_*.deb`:
  `Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-20quecpih1), libc6, libgcc-s1, libstdc++6, libglib2.0-0t64, libxml2, libcamera0.4`.
  On Ubuntu these package names/ABI versions might differ (unverified) and
  `apt-get install` of the local repo would fail dependency resolution.
- Board rootfs files assume systemd/udev conventions and paths
  (`boards/quectel-pi-h1/rootfs/etc/systemd/system/*.service`,
  `etc/udev/rules.d/*.rules`, `etc/modprobe.d/qcacld.conf`,
  `usr/share/alsa/ucm2/...`); they are systemd/Linux-generic but verified only
  against Debian trixie.

### 2.4 Bootloader / GRUB / systemd / UKI expectations
- The SDK flash path does **not** use GRUB: `grep -rn -E 'grub|GRUB|systemd-boot'
  --include='*.sh' --include='*.yaml' --include='*.env' build-firmware.sh tools
  debian/recipes boards/quectel-pi-h1/board.env` matches only
  `tools/get-bootaa64.sh` comments, the Debian stub package name in
  `tools/make-uki.sh:38`, `systemd-boot-efi` in the optional `dtb-loader`
  branch of `rootfs.yaml:680-692`, and comments/`qbootctl` in
  `rootfs.yaml:696-703`. (GRUB appears in the fetched upstream
  `qcom-deb-images/installer/` and upstream image recipe, not in this SDK's
  active rootfs/flash path.)
- Boot flow: vendor UEFI loads the UKI from the ESP. `tools/make-flash-image.sh:104-124`
  creates a 512MiB FAT32 `efi.img` with `EFI/Linux/$ESP_UKI_NAME` (renamed from
  `$UKI_NAME`), optional `EFI/BOOT/bootaa64.efi`, `boot/loader/loader.conf`,
  and `boot/loader/entries/boot.conf` (`title $BOOT_TITLE`, `linux /EFI/Linux/$ESP_UKI_NAME`).
  No distro bootloader/GRUB config is written into the rootfs.
- Systemd is expected as init/udev/account/time services:
  `rootfs.yaml:418` (`init`), `:430` (`systemd-timesyncd`), `:435` (`udev`),
  `:501` (`tee-supplicant`), `:703` (`qbootctl`); board units are copied by the
  vendor deb (`tools/build-vendor-debs.sh:73-80`). Ubuntu also uses systemd, so
  this is likely compatible but unverified for 26.04 package names and units.
- UKI is self-contained and architecture-checked (`make-uki.sh:55-103`): built
  with explicit arm64 PE stub and must contain `.dtb`. Measured current UKI
  (`out/quectel-pi-h1/linux-quectel-pi-h1.efi`): `PE machine = 0xaa64`,
  sections `text,rodata,data,sbat,sdmagic,reloc,osrel,cmdline,dtb,uname,linux,initrd`.
  `--os-release=@$ROOTFS/usr/lib/os-release` will embed Ubuntu's release string
  after a rootfs switch (not a boot blocker).
- `tools/make-flash-image.sh:72-88` rewrites `/etc/shadow` for `root` and
  `debian`; Ubuntu's default user is different, so the `debian` arm is a no-op
  while `root` is still updated (verify account behavior).

### 2.5 Initramfs / console
- Recipe disables automatic initramfs rebuilds during package install with
  dpkg-divert, then regenerates once at the end; the branch is keyed on
  `suite == "trixie"`:
  `debian/recipes/rootfs.yaml:631-648` (divert `/usr/sbin/update-initramfs` if
  trixie, else `/usr/bin/dracut`); `:650-665` (kernel deps: `initramfs-tools`
  if trixie, else `dracut`, plus `kmod`, `linux-base`); `:870-886` (update-initramfs
  if trixie, else `dracut --regenerate-all --force`).
  **Concrete break risk**: passing a non-`trixie` suite string (e.g. Ubuntu)
  through the current recipe selects the `dracut` branch and requires the
  `dracut` package, even if Ubuntu uses initramfs-tools.
- Incremental updater mirrors this and requires `/usr/sbin/update-initramfs`:
  `tools/update-rootfs.sh:77-82,102-128,183-187` (dies if no
  `/usr/sbin/update-initramfs`, diverts it, checks `/boot/initrd.img-$KVER`).
- Console cmdline is board data, not distro data:
  `boards/quectel-pi-h1/board.env:58-59` (`console=tty0 console=ttyMSM0,115200n8`;
  comment notes last `console=` is `/dev/console`), embedded in the UKI by
  `tools/make-uki.sh:58-65,74-81`.
- Root `/etc/fstab` is written at image assembly, not by debos:
  `tools/make-flash-image.sh:51-70`.

### 2.6 Rootfs artifacts produced
- `debian/recipes/rootfs.yaml:936-939` packs `rootfs.tar` (`file: rootfs.tar`,
  `compression: none`); `tools/update-rootfs.sh:212-229` repacks the tar with
  xattrs/numeric owner and verifies no `apt-local-repo` remnants and that
  `./boot/vmlinuz-$KVER` and `./boot/initrd.img-$KVER` exist.
- `build-firmware.sh:359-363` extracts only `./boot`, `./usr/lib/os-release`,
  `./usr/lib/linux-image-$KVER` for UKI building; `tools/make-flash-image.sh:35-49,90-100`
  unpacks the full tar under fakeroot and creates `system-small.img` (8 GiB from
  `board.env:65`); `make-flash-image.sh:104-124` creates `efi.img`.
- Measured artifacts in this checkout: `out/quectel-pi-h1/rootfs.tar` 6.2 GiB,
  `out/quectel-pi-h1/flash/system-small.img` 8.0 GiB,
  `out/quectel-pi-h1/flash/efi.img` 512 MiB,
  `out/quectel-pi-h1/linux-quectel-pi-h1.efi` 32 MiB; built rootfs has
  Debian trixie `/etc/os-release`, `linux-image`/`linux-headers`
  `7.2.0-qcom-next-20260826-20quecpih1`, `initramfs-tools` 0.148.4,
  `systemd` 257.13, `base-files` 13.8+deb13u8, and `/etc/buildinfo` with only
  `VARIANT_ID=gnome`.
- `quectel_build/compile/build.sh:245-326` packages flash assets
  (`efi.img`, `system-small.img`, `rawprogram0.xml`, `patch0.xml`, firehose
  programmer) from `out/$board/flash/` into `quectel_build/$version/`, writes
  `build-info.txt` including `os = $(_q_cfg_get QUECTEL_OS_DIM)` (`:305`), and
  optionally copies `rootfs.tar` when `WITH_ROOTFS=1` (`:292-296`).

---

## 3. How coupled is this Debian SDK to the kernel?

**Answer (measured evidence): tightly coupled to its own kernel artifact, but
only loosely coupled to Debian's bootloader.** The SDK treats the kernel as the
single source of truth: pin -> build -> KVER/KDEBVER -> exact-version kernel
and header debs -> exact-version module/vendor deps -> DTB inside UKI ->
exact-version rootfs install and purge of other kernels. That chain is real,
enforced by fail-fast checks (`path:line` list in §1) and confirmed by existing
artifacts: `out/quectel-pi-h1/kernel/kernelrelease.txt` is
`7.2.0-qcom-next-20260826`; `linux-image-7.2.0-qcom-next-20260826` and
`linux-headers-7.2.0-qcom-next-20260826` at `...-20quecpih1` are installed in
the built rootfs; all kmod debs and the vendor deb carry
`Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-20quecpih1)`;
the UKI is PE `0xaa64` with `.dtb` present.

On the rootfs side, however, the current recipe is **strongly Debian-coupled**:
debos/mmdebstrap with hardcoded `trixie`, `deb.debian.org`/snapshot/backports
sources, Debian keyring, QLI apt source, Debian package names (including
prebuilt CamX dependencies `libglib2.0-0t64`, `libcamera0.4`), `update-initramfs`
vs `dracut` branches keyed on suite `trixie`, and Debian kernel hooks in the
kernel deb's maintainer scripts.

**If the rootfs switches to Ubuntu 26.04 while keeping the same kernel**:
- What still works unchanged: the kernel deb, headers deb, kmod debs, vendor
  deb and UKI content (same `/boot/vmlinuz-$KVER`, `/boot/initrd.img-$KVER`,
  `/usr/lib/linux-image-$KVER`, `/lib/modules/$KVER` paths); the ESP/UKI boot
  flow (no GRUB; vendor UEFI → `EFI/Linux/$ESP_UKI_NAME` → embedded DTB/kernel/
  initrd); the flash XML/partition layout; `system-small.img` ext4 assembly;
  and the apt local-repo mechanism in principle (standard dpkg `.deb` + file
  source).
- What breaks / must change: `rootfs.yaml` (Debian archive/keyring/backports/
  QLI/suite branch, `trixie` initramfs vs `dracut` branch, Debian package names
  and QLI packages), `build-firmware.sh:319-330` (`suite:trixie`), prebuilt
  `camx-camera` dependency resolution (`libglib2.0-0t64`/`libcamera0.4` etc.),
  and any assumption that `/etc/shadow` has user `debian` in flash assembly.
  `local-kernel.pref`'s `Pin: release o=Qualcomm` assumes the QLI source.
  Ubuntu's own `linux-image-*`/`linux-headers-*`/`linux-libc-dev` can also
  compete with the SDK kernel unless pinned/excluded.
- The best architecture is an OS branch: keep the SDK kernel debs and UKI/
  flash path shared; add an independent Ubuntu recipe/rootfs builder and
  Ubuntu-specific package list/artifacts, leaving the Debian recipe and
  `out/<board>/` path unchanged.

### Unverified / not measured here
1. Ubuntu 26.04 arm64 archive availability, package versions, and apt
   repository metadata (assigned to Worker B; not probed here).
2. Whether debos/mmdebstrap in the current toolchain can bootstrap Ubuntu
   26.04 (Debian keyring/mirror/suite assumptions); not attempted.
3. Whether Ubuntu 26.04's dpkg install of the SDK `linux-image` deb's kernel
   maintainer scripts (`/etc/kernel/*.d`, `INITRD=Yes`) and `/sbin/ldconfig`-
   style hooks works without changes; not built or flashed.
4. Whether Ubuntu's `linux-libc-dev`/`linux-headers-*` coexist with the SDK
   `linux-headers-7.2.0-qcom-next-20260826` without file/dependency conflicts.
5. Whether QLI apt repository (`deb.debusine.qualcomm.com/qualcomm/qli`) carries
   Ubuntu-compatible packages for `fastrpc-tests`, `userspace-resource-manager`,
   `hexagon-dsp-binaries`, audio/display userspace; not queried.
6. Whether Ubuntu 26.04 has packages satisfying `camx-camera`'s Debian Depends
   (`libcamera0.4`, `libglib2.0-0t64`, etc.); not tested.
7. Whether `/usr/sbin/update-initramfs` and `/boot/initrd.img-$KVER` are produced
   identically by Ubuntu's kernel/initramfs-tools; incremental updater assumes
   this (`tools/update-rootfs.sh:77-82,183-187`).
8. Whether Ubuntu's systemd/udev/service startup handles the board vendor files
   (`boards/quectel-pi-h1/rootfs/...`) and the `quectel-pi-h1-grow-rootfs`
   service equivalently; not boot-tested.
9. Whether Python `update-rootfs.sh`'s `apt-snapshot-toggle` behavior is needed
   on Ubuntu (only installed in pinned Debian mode today).

---

## 4. `quectel_build/compile/build.sh`: OS dimension, board mapping, buildenv, and independent Ubuntu path

### 4.1 Where the dimensions live (exact lines)
- **Project -> board mapping**: `_q_board_for_project` at
  `quectel_build/compile/build.sh:20-27` maps `qsm565dwf|quectel-pi-h1` to
  `quectel-pi-h1`; `buildconfig` calls it at `:73-77` and verifies
  `boards/$board/board.env` at `:78-81`.
- **Config files**: `QSDK_CONFIG_DIR`, `QSDK_CONFIG_FILE`,
  `QSDK_CONFIG_HEADER` at `quectel_build/compile/build.sh:11-14`
  (`quectel_build/config/buildconfig.sh` and
  `quectel_build/config/quectel-buildconfig-gen.h`); generated files are
  runtime state ignored by `quectel_build/config/.gitignore:1-4`.
  `_q_cfg_get` (`build.sh:29-35`) reads keys; `_q_need_config` (`:37-44`) gates
  all commands on a generated config.
- **OS dimension**: `buildconfig` accepts `os_dim` as the 3rd arg (`:55-57`
  local var) and normalizes it to uppercase at `:87-89` (default `DEBIAN`).
  Case block `:90-110`:
  - `DEBIAN)` accepted (`:91-92`);
  - `LINUX)` warns and maps to `DEBIAN` (`:93-96`);
  - `UBUNTU)` explicitly rejected `"not supported by this SDK (Debian only)"`
    (`:97-100`);
  - `SEC)` rejected (`:101-105`);
  - unknown rejected (`:106-109`).
  `QUECTEL_OS_DIM` is written into the generated shell config at `:136` and
  into the generated C header at `:150`. `buildconfig` calls `buildenv` at
  `:157`.
- **buildenv**: `buildenv()` at `:162-180` prints project/version/board/os/
  build type/git commit/build time/out dir; os line is `:174` (hardcoded label
  `(Debian rootfs; LINUX is a legacy alias)`); out dir is `out/<board>` at
  `:178`.
- **Downstream consumers**: `buildall()` at `:182-210` reads only
  `QUECTEL_BOARD` and runs `( cd "$QSDK_ROOT" && ./build-firmware.sh "$board" )`
  at `:202`; it never branches on `QUECTEL_OS_DIM`. `buildkernel()` at
  `:212-226` runs `tools/build-kernel-deb.sh` for the board, again ignoring
  `QUECTEL_OS_DIM`. `_q_kernel_release()` at `:228-243` reads
  `out/$board/kernel/kernelrelease.txt` or `out/$board/local-repo/linux-image-*.deb`.
  `buildpackage()` at `:245-326` reads `out/$board/flash`, writes
  `build-info.txt` with `os = $(_q_cfg_get QUECTEL_OS_DIM)` at `:305`, copies
  `efi.img`/`system-small.img`/`rawprogram0.xml`/`patch0.xml`/firehose and
  optional `rootfs.tar` (`:270-296`), and names output dir
  `quectel_build/$version` (`:270`). `flash()` at `:328-399` also has no OS
  branch.
- **Help**: `help()` at `:401-446` documents `buildconfig` usage at
  `:408-413` and explicitly says `UBUNTU and SEC are rejected` (`:412-413`).
  Usage strings also list only `[DEBIAN|LINUX]` at `:6,40,62-63,69,166,408`.

### 4.2 How to add an Ubuntu 26.04 path while keeping Debian default unchanged
Recommended independent branch (do not edit now; this is a design note):

1. In `quectel_build/compile/build.sh` OS case (`:90-110`), add a `UBUNTU)`
   branch **alongside** `DEBIAN)` that accepts the value and leaves
   `os_dim="UBUNTU"` (instead of rejecting at `:97-100`). Keep `DEBIAN)` exact
   body and keep the default `os_dim:-DEBIAN` at `:89`, so `buildconfig ...`
   without a 3rd arg still records `DEBIAN`. `LINUX` continues to warn and
   record `DEBIAN`. Update usage/help strings (`:6,40,62-63,69,166,408,412-413`)
   to list `UBUNTU` as an additional accepted OS while stating `DEBIAN` is the
   default and unchanged.
2. Do not route Ubuntu through the existing Debian `./build-firmware.sh` path
   via a mutable flag. Add a separate function (or separate script) selected
   explicitly by `QUECTEL_OS_DIM` in `buildall()` (`:182-210`) and leave the
   `DEBIAN` branch as exactly:
   `( cd "$QSDK_ROOT" && ./build-firmware.sh "$board" )` (`:202`).
   For `os_dim=UBUNTU`, invoke a new independent entry point, e.g.
   `tools/build-ubuntu-26.04-rootfs.sh "$board"` or
   `./build-firmware-ubuntu.sh "$board"`, with its own Ubuntu recipe/apt
   sources/package list and its own `OUT` directory (for example
   `out/$board-ubuntu26.04/`), so Debian `out/$board/` and
   `out/$board/rootfs.tar` are never touched or parsed by the Ubuntu build.
3. Keep the kernel build and kernel debs shared/unchanged:
   `buildkernel()` (`:212-226`) can still call `tools/build-kernel-deb.sh`
   (kernel inputs are OS-independent per §1). The Ubuntu script/recipe should
   install the same exact `linux-image-$KVER`, `linux-headers-$KVER`, kmod and
   vendor debs from a local apt repo (reuse `repo_put`/`aptlocalrepo` semantics),
   add Ubuntu's own `linux-libc-dev` policy/pin, and use Ubuntu 26.04's archive
   and package names instead of Debian trixie/backports/QLI.
4. Make artifact lookup OS-aware without changing Debian behavior:
   `_q_kernel_release()` (`:228-243`), `buildpackage()` (`:245-326`), and
   `flash()` (`:328-399`) currently hardcode `out/$board/...`. Derive an
   `out_dir` helper from `QUECTEL_OS_DIM`: `DEBIAN` -> existing `out/$board`
   (unchanged), `UBUNTU` -> Ubuntu artifact root. `buildpackage()` already
   records the OS at `:305`; keep Debian packaging output in the same
   `quectel_build/$version` layout unless the team wants separate package dirs,
   but ensure Ubuntu assets come only from the Ubuntu `out_dir`.
5. Make `buildenv()` (`:162-180`) and `help()` (`:401-446`) describe the
   selected OS accurately (the `:174` label is currently hardcoded "Debian
   rootfs"); branch the label on `QUECTEL_OS_DIM` while preserving the exact
   text/output for `DEBIAN`.
6. Persisted `QUECTEL_OS_DIM` in both generated files (`:136`, `:150`) can be
   consumed by downstream scripts or C including `quectel-buildconfig-gen.h`;
   today no script consumes it beyond printing/writing, so the dispatch must be
   added explicitly in the shell wrapper/rootfs entrypoint.

This keeps every `DEBIAN` code path byte-for-byte the same, accepts `UBUNTU`
as an additional sibling OS, and isolates Ubuntu rootfs/recipe/artifact paths.

---

## 5. Verification commands and key outputs (read-only)

These are the representative commands actually run for this report (outputs
below are verbatim except where trimmed with `...`):

```bash
# Kernel pin / derivation
grep -n 'QCOM_DEB_IMAGES_COMMIT\|META_QCOM_TAG\|DEBIAN_MODE\|SNAPSHOT' versions.env
sed -n '22,39p' tools/lib.sh

# Kernel/module/UKI/rootfs guards
grep -nE 'vermagic|Depends: linux-image|Module.symvers|kernel.release|\$KVER' \
  tools/build-kmods.sh tools/build-vendor-debs.sh tools/make-uki.sh
grep -nE 'aptlocalrepo|local-kernel\.pref|deb\.debian\.org|snapshot\.debian\.org|debusine|initramfs-tools|dracut|qbootctl|systemd-boot-efi' \
  debian/recipes/rootfs.yaml
grep -nE 'DEBIAN|LINUX|UBUNTU|_q_board_for_project|QUECTEL_OS_DIM|buildenv' \
  quectel_build/compile/build.sh

# Measured artifacts (existing out/quectel-pi-h1)
cat out/quectel-pi-h1/kernel/kernelrelease.txt
cat out/quectel-pi-h1/flash/rootfs/etc/os-release
cat out/quectel-pi-h1/flash/rootfs/etc/apt/sources.list.d/debian.sources
cat out/quectel-pi-h1/flash/rootfs/etc/apt/preferences.d/local-kernel.pref
dpkg-deb -I out/quectel-pi-h1/local-repo/linux-image-*.deb | sed -n '1,20p'
python3 - <<'PY' ... # PE machine + UKI sections
PY
tar -tf out/quectel-pi-h1/rootfs.tar | grep -E '^\./(boot/vmlinuz|boot/initrd|etc/os-release|etc/buildinfo|usr/lib/linux-image)'
```

Key outputs observed:

```text
versions.env:15: : "${QCOM_DEB_IMAGES_COMMIT:=d4db691b59e16c9da564ce9ee9d0744208c2256d}"
versions.env:17: : "${META_QCOM_TAG:=qli-2.1.1}"
versions.env:22: : "${DEBIAN_MODE:=rolling}"
tools/lib.sh:22-39: kernel_pins reads SRCREV/# tag/LINUX_VERSION from meta-qcom bb;
  KVER=7.2.0-qcom-next-20260826, KDEBVER=7.2.0-qcom-next-20260826-20quecpih1

quectel_build/compile/build.sh:97-100:
  UBUNTU)
    _q_err "buildconfig: UBUNTU is not supported by this SDK (Debian only)"
    return 1
quectel_build/compile/build.sh:89:
  os_dim="$(printf '%s' "${os_dim:-DEBIAN}" | tr '[:lower:]' '[:upper:]')"
quectel_build/compile/build.sh:136:
  _q_cfg_line QUECTEL_OS_DIM       "$os_dim"
quectel_build/compile/build.sh:174:
  printf '    os            = %s (Debian rootfs; LINUX is a legacy alias)\n' "$(_q_cfg_get QUECTEL_OS_DIM)"
quectel_build/compile/build.sh:202:
  ( cd "$QSDK_ROOT" && ./build-firmware.sh "$board" )

debian/recipes/rootfs.yaml:150-154:
  cat >/etc/apt/preferences.d/local-kernel.pref <<EOF
  Package: linux-image-* linux-headers-* linux-libc-dev
  Pin: release o=Qualcomm
  Pin-Priority: -1

out/quectel-pi-h1/kernel/kernelrelease.txt:
7.2.0-qcom-next-20260826

out/quectel-pi-h1/flash/rootfs/etc/os-release:
PRETTY_NAME="Debian GNU/Linux 13 (trixie)"
ID=debian
VERSION_CODENAME=trixie
DEBIAN_VERSION_FULL=13.8

out/quectel-pi-h1/flash/rootfs/etc/apt/preferences.d/local-kernel.pref:
Package: linux-image-* linux-headers-* linux-libc-dev
Pin: release o=Qualcomm
Pin-Priority: -1

UKI check:
PE machine = 0xaa64
sections: .text,.rodata,.data,.sbat,.sdmagic,.reloc,.osrel,.cmdline,.dtb,.uname,.linux,.initrd

dpkg-deb -I out/quectel-pi-h1/local-repo/linux-image-*.deb:
Package: linux-image-7.2.0-qcom-next-20260826
Version: 7.2.0-qcom-next-20260826-20quecpih1
Architecture: arm64
(no Depends: field; control scripts postinst/preinst/postrm/prerm use
 /etc/kernel/*.d and /usr/share/kernel/*.d hook dirs, INITRD=Yes)

Built rootfs dpkg status:
base-files 13.8+deb13u8; libc6 2.41-12+deb13u6;
linux-image-7.2.0-qcom-next-20260826 7.2.0-qcom-next-20260826-20quecpih1;
linux-headers-7.2.0-qcom-next-20260826 7.2.0-qcom-next-20260826-20quecpih1;
initramfs-tools 0.148.4; systemd 257.13-1~deb13u1; 1277 packages

Prebuilt camx deb:
Package: camx-camera
Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-20quecpih1),
 libc6, libgcc-s1, libstdc++6, libglib2.0-0t64, libxml2, libcamera0.4
./etc/build.prop (0 bytes)

All-kmod/vendor debs in out/quectel-pi-h1/local-repo/Packages:
Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-20quecpih1)
```

Also verified read-only: `grep -rn --include='*.sh' --include='*.yaml' --include='*.env'
--include='*.md' 'build\.prop' .` found no SDK script/recipe writer (only the
empty `./etc/build.prop` inside the tracked `camx-camera` deb and the built
rootfs); `/etc/buildinfo` is written by `debian/recipes/rootfs.yaml:181-194`.
