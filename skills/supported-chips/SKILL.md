---
name: supported-chips
description: >-
  What this SDK actually supports, split into SoC/board build targets and the
  fitted peripheral chips with an enabled driver/firmware path, each with its
  evidence file and verification state. Use when asked "which chips does this
  SDK support", "what hardware is supported", "支持哪些芯片", "does the WiFi
  QCA1023 / QCA9377 work", "is YT6801 / Goodix / LT9611 / WCD9370 / AW8010 /
  Iris / Adreno supported", or before promising a board feature in a document.
  Do not read a compatible string in the kernel DTS as support: this skill is the
  list of measured facts. Adding another board is skills/add-board; a newer
  SoC or QLI release is skills/upgrade-qli; display and audio detail is in
  skills/display and skills/audio-wcd9370.
---

# supported-chips: what is really supported, and on what evidence

Scope: the hardware this SDK builds, drives and has measured, as of commit
`851c389` (2026-12-19). It answers three questions separately, because they have
different answers:

- **(A) SoC / board build targets** — what `./build-firmware.sh <board>` can
  produce an image for.
- **(B) Fitted peripheral chips** — what is on the board *and* has a driver,
  firmware and packaging path in this tree.
- **(C) Present in the kernel, not supported here** — compatibles that exist
  upstream, drivers that are built, and features that were investigated but
  never verified on this hardware.

A chip is **not** supported because the kernel has its driver or the DTS has its
compatible. `boards/<board>/dts/*.dts` includes `qcs6490-rb3gen2.dts`, so dozens
of Qualcomm peripheral compatibles are inherited without any of them being
present or tested.

## Verification states used below

| State | Meaning |
|---|---|
| **verified** | measured on real hardware, a command and its output are in the cited `log/` directory |
| **build-only** | packaged and/or built, never exercised on the board |
| **draft** | exists only in the uncommitted working tree; not in HEAD, not flashed, not verified |
| **not supported** | no driver/firmware path in this SDK, or nothing fitted |

Re-verify anything marked verified before relying on it for a different board
revision or a newer QLI release.

---

## A. SoC / board build targets

One board, one SoC.

| SoC | Board directory | `SOC=` | Root compatible (DTS) | Kernel | State | Evidence |
|---|---|---|---|---|---|---|
| Qualcomm **QCS6490** | `boards/quectel-pi-h1/` (Quectel Pi H1) | `qcs6490` | `quectel,pi-h1`, `qcom,qcs6490-idp`, `qcom,qcm6490`, `qcom,qcs6490` | `7.2.0-qcom-next-20260826` from QLI `qli-2.1.1` (`versions.env: META_QCOM_TAG`) | **verified**: builds, flashes over EDL, boots Debian 13 to GDM on hardware | `log/2026-12-16-board-refactor/README.txt`, `log/2026-12-18-suspend-wake/README.txt` |

Build entry: `./build-firmware.sh quectel-pi-h1`. Kernel package revision at HEAD
is `15quecpih1`, vendor deb `9` (`boards/quectel-pi-h1/board.env`).

`qcom,qcm6490` in the compatible list is load-bearing, not cosmetic: the 7.2
`ubwc_config` table has no `qcs6490` entry, and without it `msm-mdss` probe fails
and `/dev/dri` never appears (`boards/quectel-pi-h1/README.md`).

**No other SoC or board is supported.** The tree contains only this one
`boards/*/` directory; see the limits at the end.

---

## B. Peripheral chips on Quectel Pi H1 (QCS6490)

| Category | Chip / part | Interface on this board | Integration in this SDK | State | Evidence |
|---|---|---|---|---|---|
| Wi-Fi | **Quectel QCA1023** module; the silicon answers as **QCA9377** (SDIO `0271:0701`, BDF `FC900E`) | SDIO on `sdhc_1` (`mmc@7c4000`), rails + `mmc-pwrseq` on tlmm84/130/132 | out-of-tree `qcacld-2.0`: `kmods/qcacld.conf`, `kmods/src/qcacld/`; firmware `bdwlan30/qwlan30/utf30/otp30/eeprom_qca9377_*.bin` via `FIRMWARE_FILES`; `rootfs/usr/lib/firmware/wlan/qcom_cfg.ini`; udev `70-quectel-wlan-load.rules` + service | **verified**: `wlan0` up, `iw scan` 64 BSS, factory MAC written | `log/2026-12-17-wifi-qca1023/README.txt`, `log/2026-12-17-wlan-mac/README.txt` |
| Bluetooth | same **QCA1023 / QCA9377** module, ROME path (`SOC 0x23`, `ROM 0x0302`) | UART7 at 3 Mbaud, `BT_EN` tlmm85 | **in-tree** `hci_qca`; DTS `bluetooth { compatible = "qcom,qca9377-bt"; }`, wcn6750 pmu supplies deleted; firmware `qca/rampatch_00230302.bin`, `qca/nvm_00230302.bin` from Debian `firmware-qcom` | **verified**: controller present, `Powered: yes`, `hciconfig hci0 UP RUNNING` | `log/2026-12-17-bt-qca9377/README.txt` |
| Ethernet | **Motorcomm YT6801SH** (gigabit) | PCIe0, `perst` tlmm87, 3v3 rail tlmm116 | out-of-tree `kmods/yt6801.conf` + `kmods/src/yt6801/` | **verified**: `eth0` up, driver `yt6801`, factory MAC from `persist`; **throughput not measured** (`tools/bench-ethernet.sh` has no committed result) | `log/2026-12-17-bt-mac/README.txt` |
| HDMI output | **Lontium LT9611UXD** | DSI + I2C0 `0x41`; reset tlmm158, enable tlmm7, irq tlmm44 | vendor driver source in `kernel/drivers/lt9611uxd/lontium-lt9611uxd.c` dropped in via `KERNEL_FILES`; `CONFIG_DRM_LONTIUM_LT9611UXD=m`; MCU firmware `firmware/LT9611UXD.bin` (**mandatory**) | **verified**: `card0-HDMI-A-1` connected, 2560x1440 | `log/2026-12-16-board-refactor/README.txt` (7-validation), `skills/display/SKILL.md` |
| HDMI output (other carrier) | **Lontium LT9611UXC** at I2C0 `0x2b` | DSI + I2C0; same rails | **in-tree** `lontium-lt9611uxc` + board patches `0002`/`0003` + `firmware/lt9611uxc_fw.bin` | **verified on a UXC carrier**: 1920x1080 | `log/2026-12-16-board-refactor/uxc-firstboot/`, `skills/known-issues/SKILL.md` I5 |
| MIPI-DSI panel (optional) | **Waveshare 8.0" DSI panel** (`waveshare,8.0inch-panel`), I2C3 `0x45` | DSI via mux tlmm6 (low = panel), power tlmm54, reset tlmm15 | `kernel/drivers/panel-waveshare/panel-waveshare-dsi.c` via `KERNEL_FILES`, `CONFIG_DRM_PANEL_WAVESHARE_DSI=m`, arbitration patches `0001`–`0003` | **draft on the panel side**: driver and DSI arbitration land and the board boots with/without the panel, but the panel has never been lit (test flex cable broken) | `skills/known-issues/SKILL.md` §5 |
| Touch | **Goodix GT9271** (GT911 register protocol; DTS says `goodix,gt911`), I2C3 `0x14`, **no IRQ** | I2C3 (shared with the panel), polling | out-of-tree `kmods/goodix.conf` + `kmods/src/goodix/`; udev `70-quectel-touch-load.rules` + `quectel-touch-load.service` gate loading on `card0-DSI-1` and the `9271` ID | **verified**: ID block reads `9271`, 800x1280, `input event3`, touch works; absent-panel boot loads nothing | `log/2026-12-17-goodix-touch/README.txt`, `log/2026-12-18-touch-detach/` |
| Audio codec | **Qualcomm WCD9370** | SoundWire RX/TX on `swr0`/`swr1` | in-tree `snd-soc-wcd937x*`, `q6apm`, `snd-sc8280xp` card; board UCM in `rootfs/usr/share/alsa/ucm2/`, topology `rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin` | **verified**: card `0 [QuectelPiH1] qcm6490 - Quectel-Pi-H1`, headset + headset mic | commits `dc1bae0`, `e147e9c`; `log/2026-12-18-audio-wcd9370/`, `skills/audio-wcd9370/SKILL.md` |
| Line-out PA | **AW8010** (`simple-audio-amplifier`, name prefix `Line Out PA`, enable gpio142) | GPIO-controlled analog amp, DAPM aux device | DTS `audio-amplifier` node + `aux-devs`/route in `&sound` | **verified**: stereo line out playback | commit `dc1bae0`, `skills/audio-wcd9370/SKILL.md` §2 |
| On-board microphone | **MSM261DDB020** MEMS/PDM DMIC (`U0701`, schematic sheet 6) | LPI_DMIC1 (`lpass_dmic01_clk/data`) | in-tree LPASS VA macro + `va-dai-link` + UCM `Mic` device; needs the IDP topology's MultiMedia2 VA capture path | **verified**: `arecord` on PCM1, quiet RMS 307.7 vs speech window ~0.98k (baseline ~0.18k) — the *acoustic* result is what was measured, not a datasheet claim | commit `fa50c54`, `log/2026-12-18-audio-wcd9370/board/dmic-capture-SUMMARY.txt` |
| USB 2.0 hub | **CH334F** (`U1701`, vendor `1a86`) | `usb_2` (`usb@8c00000`) host, 4 downstream USB-A; reset `GPIO39_HUBRST` released by UEFI | DTS only, no Linux driver needed | **verified**: hub enumerates as `1-1`, 4 ports, keyboard/mouse enumerate and wake the system | `boards/quectel-pi-h1/README.md`, `log/2026-12-18-suspend-wake/README.txt` |
| USB-C DP/AUX switch | **Pericom PI3USB102** (`U2104`) | GPIO SBU mux, enable tlmm165 / select tlmm166, feeding `pmic_glink` altmode | in-tree `gpio-sbu-mux` driver, DTS `usb-1-sbu-mux`; landed in commit `399fdc8` | **build-only**: `card0-DP-1` exists with `msm-dp-display` bound, but no DP sink has been attached — no DP video output has been seen | `log/2026-12-18-dp-display/README.txt` |
| GPU | **Adreno** `a6xx` family (`3d00000.gpu`, `a660` SQE/GMU firmware) | SoC-internal | in-tree `msm`/`adreno`, firmware from `firmware-qcom` | **build-only**: driver binds and loads `qcom/a660_sqe.fw` + `qcom/a660_gmu.bin`; KMS works; **no render/compute/benchmark test** | `log/2026-12-17-display-arbitration/README.txt` |
| VPU / video codec | **Qualcomm Iris** (`qcom-iris`, `aa00000.video-codec`, compatible `qcom,sc7280-venus`) | SoC-internal, 7 MiB `video_mem` | in-tree `CONFIG_VIDEO_QCOM_IRIS=m`, no board change needed; firmware `qcom/vpu/vpu20_p1*.mbn` from `firmware-qcom-soc` | **verified**: H.264 640x480 30-frame encode *and* decode via `ffmpeg -c:v h264_v4l2m2m`, rc=0; GStreamer encode ok, GStreamer decode dmabuf pipeline **not** working; test tools were installed on the board by hand, **not in the image** | `log/2026-12-18-vpu/board-vpu-result.txt` |
| Storage | **UFS** (the board's boot medium) | UFS, partitions `efi` + `system` written by `qdl -s ufs` | no board-specific integration; `RAWPROGRAM`/`SYSTEM_GIB` in `board.env` | **verified**: every flash in `log/` reports UEFI `Boot Interface: UFS` and boots from it | `log/2026-12-17-flash-crashdump/README.txt`, `skills/flash/SKILL.md` |

### Name traps in this list

- **QCA1023 vs QCA9377.** "QCA1023" is the Quectel module name used by the
  board and this SDK; the part that answers on SDIO and on UART reports QCA9377
  behaviour (`0271:0701`, `SOC Version 0x00000023`, `qca/rampatch_00230302.bin`).
  Do not document it as a QCA6174/QCA6391/QCN6750, and do not call it a
  "QCA1023 chip" without saying module. A physical package marking was never
  read; the identification above is from bus IDs and firmware names.
- **GT9271 vs GT911.** The DTS compatible is `goodix,gt911` because that is the
  register protocol; the controller's ID block reads `9271`. Both names appear in
  the tree on purpose.
- **LT9611UXD vs UXC.** Same family, different I2C address (`0x41` vs `0x2b`),
  different firmware, different driver (`UXD`: board-vendored source; `UXC`:
  in-tree). Since commit `f62e6ed` (both drivers built `=m`) and `d755164`
  (both loaded from `rootfs/etc/modules-load.d/lt9611.conf`), each returns
  `-ENODEV` when no chip answers at its address. An older board README line
  claiming UXC "must stay disabled" predates that and is stale.
- **QCS6490 vs QCM6490.** The board is a QCS6490 (industrial) part; the DTS also
  claims `qcom,qcm6490` (same silicon family, needed by the UBWC table).
- **YT6801 / YT6801SH.** Driver and package name say `yt6801`; the board README
  names the fitted part `YT6801SH`.

---

## C. Present in the tree, NOT supported here

| Thing | Why it is not support | Where |
|---|---|---|
| Cameras / ISP (camss, older `Spectra`/CamX) | investigation only; no camera module fitted or verified, and the CamX sensor binaries available upstream do not include the board's sensor. Nothing was added to the build | `log/2026-12-16-camx-qcs6490/` |
| M.2 slot (PCIe1): NVMe or 5G modem | nothing fitted, nothing tested; the link is pinned to Gen1 | `boards/quectel-pi-h1/README.md` |
| HDMI audio | **draft**: an `hdmi-playback-dai-link` (`PRIMARY_MI2S_RX`), an UCM `HDMI` device and a rebuilt topology exist only as uncommitted changes. A local image containing them was built and flashed, but no HDMI audio playback was tested; HEAD has no HDMI audio at all | uncommitted `dts/`, `rootfs/.../HiFi.conf`, `topology/`; `log/2026-12-19-hdmi-build/13-rc-summary.txt` |
| DisplayPort audio | **draft**: UCM `DisplayPort` device and DP graph in the dirty tree; a local image was built and flashed, but no DP sink was attached and no DP playback was verified. The landed commit deliberately kept `dp-dai-link` out ("display-only") | commit `399fdc8`, `log/2026-12-18-audio-wcd9370/dp-design.md` |
| OCP `0007` HPH/class-H delay | **draft/unverified**: untracked patch, included in some local builds; no end-of-playback OCP/rail measurement | `boards/quectel-pi-h1/kernel/patches/0007-...` |
| Headset hotplug `0008`–`0010` | **draft**: untracked MBHC poll/ADC/lifecycle patch files; not in the last clean builds and not hardware-validated | `boards/quectel-pi-h1/kernel/patches/0008...-0010...` |
| Waveshare DSI panel picture | driver lands, but the panel itself has never displayed anything (cable) | `skills/known-issues/SKILL.md` §5 |
| GPU acceleration claims (Vulkan/OpenGL numbers, gaming) | GPU binds and loads firmware; nothing was rendered or benchmarked | `log/2026-12-17-display-arbitration/` |
| Anything listed only by an inherited compatible | `qcs6490-rb3gen2.dts` is the baseline; its compatibles are not board facts | DTS header in `boards/quectel-pi-h1/dts/` |

The **1.7 vendor drop** (`le2.1/` lineage, vendor Yocto recipes) is *not*
evidence for any of the above: this tree is Debian on the QLI **2.1 / 7.2**
kernel, and the drivers and DTS were ported to that base (for example
`qcacld` needed 7.2 API adaptation). A file existing in a 1.7 tree proves
nothing about the current image.

---

## How to re-check an entry

Facts live in files, not in this table:

```bash
# (A) which boards can be built
ls -d boards/*/ && grep -H '^SOC=\|^BOARD_NAME=' boards/*/board.env

# (B) what a board integrates, by category
cat boards/<board>/kernel/board.config                     # in-tree DRM/panel drivers
for f in boards/<board>/kmods/*.conf; do echo "== $f"; cat "$f"; done
grep -n 'FIRMWARE_FILES' -A 20 boards/<board>/board.env    # firmware blobs shipped
find boards/<board>/rootfs -type f                         # units, udev, UCM, tplg
grep -nE 'compatible|&(i2c|spi|sdhc|uart|pcie|sound|wcd)' boards/<board>/dts/*.dts

# evidence for one peripheral
ls log/*/README.txt && grep -rln '<chip name>' log/
```

A chip moves from *build-only* to *verified* only when a `log/<date>-<topic>/`
file records the command and its output from the board, and this table cites that
file. Update the row in the same commit that lands the change; when a chip's
support is removed, delete its row and say so in the commit message.

---

## Limits of this list

- **This SDK is Debian on the Qualcomm Linux (LE/QLI) kernel.** Support means:
  a Debian image for a board, built from the QLI-pinned kernel with the drivers,
  firmware and packaging in this tree. It is not a claim about Yocto/QLI
  userland, about 1.7, or about any other distro on the same silicon.
- **Adding another board is a port, not a setting.** See
  `skills/add-board/SKILL.md`; a new SoC also needs its DTS, kernel patches,
  drivers and packaging, and every row above would need re-verification.
- **A newer QLI release or a newer SoC is not covered by this table.** See
  `skills/upgrade-qli/SKILL.md`; `versions.env` currently pins `qli-2.1.1` and
  kernel `7.2.0-qcom-next-20260826`.
- **"Verified" is per board revision and per image.** The evidence was collected
  on the Quectel Pi H1 with the schematic `V1.3` (`docs/`). A different carrier,
  a different panel or a rebuilt image warrants a re-check, and the rows marked
  draft must not be advertised as features.
- **No row here is a performance claim.** Throughput, GPU acceleration and
  encode/decode quality were not benchmarked; where a functional test exists it
  is cited above.
