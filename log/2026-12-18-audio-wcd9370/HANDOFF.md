# Audio / DP / HDMI handoff (2026-12-18)

Repo: `/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK`
Branch `main`, pushed through `904dc11`. Worktree is dirty with the
unverified DP/HDMI/jack work described below.

## Boards

- `44afa12f`: our board. Use only `adb -s 44afa12f` / matching qdl serial.
- `ebaf82c6`: user's 1.7 board. NEVER touch it.
- Current `44afa12f`: `boot_id 191c3f96-481a-41dc-8cc4-f18c52b0bb5f`,
  kernel `#13quecpih1`, card `Quectel-Pi-H1`, user `p` exists.
  That flashed image contains the OCP 0007 patch and DMIC DTS, but its
  rootfs UCM was installed temporarily. The committed tree is now bumped to
  `BOARD_KERNEL_REV=14quecpih1` / `VENDOR_VER=9`, so the next formal build
  needs the normal kernel/rootfs/UKI/flash path.
- Automatic idle suspend is disabled on the board (GNOME user `p`
  sleep-inactive-ac/battery-type=nothing; logind IdleAction=ignore). Manual
  power-key suspend was observed once and works. Keep this when testing.

## Landed commits (all pushed to `origin/main`)

- `dc1bae0` audio DTS: WCD9370 SoundWire RX/TX, headset, AW8010
  simple-audio-amplifier DAPM aux-dev on tlmm142, LO SWR sinterval 0x07,
  card model `Quectel-Pi-H1`.
- `e147e9c` vendor UCM/topology link: board UCM and
  `Quectel-Pi-H1-tplg.bin -> QCM6490-IDP-tplg.bin`.
- `93f205d` audio log/evidence commit.
- `6455ca8` skill `skills/audio-wcd9370/SKILL.md` initial verified summary.
- `fa50c54` DMIC: VA macro/LPI_DMIC1 pinctrl, VA DAI link, `VA DMIC0/1`
  routing, UCM `Mic` device + MultiMedia2 mixer route; version bump 14/9.
  Verified on `44afa12f`: quiet RMS 307.7/307.7, speech 0.25 s window max
  RMS ~983/977 vs ~180 baseline; PipeWire shows
  `On-board digital microphone (LPI_DMIC1)`.
- `904dc11` DMIC quiet/stimulus WAV evidence
  (`log/2026-12-18-audio-wcd9370/board/dmic-{capture-SUMMARY,quiet-check,stim-2}*`).

## Verified on hardware

- WCD9370 headset playback and Headset Mic capture (stereo 48 kHz; headset mic
  ch0 RMS 297.381/peak 28450, ch1 0.000 in `s2c` capture).
- Stereo Line Out through WCD9370 AUX + AW8010 PA; clean/no stutter after
  SWR port-4 sinterval `0x07` and INT2 stereo routing.
- gpio142: `out low` in the post-detection idle state with Headphones active;
  `out high` while Line Out path active (path-state evidence, not proof of
  audible-only gating).
- DMIC acoustic capture as above.
- Headset jack interrupt/hotplug is not reliable: one boot-time insertion
  classified (`Plug type 4`, jack on), but a 6-action unplug/replug capture
  recorded 0/6 events; all WCD MBHC IRQ counters stayed 0
  (`board/jack-SUMMARY.txt`).

## Work in progress / uncommitted (do not accidentally commit as verified)

### OCP
- `boards/quectel-pi-h1/kernel/patches/0007-sound-soc-wcd937x-separate-hph-pa-off-from-clsh-collapse.patch`
  inserts 5 ms between HPH PA off and class-H POST_PA; compiled into current
  `#13quecpih1` image. Not yet stress-tested for end-of-playback OCP reset.
  Still untracked; do not claim OCP fixed until repeated playback cycles pass.
- Reference 1.7 commits: `ab1072f7f0`, `e8b1f61911`; LT9611 regulator
  stagger also mentioned but not implemented.

### Headset hotplug
- `jack-design.md` and `0008`–`0010` patches under
  `boards/quectel-pi-h1/kernel/patches/` are revised drafts (18:02), still
  untracked and not applied/built. Prior independent review
  `review-jackdp.md` found: cancel-work-under-mbhc-lock deadlock, dangling
  mbhc pointer/UAF, reboot notifier teardown missing, suspend bypass via
  runtime-PM direct_complete, lock/PM inversion, async ADC work drain, and
  need paired 0x305b plugged/unplugged measurement. Re-review the revised
  patches before building; do not assume they are accepted.
- Board measurement needed before relying on poll: read 0x305b with jack
  inserted and removed; verify `VA`/audio paths unaffected. Jack design is
  opt-in for wcd937x only; don't change generic codec behavior or us-euro
  default without measurement.

### HDMI audio (uncommitted)
- DTS worktree adds `mi2s0` pinctrl (gpio96/97/100/98) and
  `hdmi-playback-dai-link` (`PRIMARY_MI2S_RX` -> `<&lt9611_uxd_codec 0>`).
- `boards/quectel-pi-h1/kernel/drivers/lt9611uxd/lontium-lt9611uxd.c` is
  modified: removes global `hdmi-audio-codec` lookup, adds `.get_eld`,
  audio-only probe and PM/remove guards (review-media's HIGH PM issue was
  addressed in the draft).
- `boards/quectel-pi-h1/topology/Quectel-Pi-H1.m4` + `build-tplg.sh` and
  generated `boards/.../rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin`
  (currently a regular file replacing the committed symlink). It contains
  PRIMARY_MI2S_RX graph 16 (`device16.i2s_rx1`) plus WCD/VA graphs.
  Build script expects upstream m4 clone at `/tmp/artopo`
  (`linux-msm/audioreach-topology` commit 592149f).
- UCM draft: `log/2026-12-18-audio-wcd9370/ucm-hdmi-draft.conf`.
- Not built, not flashed, no HDMI display/audio test. Keep LT9611 rails
  always-on; L17B is shared with WCD/DMIC/LT9611. Check `hdmi-design-v2.md`
  and `review-media.md` for remaining unverified ELD/topology/clock risks.

### DP video / DP audio (uncommitted)
- DTS worktree adds `usb_1_sbu_mux` (`pericom,pi3usb102`, `gpio-sbu-mux`,
  enable GPIO165 active-low, select GPIO166 active-high), removes inherited
  `typec-mux@1c` (`nb7vpq904m`), disables inherited eDP/mini-DP path, and
  removes `/delete-node/ dp-dai-link;` to restore the standard DP link.
- DP video is **not verified**: no `/sys/class/drm/card0-DP-*/status`, no
  USB-C DP monitor capture. Hardware J2101 DP alt-mode uses U2104 controlled
  by GPIO165/166; inherited DTS was wrong. Old `invalid resource (null)`
  lines are non-fatal optional DP stream/MST regions (see revised
  `dp-design.md`), not the primary blocker.
- DP audio still needs graph 104 (`DISPLAY_PORT_RX_0`) merged into the same
  topology m4. Current generated topology has HDMI/WCD/VA only; DP playback
  would fail with `No graph found with id 104`. Add DP playback UCM device
  after topology build. 1.7 PAL/ACDB vendor fixes are not applicable and
  must not be copied.
- Do DP display verification first (USB-C DP monitor), then HDMI, then DP
  audio topology/UCM. One variable/build/flash at a time.

### Docs / skill
- Skill DMIC revision is in worktree (modified, uncommitted after `6455ca8`);
  check `tools/check-skills.sh` (last 0 errors/0 warnings) and review before
  committing. Design/review docs are untracked/working logs:
  `hdmi-design-v2.md`, `dp-design.md`, `jack-design.md`, `review-media.md`,
  `review-audio2.md`, `review-jackdp.md`; not all are committed.
- Debug leftovers under `log/2026-12-17-*` and many board captures are
  untracked; do not mass-add without checking.

## Build / flash reminders

- `tools/update-rootfs.sh` is required when modules/kernel debs change:
  `wcd937x` and WCD MBHC are `=m`; flashing only the UKI leaves old
  `/lib/modules` in rootfs. The 13 build was verified this way.
- Normal flow: build kernel deb/UKI (serial, no concurrent builds) ->
  `tools/update-rootfs.sh` with local repo packages if needed ->
  `tools/make-flash-image.sh` -> EDL qdl only to `44afa12f`.
- Never touch `ebaf82c6`; never flash the boot chain/GPT.
- Test order recommended: OCP headphone cycles -> jack patches and hotplug
  tests -> DP display -> HDMI audio -> DP audio topology/UCM. Automatic idle
  suspend must stay off; manual suspend is supported and should be tested
  separately.

## DP-only build/flash result (2026-12-18, `dpbuild`, uncommitted DTS)

- Built DP-display-only image to `44afa12f` (HEAD + DP-only DTS + 0007 OCP;
  HDMI DTS/driver/topology and 0008-0010 excluded), all build stages rc 0;
  rootfs updated to 14quecpih1/vendor 9; flashed efi+system with qdl serial
  44AFA12F. Board boot_id changed to `bf154cb7-fa94-4b3d-81ef-594b8c9de653`,
  kernel `#14quecpih1`, card `Quectel-Pi-H1`. Auto-suspend had to be
  re-disabled after reflash (now none/ignore).
- Structural DP evidence (`log/2026-12-18-dp-display/README.txt`):
  - `/sys/class/drm/card0-DP-1` exists, status disconnected/enabled disabled,
    modes empty; `card0-DSI-1` connected 1280x800.
  - `gpio_sbu_mux` (underscore) driver bound to `usb-1-sbu-mux`; pinctrl pins
    165/166 assigned; gpio165 high, gpio166 low.
  - `msm-dp-display` bound to `ae90000.displayport-controller`; pmic_glink,
    altmode, ucsi bound; `typec/port0` exists, no partner
    (expected with USB-C connected only to PC/no DP sink).
  - `devices_deferred` only wifi ath11k rproc.
  - dmesg still prints 3x `msm-dp-display ... invalid resource (null)`
    (non-fatal optional stream/MST regions), `qcom_pmic_glink ... Failed to
    create device link` for `usb-1-sbu-mux`, `88e8000.phy`, `88e0000.eud`,
    and `qcom_eud ... failed to get controller node for port 1`; still to
    diagnose before claiming DP works.
  - Reading `msm_dp_test_*` debugfs nodes with no DP sink caused 3 kernel
    NULL-deref oopses in `msm_dp_test_{active,data,type}_show` (board
    survived, tainted `D W O`); DO NOT read those debugfs test files.
  - Cannot prove DP video without a USB-C DP monitor: HPD/altmode/EDID/link
    training untested. Next step is attach USB-C DP monitor when USB port free.
- Source dirty work was restored after evidence collection; `out/` artifacts
  remain the DP-only build. No DP commit made.

## VPU smoke test (2026-12-18, temporary board install)

- WiFi `xiupax_5g` connected (IP 192.168.3.113); temporary apt installed
  `gstreamer1.0-tools`, `gstreamer1.0-plugins-bad`, `ffmpeg` on board
  (not persisted in image; rootfs now contains them until reflash).
- FFmpeg `h264_v4l2m2m` encode and decode both rc 0: 640x480 30 frames,
  640x480 H264 via `/dev/video1` Iris Encoder and `/dev/video0` Iris Decoder;
  GStreamer `v4l2h264enc` rc 0; GStreamer `v4l2h264dec` pipeline failed at
  h264parse not-negotiated because decoder SRC caps require
  `video/x-raw(memory:DMABuf)` NV12/P010, not system-memory NV12.
- Results: `log/2026-12-18-vpu/board-vpu-result.txt`; VPU hardware codec
  works at least for ffmpeg H.264 640x480. Common players need explicit
  V4L2 M2M/hwdec configuration; not yet tested. Formal recipe packages still
  pending (`debian/recipes/variant.yaml`).

