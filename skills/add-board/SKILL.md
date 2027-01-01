---
name: add-board
description: >-
  Add a second board to this Debian SDK: one directory boards/<board>/ (board.env,
  dts/, kernel/, kmods/, rootfs/, flash/) plus the DTB embedded in the UKI, and
  `./build-firmware.sh <board>` for everything else. Covers every board.env
  variable, what must stay shared (no board names in tools/ or build-firmware.sh),
  the order of work (hardware facts -> baseline -> board dir -> build -> flash
  efi first) and the acceptance checks. Use when asked to "add a board",
  "support another SoC/EVK", "port this to board X", "加板子", or when a build
  produces the previous board's image under a new name. Not for moving to a
  newer Qualcomm Linux release (see upgrade-qli).
---

# add-board: a board is one directory, and nothing else

Read [modularity](../modularity/SKILL.md) first: a board is one directory, and
no shared file may name it.

Everything board-specific lives under `boards/<board>/`. The shared scripts take
the board name and contain **no** board names — if adding a board requires
editing `tools/*.sh` or `build-firmware.sh`, that is a bug in the layout, not a
step in the procedure.

```
boards/<board>/
  board.env                     every board fact the pipeline reads (sourced by tools/lib.sh)
  README.md                     hardware notes, schematic sheet map, known-good state
  dts/<soc>-<board>.dts        board device tree, copied into the kernel tree
  kernel/board.config           config fragment merged after prune/qcom/kernel-configs
  kernel/patches/*.patch        real diffs against the upstream tag (git apply)
  kmods/<driver>.conf          out-of-tree driver descriptors (see vendor-packaging)
  rootfs/                       files shipped verbatim in the vendor deb (systemd units, modprobe.d)
  rootfs-btrfs/                 btrfs-only files packed as $BTRFS_PKG (ROOTFS_FS=btrfs)
  firmware/                     chip firmware blobs listed in FIRMWARE_FILES
  debs/                         prebuilt third-party debs (PREBUILT_DEBS_DIR)
  sources/                      board source packages (tools/build-source-debs.sh)
  topology/                     board audio/topology sources (build-tplg.sh, .m4)
  hw/                           git-ignored binary cache (bootaa64.efi, PE stub, firehose)
  flash/rawprogram0.xml         partition sectors for qdl
  flash/fstab.extra            extra /etc/fstab lines (root + ESP are generic)
  docs/                        schematic PDFs (large; keep out of the DTS)
```

## 1. `board.env` — every variable

Sourced by `tools/lib.sh:sdk_init`. Environment always wins
(`${VAR:=default}`), so a one-off experiment can override any line. Paths are
relative to the SDK root.

| Variable | Example | Used by |
|---|---|---|
| `BOARD_NAME` | `Quectel Pi H1` | package descriptions, UKI title, build banner |
| `SOC` | `qcs6490` | informational metadata only; shared scripts do not read it |
| `ROOTFS_FS` | `btrfs` (default from `config.env`) | `ext4` or `btrfs`; may be overridden in `board.env` |
| `BOARD_KERNEL_REV` | `26quecpih1` | `KDEBVER = $KVER-$BOARD_KERNEL_REV`; bump **only in the commit that lands** a patch/fragment/DTS change (a stamp detects the edit, see `build` §5b) |
| `KERNEL_PATCH_DIRS` | `boards/quectel-pi-h1/kernel/patches` | `build-kernel-deb.sh`, applied in order |
| `KERNEL_FILES` | `src:dst-in-tree` lines | driver sources (`boards/<board>/kernel/drivers/`) copied into the kernel tree before patching |
| `KERNEL_DTS` | `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts` | copied to `arch/arm64/boot/dts/qcom/` + registered in its Makefile |
| `KERNEL_CONFIG_FRAGMENTS` | `boards/quectel-pi-h1/kernel/board.config` | last fragment in the config merge |
| `DTB` | `qcom/qcs6490-quectel-pi-h1.dtb` | embedded in the UKI (path inside `usr/lib/linux-image-$KVER/`) |
| `BTRFS_ROOTFS_DIR` | `boards/quectel-pi-h1/rootfs-btrfs` | files packed into the btrfs-only `$BTRFS_PKG` deb |
| `BTRFS_PKG` | `quectel-pi-h1-snapctl` | btrfs-only deb name |
| `BTRFS_VER` | `1` | btrfs-only deb version |
| `VENDOR_PKG` | `quectel-pi-h1-vendor` | vendor deb name |
| `VENDOR_VER` | `26` | vendor deb version |
| `FIRMWARE_FILES` | `…/lt9611uxd-firmware/LT9611UXD.bin` | copied to `/lib/firmware/` |
| `PREBUILT_DEBS_DIR` | `boards/quectel-pi-h1/debs` | optional prebuilt debs published via `repo_put` |
| `PREBUILT_DEBS_REQUIRE_KERNEL` | `yes` | require every prebuilt deb to depend on `linux-image-$KVER` |
| `UKI_NAME` | `linux-quectel-pi-h1.efi` | artifact name in `out/<board>/` |
| `ESP_UKI_NAME` | `linux-qcm6490-idp.efi` | file name the **board UEFI** loads from the ESP (not necessarily `UKI_NAME`) |
| `BOOT_TITLE` | `Quectel Pi H1 - Debian 13 (…kernel)` | ESP boot entry title |
| `CMDLINE` | `root=/dev/disk/by-partlabel/system … console=tty0 console=ttyMSM0,115200n8` | kernel cmdline inside the UKI |
| `RAWPROGRAM` | `boards/quectel-pi-h1/flash/rawprogram0.xml` | partition layout for `qdl` |
| `FIREHOSE` | `prog_firehose_Qcm6490_ddr.elf` | programmer the flash command references |
| `SYSTEM_GIB` | `12` | `system.img` size (grown to the partition on first boot) |
| `SYSTEM_PARTLABEL` | `system` | root partition label and filesystem label in fstab/images |
| `EFI_PARTLABEL` | `efi` | ESP partition label in fstab and `mkfs.vfat -n` |
| `ESP_SIZE_MIB` | `512` | `efi.img` size in MiB |
| `ESP_FAT_SECTOR_SIZE` | `4096` | FAT sector size, matching the storage logical block size |
| `STORAGE_TYPE` | `ufs` | `qdl -s <storage>` hint in build/flash output |
| `FSTAB_EXTRA` | `boards/quectel-pi-h1/flash/fstab.extra` | extra `/etc/fstab` lines |

Derived, never written in `board.env`: `KERNEL_TAG`, `KERNEL_SRCREV`,
`KERNEL_LOCALVERSION`, `LINUX_VERSION`, `KVER`, `KDEBVER` (from
`le2.1/meta-qcom`, see `kernel-build §1`), plus `OUT=out/<board>`,
`REPO=$OUT/local-repo`, `DEBIAN_MODE`, `SNAPSHOT`, `META_QCOM_TAG`,
`QCOM_DEB_IMAGES_COMMIT` (from `versions.env`), `KMOD_IMAGE`, `DEBOS_IMAGE`.

## 2. What is shared, and must stay shared

| Path | Contents |
|---|---|
| `versions.env` | upstream pins (QLI release, debos recipes commit, rolling/pinned) |
| `build-firmware.sh` | orchestrates kernel → drivers → vendor deb → rootfs → UKI → images |
| `tools/*.sh` | the six stages; all take `<board>` |
| `debian/recipes/*.yaml` | debos recipes, one set for every board |
| `boards/<board>/hw/` | git-ignored board binary cache (`bootaa64.efi`, arm64 `linuxaa64.efi.stub`, firehose programmer) |
| `skills/`, `AGENTS.md` | documentation |

Board binary caches live only under `boards/<board>/hw/`; recipes and the UKI
builder live in `debian/recipes/` and `tools/`.

## 3. Order of work

### Phase A — hardware facts (read-only)

Do not start with the DTS; a board written from guesses costs one flash cycle
per guess. Collect, from a board running the vendor image:

1. `cat /proc/device-tree/compatible`, `/sys/devices/soc0/{soc_id,machine}`,
   `uname -r`, `/etc/os-release`.
2. Partitions: `lsblk -b -o NAME,SIZE,START,TYPE`, `sgdisk -p`, or the vendor
   `rawprogram*.xml` + `partitions.conf`.
3. Storage and sector size (UFS/eMMC/NVMe, 512 B vs 4 KB) — sets
   `SECTOR_SIZE_IN_BYTES` in `rawprogram0.xml`.
4. Firehose programmer, console device + baud, EDL entry method.
5. Schematic (`pdftotext` + `grep`): display chain, Ethernet/PCIe, USB, Wi-Fi.
   A driver recipe in the SDK is **not** evidence the chip is fitted.
6. Which QLI release supports the SoC — that is `META_QCOM_TAG`, and it decides
   the kernel.

### Phase B — baseline

Does `le2.1/meta-qcom` have a machine conf, and does the kernel tree have a
DTS for this SoC? If yes, derive from it. If no, this is a kernel backport
(`qcom-kernel-platform-backport`), not a board job. Write the one-line answer
down: `baseline = <meta-qcom tag> + <kernel tag> + <DTS base>`.

### Phase C — board directory

```bash
mkdir -p boards/<board>/{dts,kernel/patches,kmods,rootfs,flash,docs}
cp boards/quectel-pi-h1/board.env boards/<board>/board.env   # then edit every line
```

If the board needs no local kernel patches or drivers, delete the empty
directories rather than leaving them: the directory listing is the build list
for `kmods/` (an empty `kmods/` makes `build-kmods.sh` stop with "nothing to
build").

### Phase D — build

```bash
./fetch-upstream.sh                  # QLI layers + containers (once per pin)
CLONE_ONLY=1 tools/build-kernel-deb.sh <board>    # do the patches still apply?
CONFIG_ONLY=1 tools/build-kernel-deb.sh <board>   # config merge + kernelrelease check
./build-firmware.sh <board>          # everything (hours)
```

`./build-firmware.sh` with no argument only works when exactly one board exists
— it refuses to guess between two.

### Phase E — verify in the cheapest order

1. **efi only** (~seconds): write a one-entry XML with just
   `<program … label="efi"/>` (or use `BOOT_TITLE`/`ESP_UKI_NAME` output) and
   confirm the serial console prints the new `Machine model:`.
2. **rootfs + system**: full flash, `login:`, `df -h /` grown,
   `systemctl --failed` empty.
3. **drivers/firmware**: `depmod -n`, `lsmod`, `dmesg` free of `-12`/`-22`.
4. **peripherals**: each gets an objective check (`/dev/dri/card0`,
   `lspci -nn`, `ip -br link`, `ethtool`).

### Phase F — solidify

- `boards/<board>/README.md`: facts from Phase A, schematic sheet map,
  known-good state.
- `skills/README.md` board list + `README.md` "Supported boards".
- `log/<date>-board-<name>/README.txt`: commands and raw output behind every
  claim. Unverified items are labelled as such there and in the README.

## 4. Traps

| Trap | Symptom | Cause |
|---|---|---|
| Board name in a shared script | new board builds the old board's image | parameterise via `board.env`; `grep -rn quectel-pi-h1 tools/ build-firmware.sh` must be empty |
| `ESP_UKI_NAME` = `UKI_NAME` assumed | board ignores the ESP and boots the vendor kernel | the vendor UEFI loads one hardcoded file name |
| `console=` order | serial shows logs, typing does nothing | Linux takes the **last** `console=` as `/dev/console` |
| same version, new content | new kernel deb installed on the board changes nothing | apt will not replace an equal version: use `dpkg -i` or reflash. Local rebuilds need no bump — stamps rebuild by content and stage 5 reinstalls the repo version |
| DTB from `dtb_a` | 7.9 s SError panic | the vendor partition holds a 6.6 DTB; embed ours in the UKI |
| `KERNEL_FILES` path typo | `missing KERNEL_FILES source …` | paths are `<repo file>:<path in tree>`, relative to the SDK root |

## 4a. Nothing about Quectel Pi H1 is generic — read this before copying it

The first board (Quectel Pi H1) made three choices that only make sense together
with its display hardware. Copying them blindly onto a different board costs at
least one hardware bring-up per item.

| Copied thing | Why it is Pi-H1-specific | What to do on a new board |
|---|---|---|
| a board's `/etc/modprobe.d/lt9611-uxd-only.conf` (now in `boards/<board>/rootfs/`) and the GIS session wrapper | board display logic that would otherwise leak into a shared recipe | keep such files under `boards/<board>/rootfs/` (vendor deb); the shared recipe stays board-agnostic |
| `boards/quectel-pi-h1/kernel/patches/0002-*` (UXC defers to the panel) | it reads the vendor `lcd_info` symbol, which only exists because the vendor UXD driver defines it | either carry the same vendor tree, or re-implement the arbitration without the symbol: `depends-on = <&panel_ws>` in the DTS plus each bridge deciding from its own I2C answer |
| Display drivers built into the kernel deb (`CONFIG_DRM_LONTIUM_LT9611*`) | the msm core needs `patches/0001-dsi-bind-*`, which is Image code; a matching bridge module cannot be shipped independently of that kernel | keep drivers with the kernel deb, or ship them as kmods **with** `Depends: linux-image-$KVER (= $KDEBVER)` and accept the same lockstep |
| `boards/<board>/rootfs/etc/modules-load.d/lt9611.conf` | loads two bridges that only exist on this board | nothing to copy: a board without these chips must not load them |
| A single kernel build per board | each board pays a full ~30 min cold build for a few config fragments and patches | with several boards that differ only slightly, use one shared kernel plus `of_machine_is_compatible()`-guarded patches and per-board DTBs |

The underlying rule: anything that names a chip, a GPIO or a service belongs in
`boards/<board>/`; `debian/recipes/`, `tools/` and `build-firmware.sh` must stay
board-agnostic. Check with `grep -rn quectel-pi-h1 tools/ build-firmware.sh
debian/recipes/` before proposing a new board.

## 5. Acceptance criteria

| Check | Command | Expected |
|---|---|---|
| no board names in shared code | `grep -rn quectel-pi-h1 tools/ build-firmware.sh` | no output |
| board discovered | `./build-firmware.sh` (with 2 boards) | dies asking for a name |
| artifacts isolated | `ls out/<board>/` | `local-repo/ rootfs.tar <UKI_NAME> flash/ kernel/` |
| kernel is ours | `dpkg -l 'linux-image-*'` on the board | `$KDEBVER` from `versions.env` |
| DTB is ours | `cat /proc/device-tree/model` | the new board's model string |
| console | serial `login:` and a working keyboard | serial is the primary console |

Not verified: no second board has been brought up with this layout yet — the
Quectel Pi H1 is the only board directory, and it is the one the pipeline was
validated on.
