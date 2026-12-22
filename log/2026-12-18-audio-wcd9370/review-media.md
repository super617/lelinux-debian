# Independent read-only review — HDMI `hdmi-design-v2.md` and VPU `PLAN.md` + `board-vpu-test.sh`

Date: 2026-12-18. Reviewer: teammate `review-media`.
Scope: source/rootfs/packaging checks only. No edits to code, no builds, no board.
All paths relative to SDK root unless noted.

## Verdict

Both documents are mostly source-accurate and the deb-only packaging directions
match the tree. The VPU plan's kernel/DTS/firmware claims are confirmed from
source and `out/quectel-pi-h1/rootfs.tar`. HDMI's minimal design is also
consistent with current DTS/driver, but its Option A (audio-only probe when the
panel owns DSI) has a concrete suspend/resume NULL-dereference gap, and the board
test script's IRQ measurement is wrong and its pass criteria are not enforced.

## HDMI design (`log/2026-12-18-audio-wcd9370/hdmi-design-v2.md`)

### Confirmed against source / packaging

- Current DTS facts match: `&sound` deletes `pinctrl-0/names` at
  `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts:505-507`; model is
  `Quectel-Pi-H1` at :510; present links are `va-dai-link`,
  `wcd-playback-dai-link`, `wcd-capture-dai-link` at :531-577; `wsa`, `mi2s1`,
  `dp` links are deleted at :526,528,529. (Minor: line :527 deletes
  `va-dai-link`, which is then re-added at :531; the design text lists the
  deleted set at 526-529 but omits that re-add detail.)
- LT9611UXD node and `#sound-dai-cells = <1>` at :152-155; `vcc/vdd-supply`
  at :167-168; always-on rails at :83-102 with `vin-supply = <&vreg_l17b_1p7>`
  at :101; WCD9370 `vdd-buck-supply = <&vreg_l17b_1p7>` at :434.
- `mi2s0` pin labels exist in `le2.1/kernel/arch/arm64/boot/dts/qcom/kodiak.dtsi`:
  `data0` gpio98 :5972, `mclk` gpio96 :5982, `sclk` gpio97 :5987, `ws` gpio100
  :5992; `data1` is gpio99 :5976.
- Driver facts (`boards/quectel-pi-h1/kernel/drivers/lt9611uxd/lontium-lt9611uxd.c`,
  which is the file used in `out/quectel-pi-h1/kernel/src`, md5 matches board copy):
  - `lt9611uxd_codec_ops` has no `.get_eld` (:1205-1210).
  - `default_eld[]` copied into `lt9611uxd->connector.eld` at :1220-1235.
  - dead global lookup `of_find_node_by_name(NULL, "hdmi-audio-codec")` at :1247
    and `audio_pdev->dev.of_node = codec_node` at :1253-1254.
  - `lt9611uxd_hdmi_hw_params()` (:1129-1174) only validates formats/rate/width;
    no LT9611 register programming.
  - regulator enable staggers vcc/vdd with `usleep_range(5000,10000)` at :633-647.
  - probe panel-owned state 1 currently returns `-ENODEV` (:1493-1496).
- ASoC parent-of-node fallback is real:
  `sound/soc/soc-core.c:835-841` `soc_component_to_node()` checks
  `component->dev->of_node` then `component->dev->parent->of_node`;
  `snd_soc_get_dlc()` at :3429-3491 matches on that node. Removing the global
  override is therefore correct for `<&lt9611_uxd_codec 0>`.
- Topology path matches `sound/soc/qcom/qdsp6/topology.c:1398-1400`
  (`qcom/%s/%s-tplg.bin` from `card->driver_name` + `card->name`), card name
  parsed from DT `model` in `sound/soc/qcom/common.c:183-196`.
- HDMI-codec ELD call is real: `sound/soc/codecs/hdmi-codec.c:468-483` calls
  `ops->get_eld` on playback startup, parses it and adds ELD constraints;
  no `.get_eld` means no ELD exposure. `HDMI_MAX_ELD_BYTES`/`MAX_ELD_BYTES` is
  128 (`include/drm/drm_connector.h:2302`), buffer in `hdmi_codec_priv.eld` is
  `MAX_ELD_BYTES`.
- Packaging channel matches: `boards/quectel-pi-h1/rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin`
  is currently a symlink to `QCM6490-IDP-tplg.bin`; `tools/build-vendor-debs.sh:42-51`
  uses `cp -a` (preserves symlink) and `chmod -R go-w`; recipe installs through
  the local apt repo. No manual rootfs copy needed.
- `/tmp/artopo/audioreach/audioreach.m4:190` confirms `PRIMARY_MI2S_RX` = 16.
  (Only spot-checked; the full m4 copy/build was NOT run in this review.)

### Findings / risks

1. **HIGH — Option A would crash on suspend/resume unless PM ops are guarded.**
   The design (`hdmi-design-v2.md` §5.2 item 3) proposes audio-only setup that
   skips `lt9611uxd_gpio_init()`/`lt9611uxd_regulator_init()` and does not call
   `drm_bridge_add()`, but the i2c driver still binds with
   `.driver.pm = &lt9611uxd_bridge_pm_ops` (`lontium-lt9611uxd.c:1738-1740,1758`).
   `lt9611uxd_bridge_suspend()` (:1712-1723) calls
   `disable_irq(client->irq)`, `lt9611uxd_regulator_disable()` (uses
   `lt9611uxd->supplies[0/1].consumer`, never initialized) and
   `gpiod_set_value_cansleep(lt9611uxd->reset_gpio, 0)` (never initialized);
   resume similarly calls regulator enable/reset. This is a NULL/uninitialised
   dereference on system suspend/resume. Option A must also make suspend/resume
   return 0 immediately for `audio_only`, and remove-path must skip
   `mutex_destroy`/any uninitialised cleanup as applicable. §5.5 item 4 asks to
   test suspend/resume, but the design does not specify this guard.
2. **MEDIUM — "HDMI device remains listed/playable while panel owns DSI" is
   misleading.** In audio-only state the LT9611 is never I2C-initialised,
   reset, regulator-enabled or firmware-loaded; DSI is owned by the panel.
   Card/PCM enumeration and hdmi-codec binding can be tested, but actual HDMI
   audio cannot be expected on that path. Separate "PCM appears / card probes"
   from "HDMI audio works (requires HDMI-side mux/display path)".
3. **MEDIUM — `.get_eld` contract needs explicit safety.** `get_eld` must cap the
   copy to the caller's `len` (and to `sizeof(connector.eld)`), and its return
   value is fatal in `hdmi_codec_startup()` (`hdmi-codec.c:468-479`); only return
   0 when an ELD is actually provided. The design's "return 0 with zeroed/short
   ELD" needs a concrete policy; with current default_eld always copied at :1235
   the normal path is fine.
4. **LOW — line-reference drift only.** Several Design line numbers are off by a
   few lines (e.g. sound node at :505 not :509; memcpy is :1235; delete-node
   block includes `va-dai-link` at :527). No source contradiction found.
5. **UNVERIFIED (document already marks most):** topology binary build/strings,
   UCM PCM index assumption (PCM0 vs actual `aplay -l`), UXD audio register
   auto-detection, MI2S clock/BCLK voting on qcm6490, ELD/SAD behavior on
   zero-SAD sinks, L17B OCP hardware behavior, and whether patch 0007 is applied
   (it is currently untracked: `?? boards/quectel-pi-h1/kernel/patches/0007-...`).

## VPU plan (`log/2026-12-18-vpu/PLAN.md`) and test script

### Confirmed against source / rootfs / packaging

- Kernel config: `out/quectel-pi-h1/kernel/obj/.config:5020-5021` has
  `CONFIG_VIDEO_QCOM_IRIS=m` and `CONFIG_VIDEO_QCOM_VENUS=m`; `CONFIG_QCOM_SCM=y`
  at :2243. `venus/core.c:1185-1188` wraps `sc7280-venus` and `sm8250-venus`
  matches in `#if (!IS_ENABLED(CONFIG_VIDEO_QCOM_IRIS))`; `iris_probe.c:505`
  has the `qcom,sc7280-venus` match. Rootfs `modules.alias` has the
  `qcom,sc7280-venus -> qcom_iris` aliases (lines 7228-7229); the venus match is
  compiled out.
- DTS: board includes `qcs6490-rb3gen2.dts` at
  `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts:16`; that file has
  `video_mem: video@8a700000` size `0x700000` at
  `qcs6490-rb3gen2.dts:119-122` and `&venus { status = "okay"; }` at :1506-1508.
  `kodiak.dtsi:5040-5050` defines `video-codec@aa00000` compatible
  `qcom,sc7280-venus`, `memory-region = <&video_mem>`, default disabled.
  (Compiled DTB was not re-decoded in this review; source matches the PLAN.)
- Firmware: rootfs contains both `qcom/vpu/vpu20_p1.mbn` and
  `qcom/vpu/vpu20_p1_gen2_s6.mbn`; ELF PT_LOAD span verified in review:
  Gen1 `0x4ff020` = 5,238,816 B; Gen2 `0x6ff020` = 7,335,968 B; `video_mem`
  0x700000 = 7,340,032 B (4,064 B slack) — PLAN numbers are exact.
  `iris_platform_vpu2.c:74-75` registers both descriptors; names at
  `iris_platform_vpu2.c` / `iris_vpu2` match; `iris_firmware.c:100-120` probes
  Gen2 then Gen1 when `firmware-name` absent, and :77/:121-132 scans blob when
  `firmware-name` is given. No board DTS `firmware-name` is present.
- Userspace inventory: `rootfs.tar` has `/usr/bin/v4l2-ctl`,
  `/usr/bin/v4l2-compliance`, `/usr/bin/media-ctl`,
  `/usr/lib/aarch64-linux-gnu/gstreamer-1.0/libgstvideo4linux2.so`; it lacks
  `gst-launch-1.0`, `gst-inspect-1.0`, `ffmpeg`, and
  `libgstvideoparsersbad.so`; dpkg status has `gstreamer1.0-plugins-good` and
  `v4l-utils`, no `gstreamer1.0-tools`/`plugins-bad`/`ffmpeg`. Matches PLAN gaps.
- Recipe fix location matches: `debian/recipes/variant.yaml:141` has
  `gstreamer1.0-plugins-good`, and :82-85 explicitly says plugins-bad is not
  wanted transitively; adding the three explicit packages at :141 with
  `recommends: false` is the right shared-recipe change.
- `v4l-utils 1.30.1` M2M option names claimed in the script exist in the rootfs
  `v4l2-ctl` strings (`--set-fmt-video-out`, `--stream-out-mmap`, `--stream-mmap`,
  `--stream-from`, `--stream-to`, `--stream-count`). Actual command behavior was
  not run here; mark command syntax as plausible but unverified.
- `board-vpu-test.sh` has a `BOARD_OK=1` guard (:5), writes only to board `/tmp`
  and dmesg/dmesg tail, no destructive write/flash operations observed.

### Findings on `board-vpu-test.sh` / PLAN verification claims

1. **HIGH — IRQ delta parser measures only CPU0, not the IRQ total.**
   `board-vpu-test.sh:92,101` uses
   `awk '/GICv3.*Level.*iris/{print $2}' /proc/interrupts`.
   `/proc/interrupts` has `irq: CPU0 CPU1 ... chip info name`; `$2` is only
   CPU0's count. If the `iris` interrupt is delivered to another CPU, decode
   will show `IRIS_IRQ_BEFORE=0 IRIS_IRQ_AFTER=0` even when the VPU ran, causing
   a false FAIL (or masking a real delta). Sum the per-CPU columns (or use the
   appropriate interrupt index) instead.
2. **HIGH — no timeouts; a hung VPU/GStreamer blocks forever.**
   Every `gst-launch-1.0` (:75, :94), ffmpeg (:121, :130) and `v4l2-ctl`
   (:151-155) runs without `timeout`. Since this test deliberately exercises
   first-open firmware/SCM paths and unproven Gen2 firmware, a hang leaves no
   post-run dmesg/interrupt capture. Wrap each in `timeout`.
3. **MEDIUM — frame count and FPS are not actually measured.**
   The decode pipeline (:94-98) has no frame-count element; `fakesink` exit 0
   does not prove all 300 frames decoded, and
   `FPS_300_FRAMES=300/elapsed` (:104) assumes 300 frames regardless of actual
   output. Similarly encode `num-buffers=300` limits source buffers, not
   verified encoded frames; `enc.h264 > 10 KiB` is only prose in PLAN, not
   checked by the script. Use `identity`/`fpsdisplaysink` or count buffers.
4. **MEDIUM — script exits 0 even when required tests fail or are skipped.**
   Missing `gst-launch-1.0`, missing encoder/decoder node, or failed
   `gst-launch` only prints output; `|| true`/subshells never produce an overall
   PASS/FAIL or non-zero exit. The PLAN's pass criteria (fps >= 30, IRQ
   increase, dmesg clean, exit 0) are not enforced in code; a reviewer must
   manually inspect all files. Also node selection :60-63 matches any
   `*[Dd]ecoder*`/`*[Ee]ncoder*` in `--info` and last match wins; use stable
   `/sys/class/video4linux/*/name` or `v4l2-ctl --list-devices` card names.
5. **MEDIUM — pass criterion "decode IRQ increase proves hardware" is necessary
   but not sufficient by itself** because of (1) above and because CPU software
   decode could also be fast at 720p; combine corrected IRQ delta with frame
   count and `dmesg`/module evidence. The PLAN's "fps >= 30" threshold is a
   hardware-speed expectation, not a source-measured guarantee; keep it as a
   report field, not the sole proof.
6. **LOW — `dmesg`/privilege assumption unverified.** Script runs `dmesg`
   without checking `dmesg_restrict` or `id`; on a non-root shell errors are
   hidden by `|| true`/pipeline. Also `dpkg -s linux-image-7.2.0-qcom-next-20260826`
   hardcodes the package name; PLAN §2.5 itself notes a version mismatch
   between rootfs (`11quecpih1`) and newer kernel debs (`13quecpih1`). Query
   `dpkg -l 'linux-image-*'` / `uname -r` instead.
7. **LOW / unverified —** Whether Debian trixie ffmpeg 7.1.5 ships
   `h264_v4l2m2m` was not measured on the target; host Ubuntu ffmpeg 4.4.2 does
   ship it, which does not prove target behavior. PLAN correctly hedges this;
   script handles absence by printing "NOT present".
8. **LOW —** `/tmp` archive creation at end (`tar czf /tmp/vpu-test-...`) runs
   after all tests; if any earlier command hangs (finding 2) no archive is made.
   Saving individual sections as they complete would preserve evidence.

## Unverified by this review

- No board execution, no flashing, no kernel/rootfs/UKI/DTB rebuild; all
  hardware/audio/VPU runtime outcomes remain unverified.
- Compiled DTB binary contents (`out/...dtb`) not decoded; only DTS source
  checked.
- External topology source `/tmp/artopo` was only spot-checked (PRIMARY_MI2S_RX
  = 16); the m4 copy/generated binary, `alsatplg` output strings and UCM PCM
  indices were not built or validated.
- `v4l2-ctl` M2M command semantics and GStreamer/ffmpeg pipelines were not run.
