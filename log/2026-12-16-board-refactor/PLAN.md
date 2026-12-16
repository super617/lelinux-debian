# Board/kernel/rootfs refactor -- design contract (2026-12-16)

Workers implement against this file. Do not change the interfaces below
without telling the lead.

## Goals
1. Kernel follows meta-qcom: version pins are derived from
   `le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next_git.bb` @ `META_QCOM_TAG`
   (`tools/lib.sh: kernel_pins`). We build it ourselves with local patches.
   The QLI prebuilt kernel deb is never installed.
2. Out-of-tree drivers are built against that kernel and shipped as debs.
3. Debian rootfs can roll (`DEBIAN_MODE=rolling`, default) or be pinned
   (`DEBIAN_MODE=pinned` -> `SNAPSHOT`).
4. Everything board-specific lives in `boards/<board>/`; scripts take the board
   name and contain no board names.
5. All resources reach the rootfs as debs through the debos `aptlocalrepo`.

## Shared helpers (already written, read them): `tools/lib.sh`
`sdk_init <board>` -> SDK BOARD BOARD_DIR OUT(=out/<board>) REPO(=$OUT/local-repo)
plus every variable from `versions.env` and `boards/<board>/board.env`, plus
KERNEL_TAG KERNEL_SRCREV KERNEL_LOCALVERSION LINUX_VERSION KVER KDEBVER.
Also: say/warn/die, kmod_image, repo_put <deb>..., repo_index, repo_packages.
`KMOD_IMAGE` is now `qcs6490-kmod:2`.

Board file: `boards/quectel-pi-h1/board.env` (already written, read it).

## Layout
```
versions.env                  META_QCOM_TAG, QCOM_DEB_IMAGES_COMMIT, DEBIAN_MODE, SNAPSHOT
build-firmware.sh <board>     orchestrates steps 1-6 below
tools/lib.sh                  shared (lead)
tools/build-kernel-deb.sh <board>    worker A
tools/Dockerfile.kmod                worker A
tools/build-kmods.sh <board> [name..] worker B
tools/build-vendor-debs.sh <board>   worker B
tools/make-uki.sh <board>            worker C (moved from debian/quectel-pi-h1/)
tools/make-flash-image.sh <board>    worker C
boards/<board>/
  board.env
  dts/*.dts
  kernel/patches/*.patch  kernel/*.config
  kmods/<name>.conf       out-of-tree driver descriptors
  rootfs/                 files shipped verbatim in the vendor deb (etc/systemd/...)
  flash/rawprogram0.xml  flash/fstab.extra
debian/<board>/... is gone except hw/ (bootaa64.efi, stub cache); recipes move
to debian/recipes/ (shared by all boards).
```

## Build order (build-firmware.sh)
1. `tools/build-kernel-deb.sh <board>` -> `$REPO/linux-image-$KVER_$KDEBVER_arm64.deb`,
   `linux-headers-$KVER_...deb` (+ linux-libc-dev is NOT put in the repo).
   Skipped when both debs with version $KDEBVER already exist in $REPO
   (`FORCE_KERNEL=1` rebuilds).
2. `tools/build-kmods.sh <board>` -> one deb per `kmods/*.conf`.
3. `tools/build-vendor-debs.sh <board>` -> `$VENDOR_PKG` deb.
4. `repo_index`; verify `$REPO/Packages` lists linux-image-$KVER at $KDEBVER.
5. debos with `-t kernelpackages:linux-image-$KVER,linux-headers-$KVER,<other repo pkgs>`
   `-t aptlocalrepo:...`, and `-t snapshot:$SNAPSHOT` only in pinned mode.
6. `tools/make-uki.sh <board>`, `tools/make-flash-image.sh <board>`.

## Kernel (worker A)
- Source: `$OUT/kernel/src` (git clone of qualcomm-linux/kernel, depth 1, tag
  $KERNEL_TAG; verify HEAD == $KERNEL_SRCREV else die). Each run:
  `git reset -q --hard && git clean -fdxq` then copy KERNEL_FILES, apply every
  `*.patch` from KERNEL_PATCH_DIRS in order (`git apply`, die on failure),
  copy KERNEL_DTS into arch/arm64/boot/dts/qcom/ and append
  `dtb-$(CONFIG_ARCH_QCOM) += <name>.dtb` to that Makefile if absent.
  `CLONE_ONLY=1` stops here.
- Objects: `$OUT/kernel/obj` (make O=), kept between runs for incremental builds.
- Config = what qcom-deb-images' scripts/build-linux-deb.py does for qcom-next
  (defconfig, then `merge_config.sh -m -r` of prune.config qcom.config +
  `debian/qcom-deb-images/kernel-configs/*.config` sorted) + meta-qcom
  `recipes-kernel/linux/linux-qcom-next/configs/*.cfg` + KERNEL_CONFIG_FRAGMENTS,
  then olddefconfig. Every fragment `=y/=m` line must survive (warn list).
- Build inside $KMOD_IMAGE as the calling uid (`-u $(id -u):$(id -g)`, HOME=/tmp)
  with `LOCALVERSION=$KERNEL_LOCALVERSION KDEB_PKGVERSION=$KDEBVER
  DEB_HOST_ARCH=arm64 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- bindeb-pkg`.
  Check `make -s kernelrelease` == $KVER before the long build.
- Results: linux-image + linux-headers debs -> `repo_put`. Print the sanity check
  (board DTB present in image deb, `dsi_bind` in msm.ko, vermagic).
- Write `$OUT/kernel/config-diff.txt`: `scripts/diffconfig` of the QLI
  config (`$SDK/out/flash/rootfs/boot/config-$KVER` if present) vs ours.

## Out-of-tree drivers (worker B)
`boards/<board>/kmods/<name>.conf` (shell, sourced):
```
KMOD_SRC=le2.1/meta-quectel/recipes-quectel/eth-pcie-drv/files/yt6801
KMOD_MAKE_ARGS='KDIR=$KBUILD'     # $KBUILD expands to the kernel obj dir
KMOD_AUTOLOAD=yes                 # write etc/modules-load.d/<name>.conf
KMOD_ENABLED=yes
```
Build in $KMOD_IMAGE against `$OUT/kernel/obj` (+ src mounted at the same path),
LOCALVERSION=$KERNEL_LOCALVERSION. Package `<board>-kmod-<name>` version
`$KDEBVER`, `Depends: linux-image-$KVER (= $KDEBVER)`, modules in
`lib/modules/$KVER/updates/`, postinst `depmod -a $KVER`. Strip nothing (we
built the kernel, BTF matches). vermagic must equal `$KVER SMP preempt mod_unload aarch64`
prefix check: `modinfo -F vermagic` starts with "$KVER ".

Vendor deb `$VENDOR_PKG` `$VENDOR_VER`: FIRMWARE_FILES -> lib/firmware/,
`boards/<board>/rootfs/` copied verbatim (systemd units + their wants symlinks),
`Depends: linux-image-$KVER (= $KDEBVER)`. No kernel modules any more
(the display drivers are in the kernel deb). `boards/<board>/kmods.conf` is deleted.
Both use `dpkg-deb --build --root-owner-group` and `repo_put`.

Move the two services that make-flash-image.sh writes today
(quectel-pi-h1-restore-mac.service, quectel-pi-h1-grow-rootfs.service) into
`boards/quectel-pi-h1/rootfs/etc/systemd/system/` + wants symlinks (worker B owns
these files; worker C deletes them from make-flash-image.sh).

## Image (worker C)
- versions.env: drop KERNEL_TAG/KERNEL_SRCREV/KVER/KVER_PKG (derived now); add
  `: "${DEBIAN_MODE:=rolling}"`, keep SNAPSHOT for pinned.
- fetch-upstream.sh: meta-qcom checkout must follow META_QCOM_TAG on re-run
  (fetch tag, checkout if different). le2.1/kernel clone becomes optional
  (`WITH_LE_KERNEL=1`, only for legacy Yocto tools); no DTS copy/sed into it.
  Containers: qcs6490-kmod:2.
- Recipes: move `debian/quectel-pi-h1/*.yaml` to `debian/recipes/` (git mv),
  build-firmware stages them into debian/qcom-deb-images/debos-recipes/.
  rootfs yaml: `$snapshot` default "" (upstream behaviour); in the local-repo
  block add `/etc/apt/preferences.d/local-kernel.pref`:
  ```
  Package: linux-image-* linux-headers-* linux-libc-dev
  Pin: release o=Qualcomm
  Pin-Priority: -1
  ```
  so QLI never supplies or upgrades the kernel (file stays in the image).
  Comments English, at most two lines each (replace the Chinese ones).
- make-uki.sh: generic; vmlinuz/initrd from rootfs boot/, DTB from
  `usr/lib/linux-image-$KVER/$DTB` inside the rootfs (no kernel tree builds),
  CMDLINE/UKI_NAME from board.env, output `$OUT/$UKI_NAME`.
- make-flash-image.sh: generic; fstab = root + ESP + `$FSTAB_EXTRA`; no kmod
  copying, no service writing; ESP file `$ESP_UKI_NAME`, `$BOOT_TITLE`,
  `$RAWPROGRAM` copied, `$FIREHOSE`, `$SYSTEM_GIB`; bootaa64 from
  `debian/<board>/hw/`. Translate Chinese messages/comments it touches.
- build-firmware.sh `<board>` (default: only board if exactly one exists).
- Move `boards/quectel-pi-h1/qcs6490-quectel-pi-h1.dts` to `dts/` (git mv);
  create `flash/rawprogram0.xml` (current heredoc) and `flash/fstab.extra`
  (persist line + its comment, in English).

## Rules (all workers)
- Read `skills/surgical-edits/SKILL.md`. Edit existing files with the edit tool;
  new/rewritten scripts may be written whole. No sed -i / python on sources.
- English only in code and comments; comments at most two lines.
- `bash -n` every script; `shellcheck` if installed.
- Do not run the 2-hour kernel build; `CLONE_ONLY=1` and config steps are fine.
- Do not touch files owned by another worker.
