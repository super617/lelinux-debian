# lelinux-debian

Build **Debian** firmware for Qualcomm boards using the **Qualcomm Linux
(LE/QLI) kernel**, without touching the vendor boot chain.

The SDK is deliberately board-agnostic: board specifics live in one device-tree
source plus a couple of build variables, so additional SoCs/boards (e.g. other
QCS/QRB parts and the IQ-series EVKs) can be supported by adding a board, not by
forking the pipeline.

Current status: the pipeline is **validated end-to-end on Quectel Quectel Pi H1
(QCS6490)**. Other boards are supported by the same machinery but have not been
verified here — see [Adding a board](#adding-a-board).

---

## How it works

The upstream `qcom-deb-images` project already knows how to build Debian rootfs
images with a Qualcomm kernel, and knows the Qualcomm board list. This repo adds
what it does not cover:

1. **Kernel from source** — the kernel is built from the tag `meta-qcom` pins,
   with local patches, and shipped as `linux-image` / `linux-headers` debs. The
   QLI prebuilt kernel is never installed (`skills/kernel-build`).
2. **Board bring-up** — one `boards/<board>/` directory (DTS, config fragment,
   driver descriptors, systemd units, flash layout); the board DTB is embedded
   in the UKI so the vendor `dtb_a` partition does not have to be trusted.
3. **Vendor resources as debs** — out-of-tree drivers, chip firmware, board
   files and optional prebuilt/third-party debs (kernel-pinned and validated)
   all reach the rootfs through a local apt repo (`skills/vendor-packaging`).
4. **A safe flash path** — replace only `efi` and `system`; never rewrite GPT or
   the signed boot chain.
5. **Rolling or pinned userland** — `DEBIAN_MODE` selects live apt mirrors or a
   fixed snapshot (`skills/rootfs-update`).

```
  meta-qcom tag ──► kernel deb (patched) ──┐
                                           ├──► local apt repo ──► Debian rootfs
  Debian trixie (+ rolling | snapshot) ────┘                             │
                                                                        v
  board DTS ──► arm64 UKI (kernel + initrd + .dtb) ──► efi.img ──► qdl ──► board
                                          rootfs ──► system.img ──┘
```

---

## Which kernel do I get (the core of the LE/QLI pin)

A LE/QLI release is defined by a `meta-qcom` git tag. That tag pins the kernel,
and this SDK builds that kernel itself (`skills/kernel-build`) — nothing here
types a kernel version.

How it resolves for QLI 2.1 — the recipe for any other release:

| Step | Where | Value for QLI 2.1 |
|---|---|---|
| Release tag | `versions.env` -> `META_QCOM_TAG` | `qli-2.1.1` (2026-10-01) |
| Kernel version | `recipes-kernel/linux/linux-qcom-next_git.bb` `LINUX_VERSION` | **7.2** |
| Kernel revision | same file `SRCREV` | `d49c3386` = tag `qcom-next-7.2-20260826` |
| `uname -r` | derived (`tools/lib.sh:kernel_pins`) | `7.2.0-qcom-next-20260826` |
| Debian version | derived | `7.2.0-qcom-next-20260826-5quecpih1` |
| apt snapshot | `SNAPSHOT` (only when `DEBIAN_MODE=pinned`) | `20261001T000000Z` |

**The trap this avoids**: `linux-image-qcom-next` is a *rolling metapackage*.
What it resolves to drifts even inside one snapshot — on 2026-12-11 it pointed at
`7.3.0-rc2`, which is not the 2.1 kernel. It is never installed: the image runs
the kernel this SDK builds, and `/etc/apt/preferences.d/local-kernel.pref` pins
every `linux-image-*` / `linux-headers-*` / `linux-libc-dev` at
`Pin-Priority: -1`.

Resolved metapackage per snapshot (measured, for reference):

| Snapshot | resolves to | matches QLI 2.1? |
|---|---|---|
| `20261001T000000Z` | `7.2.0+20260826` | yes |
| `20261101T000000Z` | `7.3.0+git20261030` | no |
| `20261201T000000Z` | `7.4.0~rc3+git20261124` | no |

---

## Quick start

```bash
git clone https://github.com/super617/lelinux-debian.git
cd lelinux-debian

./fetch-upstream.sh          # fetch pinned upstream trees + build containers (once)
                             # also links the Qualcomm agent skills into ~/.agents/skills
./build-firmware.sh quectel-pi-h1   # build everything (gnome desktop by default)

# flash (hold the board's USB_BOOT button while powering on for EDL)
cd out/quectel-pi-h1/flash
qdl -s ufs -i . prog_firehose_<soc>_ddr.elf rawprogram0.xml
```

`VARIANT=console ./build-firmware.sh quectel-pi-h1` is much smaller and roughly
twice as fast — use it while iterating. With exactly one directory in `boards/`
the board argument may be omitted.

Requirements: `qdl >= 2.1`, `adb`, `fakeroot`, `mke2fs`, `mtools`, `curl`,
`dpkg-deb`, plus either Docker or the native packages below. About 15 GB free
disk per build.

Generated build output is not committed: the arm64 PE stub is downloaded on
first use, the vendor-signed ESP loader is extracted locally by
`tools/get-bootaa64.sh`, and `qdl` is built from upstream at a pinned commit by
`tools/get-qdl.sh` (`qdl` is not packaged by most distros; without this script
flashing fails with `qdl: command not found`). Known tracked binary exceptions:
the two ~90 MB `camx-camera` `.deb` files under `boards/quectel-pi-h1/debs/`
and `ubuntu/debs/` are still in git; they are kept as a known tracked-binary
exception and are not removed here.

The Qualcomm agent skills (`qcom-*`) are *not* files in this repo either. They
come from upstream `qcom-linux-skills` (cloned into `third_party/`, gitignored)
plus `qcom-deb-images/skills`, and `./fetch-upstream.sh` links them into
`~/.agents/skills` (and `~/.claude`, `~/.codex`, `~/.cursor`) so a fresh clone
behaves the same on any machine. Because the checkout lives inside the SDK, not
in `$HOME`, two users (or two SDK checkouts) never share mutable state.

Afterwards `.pi/extensions/qcom-skills.ts` re-checks at every agent session
start (throttled to once per 6 h) and reports only when something changed.
Manual control: `./tools/qcom-skills.sh update|status|list|exclude`,
`/qcom-skills` inside a session, or `autoupdate on` for a daily user timer.

---

## Docker or native? (both are supported)

Two things in the pipeline want versions newer than older distros ship:

| Step | Needs | Why |
|---|---|---|
| rootfs (debos) | debos ≥ 1.1.5, mmdebstrap ≥ 1.5.7, qemu-user-static | `sectorsize` support; mmdebstrap needs real uid/gid mapping |
| UKI (ukify) | `systemd-ukify` (systemd ≥ 252) | `ukify` does not exist in older systemd |
| out-of-tree drivers | aarch64 **gcc 14.x** | the kernel was built with gcc 14.2; gcc 11 rejects `-fmin-function-alignment=8` |
| image assembly | `fakeroot`, `mke2fs`, `mtools` | needs fake root ownership |
| building a DTB | host `dtc` only | no cross compiler required |

**Container mode (default).** Everything above runs inside two images
(`debos-trixie:3`, `qcs6490-kmod:4`) that `fetch-upstream.sh` builds once. This is
the path that works on any host, including Ubuntu 22.04 whose native debos is
1.0.0, systemd 249 has no `ukify`, and cross gcc is 11.

```bash
./fetch-upstream.sh                 # builds the container images
./build-firmware.sh quectel-pi-h1
```

**Native mode.** On a **Debian 13** host every version requirement is already
met, so Docker can be skipped entirely:

```bash
sudo apt install debos mmdebstrap systemd-ukify \
     gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
     qemu-user-static binfmt-support \
     fakeroot mke2fs-tools mtools dosfstools e2fsprogs \
     xmlstarlet python3-defusedxml python3-jsonschema python3-pexpect \
     ca-certificates curl git make bc flex bison libelf-dev libssl-dev

# build without containers
USE_NATIVE=1 ./build-firmware.sh quectel-pi-h1
USE_NATIVE=1 ./tools/build-kmods.sh quectel-pi-h1 yt6801
```

`USE_NATIVE=1` skips the `docker run` wrappers and calls `debos`, `ukify` and the
cross toolchain directly. Notes for native mode:

- `debos` must be ≥ 1.1.5 — check with `debos --version`. If the distro's
  package is older, either use container mode or install debos from source.
- mmdebstrap still needs to run as root (or with `unshare -r`); running
  `build-firmware.sh` under `sudo` is the simplest option, but keep `fakeroot`
  *outside* sudo for the image assembly step (`make-flash-image.sh` handles this).
- `ukify` must be present as `ukify` (Debian ships it in `systemd-ukify`).
- On an ARM64 host, drop `gcc-aarch64-linux-gnu` and set
  `CROSS_COMPILE=` — everything builds natively and much faster.

An experimental, unsupported Ubuntu 26.04 flow also exists
(`build-firmware-ubuntu.sh`, `ubuntu/`). It is a separate second pipeline that
hardcodes board facts and writes the rootfs directly instead of using the deb
channel; treat it as legacy/experiment and use `./build-firmware.sh` for
supported Debian images.

---

## Documentation — read these, they carry the hard-won details

Skills live in `skills/<name>/SKILL.md`; `.agents/skills` is a symlink to that
directory so coding agents discover them automatically. Any new guide must be
English and follow [skills/skill-authoring/SKILL.md](skills/skill-authoring/SKILL.md).

| Skill | Contents |
|---|---|
| [skills/modularity/SKILL.md](skills/modularity/SKILL.md) | Highest-priority engineering discipline: module boundaries, file placement, board-agnostic shared code, decoupling rules |
| [skills/build/SKILL.md](skills/build/SKILL.md) | Seven-stage build pipeline and the measured pitfalls (arm64 UKI stub, `fakeroot` ownership, DTB base, `console=` order, …) |
| [skills/kernel-build/SKILL.md](skills/kernel-build/SKILL.md) | Kernel deb: pins derived from `meta-qcom`, config merge order, local patches, `CLONE_ONLY`/`CONFIG_ONLY`, artifacts |
| [skills/kernel-driver-debug/SKILL.md](skills/kernel-driver-debug/SKILL.md) | Fast driver loop: build only the modules, push the `.ko`, reload and read dmesg |
| [skills/reliable-swarm-workflow/SKILL.md](skills/reliable-swarm-workflow/SKILL.md) | Multi-agent task split, delegation contracts, independent review, acceptance gates, failed-fix loops, handoff |
| [skills/known-issues/SKILL.md](skills/known-issues/SKILL.md) | Open defects, unverified paths and the work order before changing anything |
| [skills/supported-chips/SKILL.md](skills/supported-chips/SKILL.md) | What is actually supported: the SoC/board build target, each fitted peripheral chip with its driver/firmware path and the `log/` evidence, and what is explicitly not supported |
| [skills/kmod-integrate/SKILL.md](skills/kmod-integrate/SKILL.md) | Adding a third-party driver: vermagic matching, cross-toolchain, API adaptation, autoload, PCIe enablement |
| [skills/vendor-packaging/SKILL.md](skills/vendor-packaging/SKILL.md) | The single deb channel: producers, `repo_put`, `aptlocalrepo`, ownership criteria |
| [skills/rootfs-update/SKILL.md](skills/rootfs-update/SKILL.md) | Rolling vs pinned userland, what `apt upgrade` on the board may move, `apt-snapshot-toggle` |
| [skills/add-board/SKILL.md](skills/add-board/SKILL.md) | Adding a board: every `board.env` variable, layout, order of work |
| [skills/upgrade-qli/SKILL.md](skills/upgrade-qli/SKILL.md) | Moving to a newer LE/QLI release, in dependency order |
| [skills/flash/SKILL.md](skills/flash/SKILL.md) | EDL entry, `qdl`, what is and is not written, verification, iteration cost, rollback, symptom→cause table |
| [skills/btrfs-snapctl/SKILL.md](skills/btrfs-snapctl/SKILL.md) | btrfs rootfs snapshots, subvolume switch, rollback, backup/restore, on-demand `snapctl init` |
| [skills/display/SKILL.md](skills/display/SKILL.md) | Display bring-up: three independent black-screen causes, why out-of-tree DRM modules break |
| [skills/audio-wcd9370/SKILL.md](skills/audio-wcd9370/SKILL.md) | Audio bring-up: WCD9370 headset/headset mic, AW8010 line out, board UCM, q6apm topology alias, rootfs repack |
| [skills/atci-factory-debug/SKILL.md](skills/atci-factory-debug/SKILL.md) | AT/ATCI factory debug: AT port, `ATI`/`AT+QMAC`/`AT+QFCT`, factory flag, ACM gadget, fan control |
| [skills/ramdump-parse/SKILL.md](skills/ramdump-parse/SKILL.md) | Collect and parse crash ramdumps, recover panic dmesg, read SBL1/PMIC reset evidence |
| [skills/surgical-edits/SKILL.md](skills/surgical-edits/SKILL.md) | How to modify a tracked file: `edit` tool, English-only, ≤2-line comments |
| [skills/skill-authoring/SKILL.md](skills/skill-authoring/SKILL.md) | How to add a skill here: required path, English-only, frontmatter contract, body structure. **Read before writing another skill.** |
| [skills/sdk-faq/SKILL.md](skills/sdk-faq/SKILL.md) | FAQ / lessons learned: measured conclusions, abandoned approaches and vendor traps (first entry: CamX to V4L2 zero-copy) |

---

## Layout

```
build-firmware.sh            one-shot build: kernel -> drivers -> vendor deb -> source debs -> repo index -> rootfs -> UKI -> flash
fetch-upstream.sh            fetch pinned upstream trees + docker images
versions.env                 upstream pins (META_QCOM_TAG is the kernel pin)
AGENTS.md                    rules for agents working in this tree
skills/                      the operational guides (index: skills/README.md)
boards/<board>/              every board fact: board.env, dts/, kernel/, kmods/, sources/,
                             rootfs/, rootfs-btrfs/, firmware/, debs/, topology/, flash/, docs/
                             hw/ is the target location for the binary cache (migration pending)
debian/recipes/              debos recipes (shared); debian/<board>/hw/ = legacy PE stub cache
le2.1/meta-qcom/             LE/QLI release tag (kernel pin lives here)
tools/                       the seven build stages, image assembly, helpers, gates, dockerfiles
  lib.sh                       sdk_init / kernel_pins / repo_put / repo_index
  build-kernel-deb.sh          kernel -> linux-image + linux-headers debs
  build-kmods.sh               one deb per boards/<board>/kmods/*.conf
  build-vendor-debs.sh          chip firmware + rootfs + optional prebuilt debs -> local repo
  build-source-debs.sh         board-owned source packages -> one deb each
  update-rootfs.sh             incremental local-repo update of rootfs.tar
  run-debos.sh                 debos container wrapper
  make-uki.sh                  arm64 UKI with the embedded board DTB
  make-flash-image.sh          efi.img + system-small.img + rawprogram0.xml
  get-qdl.sh                   build + install the pinned qdl (EDL flasher)
  qcom-skills.sh               link/update the Qualcomm agent skills (install|update|status)
  bench-ethernet.sh            iperf3 NIC benchmark (checks link speed first)
  check-skills.sh              skill discovery lint
  check-all.sh                 read-only repository gate
out/<board>/                 artifacts: local-repo/, kernel/, rootfs.tar, UKI, flash/
```

Fetched at setup time (not tracked — hundreds of MB to several GB):

```
debian/qcom-deb-images/      upstream debos recipes (overlays/ is required)
le2.1/meta-qcom/             LE/QLI release tag (the kernel pin)
le2.1/kernel/                optional legacy Yocto checkout (WITH_LE_KERNEL=1); the
                             Debian kernel is cloned into out/<board>/kernel/src
```

---

## Supported boards

| Board | SoC | Status |
|---|---|---|
| Quectel Quectel Pi H1 | QCS6490 | **validated** (see below) |
| other QCS/QRB and IQ-series EVKs | — | supported by the pipeline; not yet verified here |

### Validated result — Quectel Pi H1 (QCS6490)

```
Linux version 7.2.0-qcom-next-20260826 ...              <- QLI 2.1 kernel
Machine model: Quectel Technologies, Inc. Quectel Pi H1   <- board DTB matched
EXT4-fs (sda3): mounted filesystem ... r/w
[  OK  ] Reached target graphical.target
Debian GNU/Linux 13 debian ttyMSM0
debian login:

$ uname -r            -> 7.2.0-qcom-next-20260826
$ df -h /             -> 114G  3.0G  106G   3%      (auto-grown)
$ lspci -nn           -> 01:00.0 Ethernet [0200]: YT6801 [1f0a:6801]
$ ethtool eth0        -> Speed: 1000Mb/s  Duplex: Full  Link detected: yes
$ ping -c3 <gateway>  -> 3/3, 0% loss, 0.589 ms
$ wget http://<host>/ -> download OK (server log: 200)
```

Board specifics for this one board (verified against its schematic):

| Item | Value |
|---|---|
| On-board NIC | YT6801SH on **PCIe0** (PCIe1 is an unpopulated M.2 FPC) |
| PCIe0 supply / PERST# | `rtl8111h_3v3_vreg` (`tlmm 116`) / `tlmm 87` |
| R8168 | not present on this board; no driver source shipped |
| Factory data | `persist` partition holds `mac_addr`; the driver returns `-EPROBE_DEFER` until `/var/persist` exists |

The image mounts `persist` and installs `quectel-pi-h1-restore-mac.service` so `eth0`
carries the factory MAC rather than a random one.

---

## Adding a board

A board is one directory, and nothing else:

```
boards/<board>/
  board.env       every fact the pipeline reads (see skills/add-board §1 for the list)
  README.md       schematic sheet map, GPIO/I2C map, known-good state
  dts/            board device tree (registered in the kernel's qcom Makefile by KERNEL_DTS)
  kernel/         board.config fragment + patches/ (+ drivers/)
  kmods/          kmods/<name>.conf + kmods/src/ for out-of-tree drivers
  sources/        board-owned source packages, built by tools/build-source-debs.sh
  rootfs/         files shipped verbatim in the vendor deb (systemd units etc.)
  rootfs-btrfs/   files only for ROOTFS_FS=btrfs (separate $BTRFS_PKG deb)
  firmware/       chip firmware blobs listed in FIRMWARE_FILES
  debs/           prebuilt/third-party debs (validated, installed via local repo)
  topology/       board audio/other topology data
  flash/          rawprogram0.xml (partition sectors) + fstab.extra
  docs/           schematic PDFs and board notes
  hw/             binary cache target location (migration pending; today debian/<board>/hw/)
```

Then `./build-firmware.sh <board>`. The shared scripts are required to contain
no board names (see [skills/modularity/SKILL.md](skills/modularity/SKILL.md);
open debts are tracked in [skills/known-issues/SKILL.md](skills/known-issues/SKILL.md)):
if adding one needs an edit there, that is a bug in the layout.

The order of work (hardware facts → baseline → board dir → build → flash efi
first), every `board.env` variable and the acceptance checks are in
[skills/add-board/SKILL.md](skills/add-board/SKILL.md).

The upstream project's own `skills/qcom-deb-add-board` guide applies to the
`qcom-deb-images` board list if you also want `make flash` to emit a full
vendor-style flash bundle. This repo instead only replaces `efi` and `system`,
which is safer and board-independent.

---

## Limitations (current board)

| Item | Status |
|---|---|
| Kernel / userspace / boot / adb / serial | working |
| Auto-grow rootfs to full partition | working |
| On-board gigabit Ethernet (PCIe0) | working, incl. factory MAC and TCP data path |
| GNOME desktop + `gnome-initial-setup` | installed, `gdm` active |
| **Display output** | **working.** `card0-HDMI-A-1` connected, 2560x1440, GNOME on Wayland, image visible. The LT9611UXD driver is built in-tree, its MCU firmware is vendored, and DSI reaches the bridge via the tlmm6 mux; **no Qualcomm driver is modified** - see [skills/display/SKILL.md](skills/display/SKILL.md) |
| Audio | working: WCD9370 headset, headset mic and AW8010 line out - see [skills/audio-wcd9370/SKILL.md](skills/audio-wcd9370/SKILL.md); HDMI audio is untested |
| 40-pin / fan | untested |
| WLAN | disabled — the pinned kernel crash-loops on the older `wpss` firmware |

---

## Iteration cost (why the split matters)

| Changed | Reflash | Time |
|---|---|---|
| DTB (embedded in the UKI) | `efi` only | ~3 s |
| rootfs or kernel modules | `system` | ~60 s |
| boot chain | never (vendor-signed) | — |

Because the DTB lives **inside the UKI**, device-tree work never requires
rebuilding `system.img`. `make-flash-image.sh` only emits `rawprogram0.xml`
(efi + system), so the efi-only XML has to be written by hand for that case:

```xml
<data>
  <program start_sector="6" size_in_KB="524288.0" physical_partition_number="0"
           partofsingleimage="false" file_sector_offset="0"
           num_partition_sectors="131072" readbackverify="false"
           filename="efi.img" sparse="false" start_byte_hex="0x6000"
           SECTOR_SIZE_IN_BYTES="4096" label="efi"/>
</data>
```

---

## Credits / upstream

- [qualcomm-linux/qcom-deb-images](https://github.com/qualcomm-linux/qcom-deb-images) — debos recipes (BSD-3-Clause-Clear)
- [qualcomm-linux/meta-qcom](https://github.com/qualcomm-linux/meta-qcom) — LE/QLI layers (MIT)
- [qualcomm-linux/kernel](https://github.com/qualcomm-linux/kernel) — `qcom-next` kernel
- The vendor network driver (`yt6801`) is a GPL kernel driver, adapted in place
  under `boards/<board>/kmods/src/`; `ADAPTATIONS.md` records every change.
- The ESP fallback loader `bootaa64.efi` is a vendor-signed binary and is not
  redistributed; `tools/get-bootaa64.sh` extracts it locally.
