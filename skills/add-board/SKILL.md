---
name: add-board
description: >-
  Bring a second board into this Debian SDK. The repository is laid out per
  board (firmware/, debian/<board>/, boards/<board>/) but the pipeline is
  hardcoded to one board: board name, UKI name, partition sectors, console,
  CPU count and service names live inside build-firmware.sh, make-uki.sh and
  make-flash-image.sh. Use when asked to "add a board", "support another
  SoC/EVK", "port this to board X", or when someone follows the one-line
  "Adding a board" note in README.md and ends up with a Pi H1 image again.
---

# add-board: adding a second board without shipping the first one's image

Read this before touching anything. The short "Adding a board" note in
`README.md` (new DTS + `boards/<name>/README.md` + two index lines) is **not
enough** — it predates the pipeline and misses every hardcoded board fact.

---

## 1. What is actually per-board today

| Layer | Where | Read by the pipeline? |
|---|---|---|
| Board facts (GPIO, I2C, mux, partitions, console) | `boards/<board>/README.md` | **no**, documentation only |
| In-tree module list | `boards/<board>/kmods.conf` | yes, but `BOARD` defaults to `quectel-pi-h1` |
| Board DTS/DTB | `firmware/<soc>-<board>.dts` | yes, paths hardcoded |
| Pipeline (recipe, UKI, flash layout) | `build-firmware.sh`, `debian/<board>/*`, `tools/make-flash-image.sh` | yes, **all board facts hardcoded** |

So `boards/<board>/` is a convention, not a mechanism. There is no single
machine-readable board definition, which is why every script carries its own
copy of "quectel-pi-h1", "console=ttyMSM0", "8 GiB", "start_sector=6".

## 2. Order of work — hardware first, then parameterise, then add the board

Do not start with the DTS. A second board built on the current scripts is the
first board's image with a different name.

### Phase A — establish the hardware facts (read-only)

1. **SoC and `soc_id`**: on a board running the vendor image, read
   `/proc/device-tree/compatible`, `/sys/devices/soc0/{soc_id,machine}`,
   `uname -r`, `/etc/os-release`. The `qcom-device-info` skill does this in one
   pass and can also parse a pasted capture.
2. **Partition table**: `lsblk -b -o NAME,SIZE,START,TYPE`, `sgdisk -p`, or the
   vendor recovery package's `partition_<storage>/rawprogram*.xml` +
   `partitions.conf`.
3. **Storage and sector size**: UFS / eMMC / NVMe, 512 B vs 4 KB. This sets
   `qdl -s` and `SECTOR_SIZE_IN_BYTES`.
4. **Firehose programmer**: `prog_firehose_<soc>_ddr.elf`.
5. **Console**: UART device name, baud, and how to enter EDL.
6. **Schematic**: GPIO map, power tree, display chain, Ethernet/PCIe, USB, Wi-Fi.
   Use `pdftotext` + `grep` to confirm a chip is really fitted — an SDK recipe
   is not evidence (`kmod-integrate §0 Check 2`).
7. **QLI version the SoC is supported by** (decides `META_QCOM_TAG`,
   `KERNEL_TAG`, `KVER_PKG`).

Stop here if any of these is missing. Writing a DTS from guesses wastes a flash
cycle per guess.

### Phase B — pick the upstream baseline

- Does `le2.1/meta-qcom` have a machine conf and does
  `le2.1/kernel/arch/arm64/boot/dts/qcom/` have a DTS for this SoC?
  If yes, derive from it. If no, this is a kernel backport job
  (`qcom-kernel-platform-backport`), not a board job.
- Write down one line: `baseline = <meta-qcom tag> + <kernel tag> + <DTS base>`.

### Phase C — parameterise the pipeline before adding the board

This phase must be a separate, reviewable commit with **no behaviour change**
when `BOARD=quectel-pi-h1`.

1. `boards/<board>/board.conf` — the missing single source of truth. One key per
   line: `SOC`, `DTS`, `DTB`, `UKI_NAME`, `KVER`, `STORAGE`, `FIREHOSE_ELF`,
   `EFI_START_SECTOR`, `SYSTEM_START_SECTOR`, `SECTOR_SIZE`, `SYSTEM_GIB`,
   `PART_LABEL_ROOT/EFI/PERSIST`, `CONSOLE`, `RCU_NOCBS`.
2. `build-firmware.sh` — add `BOARD`/`DTS`/`UKI_NAME`, read `board.conf`, and
   replace the hardcoded `debian/quectel-pi-h1/...`, `make-uki.sh`,
   `linux-quectel-pi-h1.efi`. **Pass `BOARD="$BOARD"` to
   `tools/build-vendor-debs.sh`** — today it silently defaults to the first
   board, so a second board would get the first board's vendor package.
3. `tools/build-vendor-debs.sh` — `BOARD`/`PKG` no longer fall back to a board
   name; require them or read `board.conf`.
4. `tools/make-flash-image.sh` — lift `UKI`, `DTB_REL` (currently a dead
   variable), `FW_ELF`, `STORAGE`, sectors, `SYSTEM_GIB` and the
   `PARTLABEL=` names out of the heredoc into variables sourced from
   `board.conf`. `rawprogram0.xml` must be generated from those values, never
   hand-edited per board.
5. `fetch-upstream.sh` — DTS install path and kernel `Makefile` registration
   driven by `BOARD`. Replace the existing `sed -i` with an idempotent append:
   `surgical-edits` §2 forbids pattern-rewrite of source, and a non-matching
   pattern silently fails to register the DTB.

### Phase D — board artefacts

- `boards/<board>/README.md` (facts from Phase A), `boards/<board>/docs/` (schematic).
- `firmware/<soc>-<board>.dts` — derive from the Phase B base; keep the SoC
  fallback compatibles (UBWC lookup needs them).
- `debian/<board>/make-uki.sh` — derive; rewrite `CMDLINE` (`console=` order
  matters, see `build/SKILL.md` Pitfall 5), `rcu_nocbs`, core count.
- `debian/<board>/rootfs-<board>.yaml` — derive; rename the vendor package, the
  `/usr/lib/<board>` paths and the first-boot service names.

### Phase E — verify in the cheapest order

1. **efi only** (a few seconds): flash a hand-written XML with one
   `<program ... label="efi"/>` entry. `make-flash-image.sh` does not generate
   an `efi-only.xml` despite what `flash/SKILL.md §7` says — write it.
   `qcom-boot-validate` watches the console and reports PASS/FAIL.
2. **rootfs**: full flash of efi + system, then confirm `login:`, `/` grown,
   `systemctl --failed` empty except known items.
3. **drivers and firmware**: `vendor-packaging` channel (deb + apimlocal repo),
   then `depmod -n`, `lsmod`, `dmesg` free of `-12`/`-22`.
4. **display/peripherals**: each gets its own objective check
   (`/dev/dri/card0`, `CanGraphical=yes`, `lspci`, `ip -br link`).

### Phase F — solidify

- `skills/README.md` "Board files" + `README.md` "Supported boards".
- `log/<date>-board-<name>/README.txt` with the commands and raw output behind
  every claim above.
- If the new board contradicts a chip-level skill (display, flash partition
  table), put the difference in `boards/<board>/README.md` and cross-reference
  it from the skill; do not fork the skill.

## 3. Hardcoded board facts to hunt down

Grep before declaring the pipeline parameterised:

```bash
grep -rn "quectel-pi-h1\|qcs6490\|ttyMSM0\|138758\|start_sector\|SYSTEM_GIB\|yt6801" \
    build-firmware.sh fetch-upstream.sh tools/ debian/ boards/
```

Known offenders (line numbers as of the deb packaging change):

| File | What |
|---|---|
| `build-firmware.sh` | recipe paths, `make-uki.sh` path, `linux-quectel-pi-h1.efi`, no `BOARD` at all |
| `tools/make-flash-image.sh` | `UKI`, `DTB_REL` (unused), `EFI/Linux/linux-qcm6490-idp.efi`, loader title, fstab `PARTLABEL`s, `yt6801` assertion, MAC service, grow-rootfs service, `start_sector=6/138758`, `prog_firehose_Qcm6490_ddr.elf`, `qdl -s ufs` |
| `debian/<board>/make-uki.sh` | `DTB_ARG` default, `PIDNAME`, `CMDLINE` (`console=`, `rcu_nocbs=0-7`) |
| `tools/build-vendor-debs.sh` | `BOARD`, `KVER`, `PKG` defaults; `firmware/*.bin` is global, not per board |
| `tools/build-kmods.sh` | `KMOD_IMAGE`, `LV=-qcom-next-20260826` |
| `tools/get-bootaa64.sh` | `DEST=debian/quectel-pi-h1/hw/` |
| `fetch-upstream.sh` | tags, DTS path, `sed -i` on the kernel Makefile |
| `skills/flash/SKILL.md §1` | partition table is this board's numbers |

## 4. Checklist

- [ ] SoC confirmed from the board itself, not from an SDK recipe
- [ ] `board.conf` exists and every script reads it
- [ ] `BOARD=quectel-pi-h1 ./build-firmware.sh` still produces the same image
      (compare file lists and `dpkg -l`, not checksums)
- [ ] `BOARD=<new> ./build-firmware.sh` produces an image with the new DTB,
      UKI name, console and partition sectors
- [ ] `rawprogram0.xml` sectors come from `board.conf`, not from the script
- [ ] vendor package installed by apt, `dpkg -l` has it
- [ ] flash efi only first; console shows the new `Machine model`
- [ ] every acceptance item recorded in `log/`, unverified items marked as such
