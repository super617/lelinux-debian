# VPU (venus / iris V4L2 codec) bring-up — Phase 1 plan and findings

Date: 2026-12-18
Scope of this phase: host-only investigation, no builds, no board access.
Writes restricted to `log/2026-12-18-vpu/`.
Test board is TBD by lead: **do not touch 44afa12f** (audio agent) and **never
touch ebaf82c6**.

## 1. Verdict of Phase 1

- **Kernel side needs no change.** On the 7.2 kernel the in-tree **`qcom-iris`**
  driver binds `aa00000.video-codec` (compatible `qcom,sc7280-venus`), and it
  registers **both** a decoder and an encoder V4L2 M2M video node. The `venus`
  driver is also built as a module but its `sc7280-venus` match is compiled out
  whenever `CONFIG_VIDEO_QCOM_IRIS` is enabled, so it never binds.
- **DTS needs no change.** The board DTS includes `qcs6490-rb3gen2.dts`, which
  already enables `&venus { status = "okay"; }` and inherits the
  `video_mem: video@8a700000` 7 MiB reserved region from that file. The
  compiled board DTB confirms it.
- **Firmware is already in the rootfs.** `firmware-qcom-soc`
  (20261019-1~bpo13+1) ships both
  `qcom/vpu/vpu20_p1_gen2_s6.mbn` and `qcom/vpu/vpu20_p1.mbn` under
  `/usr/lib/firmware`, both fit in the 7 MiB `video_mem`.
- **Board evidence already shows the driver bound.** Board 44afa12f's logs
  (owned by the audio agent, read only) show
  - `platform aa00000.video-codec: Adding to iommu group 11`
  - `/proc/interrupts`: `240: ... GICv3 206 Level iris`
  - PipeWire lists `Iris Decoder [v4l2]` and `Iris Encoder [v4l2]`
  - PM traces: `qcom-iris aa00000.video-codec ... err=0` and `video4linux
    video0` / `video1`.
- **The only real gap is userspace test tooling + proof.** The rootfs has
  `v4l-utils` and the `gstreamer1.0-plugins-good` V4L2 plugin (which does
  include `v4l2h264dec` / `v4l2h264enc`), but **not** `gst-launch-1.0`
  (`gstreamer1.0-tools`), **not** `h264parse` (`gstreamer1.0-plugins-bad`) and
  **not** `ffmpeg`. Also, iris registers the video nodes at probe time but loads
  firmware / authenticates the VPU only on the first open/stream, so a real
  encode/decode has not been proven yet.

## 2. Host evidence

### 2.1 Driver selection (iris vs venus)

`out/quectel-pi-h1/kernel/obj/.config`:

```
CONFIG_VIDEO_QCOM_IRIS=m
CONFIG_VIDEO_QCOM_VENUS=m
CONFIG_QCOM_MDT_LOADER=m
CONFIG_QCOM_UBWC_CONFIG=m
CONFIG_QCOM_SCM=y
```

`out/quectel-pi-h1/kernel/src/arch/arm64/configs/defconfig` has both
`CONFIG_VIDEO_QCOM_IRIS=m` and `CONFIG_VIDEO_QCOM_VENUS=m`, so the choice is
made by the driver source:

- `drivers/media/platform/qcom/iris/iris_probe.c` matches
  `{ .compatible = "qcom,sc7280-venus", .data = &sc7280_data }` and probes
  `qcom-iris`.
- `drivers/media/platform/qcom/venus/core.c` wraps the sc7280/sm8250 matches in
  `#if (!IS_ENABLED(CONFIG_VIDEO_QCOM_IRIS))`, so they are absent from
  `venus-core.ko`.

Consequence in the shipped rootfs `modules.alias` (`linux-image` in
`rootfs.tar`):

```
alias of:N*T*Cqcom,sc7280-venus qcom_iris
alias of:N*T*Cqcom,sc7280-venusC* qcom_iris
```

There is no `qcom,sc7280-venus` alias for `venus_core`, so udev loads
`qcom-iris` only.

### 2.2 DTS state

`kodiak.dtsi` declares `venus: video-codec@aa00000` with
`compatible = "qcom,sc7280-venus"`, `status = "disabled"`.
`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts` includes
`qcs6490-rb3gen2.dts`, which contains:

```dts
&venus {
    status = "okay";
};
```

and `video_mem: video@8a700000 { reg = <0x0 0x8a700000 0x0 0x700000>; }`.

Decoded `out/quectel-pi-h1/kernel/obj/.../qcs6490-quectel-pi-h1.dtb`:

```
video-codec@aa00000 {
    compatible = "qcom,sc7280-venus";
    ...
    memory-region = <0x16e>;   /* video@8a700000, 0x700000 */
    status = "okay";
};
```

The node has no child `video-firmware` (that child only exists in
`kodiak-el2.dtso`). In `iris_resources.c`/`iris_firmware.c`/`iris_vpu2.c` the
missing child is handled: `iris_create_cb_dev()` returns NULL, buffers and
firmware loading fall back to `core->dev`, and `use_tzmem` is false. This path
is unverified on hardware and is what the board test must confirm or break.

### 2.3 Firmware files and sizes

Package: `firmware-qcom-soc 20261019-1~bpo13+1` (rootfs `dpkg status`), files in
`rootfs.tar`:

```
./usr/lib/firmware/qcom/vpu/vpu20_p1.mbn              2026452 bytes
./usr/lib/firmware/qcom/vpu/vpu20_p1_gen2_s6.mbn      2030620 bytes
./usr/lib/firmware/qcom/vpu-2.0/venus.mbn -> ../vpu/vpu20_p1.mbn
```

Also present but unused by this SoC/driver: `qcom/vpu/vpu20_p1_gen2.mbn`,
`qcom/venus-{1.8,4.2,5.2,5.4,6.0}/venus.mbn`, `qcom/vpu-1.0/venus.mbn`. There
is **no** `qcom/qcs6490/*` VPU firmware and no `venus-*/` path requested by
iris. For reference, the (non-binding) `venus` driver's `sc7280_res` names
`qcom/vpu-2.0/venus.mbn` (the symlink above), also present.

Version strings inside the blobs:
- `vpu20_p1.mbn`: `QC_IMAGE_VERSION_STRING=video-firmware.1.0-ed457c18...` (Gen1)
- `vpu20_p1_gen2_s6.mbn`: `QC_IMAGE_VERSION_STRING=vfw-3.4:rel0059-...` (Gen2)

Loader size from `qcom_mdt_get_size()` semantics (ELF PT_LOAD paddr/memsz
range, `drivers/soc/qcom/mdt_loader.c`):
- Gen1 (`vpu20_p1.mbn`): `0x4ff020` = 5,238,816 bytes < `video_mem` 7,340,032.
- Gen2 (`vpu20_p1_gen2_s6.mbn`): `0x6ff020` = 7,335,968 bytes < `video_mem`
  7,340,032 (only 4 KiB slack).

`iris_platform_vpu2.c` (`sc7280_data`) lists
`firmware_desc_gen1.fwname = "qcom/vpu/vpu20_p1.mbn"`,
`firmware_desc_gen2.fwname = "qcom/vpu/vpu20_p1_gen2_s6.mbn"`.
With **no `firmware-name` in DT**, `iris_detect_firmware()` requests the Gen2
name first, and it exists, so the driver will load
`qcom/vpu/vpu20_p1_gen2_s6.mbn` and publish the Gen2 descriptor
(`iris_hfi_gen2_data` / `iris_vpu33_buf_size`). If that firmware is not
accepted by the sc7280 VPU, the one-line board-only fallback is:

```dts
&venus {
    firmware-name = "qcom/vpu/vpu20_p1.mbn";
};
```

(With `firmware-name` set, the driver scans the blob and picks the Gen1
descriptor for `video-firmware.1.0`.) Do not add this preemptively; measure the
failure first.

### 2.4 Userspace inventory (built rootfs.tar)

| Tool / plugin | State | Version / evidence |
|---|---|---|
| `v4l2-ctl`, `v4l2-compliance`, `media-ctl` | present | `v4l-utils 1.30.1-1`; supports M2M (`--set-fmt-video-out`, `--stream-out-mmap`, `m2m-hold-capture-buf`) |
| `libgstvideo4linux2.so` | present | `gstreamer1.0-plugins-good 1.26.2-1+deb13u3`; contains stateful `v4l2%sdec`/`v4l2%senc` factories, H264/H265/VP8/VP9 (e.g. `v4l2h264dec`, `v4l2h264enc`) |
| `videotestsrc` (`libgstvideotestsrc.so`), base plugins | present | `gstreamer1.0-plugins-base 1.26.2-1+deb13u3` |
| `gst-launch-1.0`, `gst-inspect-1.0` | **missing** | `gstreamer1.0-tools` not installed |
| `h264parse` (`libgstvideoparsersbad.so`) | **missing** | `gstreamer1.0-plugins-bad` not installed (deliberately excluded from the gnome variant; only `gnome-snapshot`/thumbnailers pull was removed) |
| `ffmpeg` / `ffprobe` | **missing** | not in rootfs dpkg status (`h264_v4l2m2m` unavailable) |

Debian trixie packages exist in the mirror lists already in the rootfs:
`gstreamer1.0-tools 1.26.2-2`, `gstreamer1.0-plugins-bad 1.26.2-3+deb13u3`,
`ffmpeg 7:7.1.5-0+deb13u1`.

### 2.5 Kernel version note

`out/quectel-pi-h1/rootfs.tar` currently contains
`linux-image-7.2.0-qcom-next-20260826` version **`11quecpih1`**, while
`out/quectel-pi-h1/kernel/` holds newer debs up to **`13quecpih1`**.
The VPU-related modules, DTB node and firmware are identical in all of these
revisions (iris/venus built =m, DTB `&venus` okay); just record the running
`uname -r` / `dpkg -s linux-image-*` on the test board before drawing
conclusions, and rebuild/flash only if the board still runs an older image from
before iris support (it does not: board 44afa12f logs already show `qcom-iris`).

## 3. Gaps

| # | Gap | Impact | Fix |
|---|---|---|---|
| G1 | `gst-launch-1.0` / `gst-inspect-1.0` missing (`gstreamer1.0-tools`) | requested GStreamer board test cannot run | add package to recipe |
| G2 | `h264parse` missing (`gstreamer1.0-plugins-bad`) | GStreamer decode pipeline cannot parse/feed AVC, encode pipeline cannot emit AU-parsed stream | add package to recipe (explicit install, not a transitive gnome pull) |
| G3 | `ffmpeg` missing | ffmpeg `h264_v4l2m2m` variant cannot run | add package to recipe |
| G4 | iris loads firmware / does SCM PAS only on first open/stream | video nodes exist but hardware path unproven | board test (must exercise real encode + decode, watch dmesg + IRQ count) |
| G5 | DT has no `firmware-name`, iris requests Gen2 `vpu20_p1_gen2_s6.mbn` first | if Gen2 firmware is rejected on sc7280, open fails | only if measured: add `firmware-name = "qcom/vpu/vpu20_p1.mbn";` to board DTS `&venus` |
| G6 | no `video-firmware` child node (normal `kodiak.dtsi` has none) | driver falls back to `core->dev`, `use_tzmem=false` | only if firmware/PAS fails with IOMMU/TZ error, measure and evaluate `kodiak-el2`-style child; do not change preemptively |

## 4. Minimal fix (deb channel only, no board names in shared code)

Nothing board-specific is needed in the kernel or DTS for the first test.

Permanent packaging fix, in the shared recipe (no board names):

`debian/recipes/variant.yaml`, gnome variant apt block next to
`gstreamer1.0-plugins-good` (around line 141; the action already has
`recommends: false`, so no gnome-snapshot/thumbnailers get pulled):

```yaml
      - gstreamer1.0-plugins-good
      - gstreamer1.0-plugins-bad   # h264parse for the board codec test
      - gstreamer1.0-tools         # gst-launch-1.0 / gst-inspect-1.0
      - ffmpeg                     # h264_v4l2m2m encode/decode variant
```

Caveat: changing the recipe changes `rootfs_stamp_hash`, so the incremental
`tools/update-rootfs.sh` path cannot install these packages; it needs one full
debos rootfs build (F2 cached-base package is parked; budget ~50 min as measured
previously). Coordinate with other agents so no two builds run at once.

Fast path for Phase 2 board proof without touching the recipe first (evidence
only, not the permanent fix): on the assigned test board, if network is up
(rolling image with deb.debian.org + QLI sources, `eth0` from README):

```bash
sudo apt-get update
sudo apt-get install -y gstreamer1.0-tools gstreamer1.0-plugins-bad ffmpeg
```

If the board is offline, download the three arm64 `.deb`s on the host (e.g.
inside the debos/debian trixie environment with `apt-get download`) and
`adb push` + `dpkg -i` them, or fall back to the `v4l2-ctl` M2M streaming check
that needs no new packages (v4l-utils 1.30.1 already supports m2m).
Either way, final image must ship the packages via the recipe above.

## 5. Board test script (Phase 2, after lead GO)

Exact script is `log/2026-12-18-vpu/board-vpu-test.sh` (revised 2026-12-18 per
independent review `log/2026-12-18-audio-wcd9370/review-media.md`; not executed on
any board in Phase 1). It runs over adb on the test board assigned by the lead
(never ebaf82c6; do not touch 44afa12f), requires explicit `BOARD_OK=1` after
lead GO, and saves raw output to board `/tmp/vpu-test-<stamp>/` plus an archive
`/tmp/vpu-test-<stamp>.tgz` (host pulls it into
`log/2026-12-18-vpu/board/<serial>-<stamp>/`).

What it does:
1. Inventory: `uname -r`, `id`, dynamic `dpkg-query -W 'linux-image-*'` (fallback
   `dpkg -l`; no hardcoded kernel package/version), `lsmod`, `/dev/video*`,
   `/sys/class/video4linux/video*/name`, `v4l2-ctl --list-devices`, dmesg
   VPU-filtered lines. Saves baseline `dmesg-before.txt` for diffing.
2. Node discovery from `/sys/class/video4linux/video*/name` (expects
   `qcom-iris-decoder` and `qcom-iris-encoder`), with `v4l2-ctl --info` fallback.
   Both found = PASS; only one or none = UNVERIFIED (never a silent pass).
3. Per `/dev/videoN`: `--info`, `--list-formats-out`, `--list-formats`, `--all`.
4. Tool/plugin checks: `command -v` for `gst-launch-1.0`, `gst-inspect-1.0`,
   `ffmpeg`, `v4l2-ctl`; `gst-inspect-1.0` for `v4l2h264enc`, `v4l2h264dec`,
   `h264parse`. Missing tools/elements are reported as **UNVERIFIED**, not PASS.
5. GStreamer hardware encode: `videotestsrc num-buffers=300` -> 1280x720 NV12 ->
   `v4l2h264enc ! h264parse ! identity silent=false ! filesink`; actual encoded
   frame count is measured from `GstIdentity:... last-message = chain` lines in
   `gst-launch-1.0 -v` output (no assumption that 300 frames were produced),
   output size measured, elapsed timed, iris IRQ total before/after, new dmesg
   diff saved.
6. GStreamer hardware decode: `filesrc ! h264parse ! v4l2h264dec` -> NV12 ->
   `identity silent=false ! fakesink sync=false`; actual decoded frame count from
   identity chain lines, elapsed timed, **FPS = measured decoded frames / elapsed
   time** (not 300/elapsed), iris IRQ delta and new dmesg diff saved.
7. ffmpeg variant: probe `-encoders` / `-decoders` for `h264_v4l2m2m`; encode
   `testsrc2` 300 frames 1280x720 with timeout, decode with `-benchmark -f null`;
   frame count parsed from the last `frame= N` in each ffmpeg log (`-frames:v 300`
   is only the request, parse actual), FPS from measured frames/elapsed, IRQ delta
   and dmesg diff saved. Missing `h264_v4l2m2m` = UNVERIFIED, not hardware FAIL.
8. Optional `v4l2-ctl` M2M smoke test recorded as `INFO` only (option names exist
   in v4l-utils 1.30.1, but exact command syntax is not board-validated).

Cross-cutting safeguards:
- **Timeouts:** every external/test invocation goes through `timeout -k 5 <sec>`
  (defaults: `VPU_T_CMD=20`, `VPU_T_ENCODE=180`, `VPU_T_DECODE=180`,
  `VPU_T_FFMPEG=180`, `VPU_T_V4L2=120`, env-overridable). Exit 124 is recorded as
  a timeout FAIL; a hung VPU/firmware load cannot block the script forever.
- **IRQ total:** `/proc/interrupts` is parsed by reading the CPU header column
  count and **summing all CPU columns** for the `iris` line (previously `$2`
  only measured CPU0); if no `iris` line exists the value is `-1`.
- **dmesg clean check:** compares `dmesg` after each test against the saved
  baseline with `awk`, and only flags new VPU/firmware error lines (so unrelated
  boot-time lines like an earlier `qcom-apm` timeout do not false-fail).
- **Evidence survival:** archive is refreshed after each section; per-section logs
  are written as each step completes. If dmesg is unreadable (restricted), tests
  that are otherwise successful are recorded UNVERIFIED, not PASS.

### PASS / FAIL / UNVERIFIED semantics and exit code

`SUMMARY.txt` records one line per check (`PASS\t<test>\t<detail>` or `FAIL` or
`UNVERIFIED`) and ends with
`RESULT=<PASS|FAIL|UNVERIFIED> PASS=n FAIL=n UNVERIFIED=n EXIT=<n>`:

- **PASS** requires measured evidence, not just exit 0:
  - `gst-encode`: rc=0, output > 10240 bytes, identity chain frames >= 299/300,
    iris IRQ total delta > 0, dmesg readable and no new VPU error lines.
  - `gst-decode`: rc=0, identity chain decoded frames >= 299/300, measured
    frames/elapsed FPS >= 30 (720p realtime expectation, reported alongside
    frames and IRQ delta), iris IRQ total delta > 0, dmesg readable and clean.
  - `ffmpeg-encode` / `ffmpeg-decode`: rc=0, parsed `frame= N` >= 299/300, decode
    iris IRQ total delta > 0, dmesg readable and clean.
  - `nodes`, `tool:*`, `gst-element:*`: exact presence checks.
- **FAIL**: non-zero/timeout rc, incomplete frame count, too-small output, FPS
  below 30, zero/negative IRQ delta, or new VPU error lines in dmesg.
- **UNVERIFIED**: missing tool/plugin (`gst-launch-1.0`, `h264parse`, `ffmpeg`),
  missing/partial iris nodes, unparsed frame count, unreadable dmesg, or absent
  `h264_v4l2m2m` in ffmpeg. Currently (before the recipe fix) the expected result
  is **UNVERIFIED (exit 2)** because `gst-launch-1.0`, `h264parse`, and `ffmpeg`
  are not in the image.
- **Exit code:** `0` = all required checks PASS; `1` = any FAIL; `2` = no FAIL
  but one or more UNVERIFIED.

Hardware encode/decode itself remains **not measured** as of Phase 1: all board
statements in §1/§2 come only from existing read-only logs.

- If any test fails/times out on first open/stream, inspect the saved per-section
  logs (encode/decode/ffmpeg, new dmesg lines, IRQ totals) before changing
  anything; then evaluate G5 (`firmware-name`) as the single next hypothesis, one
  change at a time.

## 6. Phase 2 coordination / open questions for lead

1. Which board/serial may be used for the VPU run? 44afa12f is in use by the
   audio agent and ebaf82c6 is off-limits per instruction.
2. Preferred order: (a) board `apt-get install` of the 3 test packages for
   immediate proof, then land the shared recipe change + one full rootfs build;
   or (b) do the full recipe change + rootfs build first (longer, cleaner).
3. Confirm adding `gstreamer1.0-plugins-bad` explicitly to the gnome variant is
   acceptable (the recipe currently notes not wanting it pulled transitively via
   `gnome-snapshot`; explicit install with `recommends: false` does not pull
   `gnome-snapshot` or thumbnails).
