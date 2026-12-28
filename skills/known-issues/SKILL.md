---
name: known-issues
description: >-
  The open defects and design debts of this SDK as of the last audit, each with
  its evidence, impact and the agreed fix direction, plus the order to work them
  in. Read it before starting any SDK change, before trusting a rebuilt deb or
  a "nothing changed" result, and when asked "what is left to do", "known
  issues", "已知问题", "还有什么没做", "继续改造", "TODO", or "why does the board
  run an old kernel/driver". Not a how-to for building (see build) or flashing
  (see flash).
---

# Known issues and design debts

Audit date: 2026-12-16, after the board refactor (commit `f62e6ed`). Evidence
for the build/boot facts lives in `log/2026-12-16-board-refactor/README.txt`.

> **The tree is Debian-only.** The tracked Yocto layer `le2.1/meta-quectel` was
dissolved into `boards/quectel-pi-h1/` on 2026-12-16 (path-only move, no source
change); only `le2.1/meta-qcom` remains, as the kernel pin.

**When you fix an item: delete its row here, say so in the commit message, and
add any new pitfall to the skill that owns that area.**

## 1. Stale-artifact risks (fix first: they make old output look new)

| ID | Issue | Evidence | Fix direction |
|---|---|---|---|
| S1 | `repo_put` (tools/lib.sh) silently replaces a deb with another one of the **same version** | 17:02 rebuild left `linux-image…-1quecpih1` with different bytes from the flashed one | refuse to overwrite an existing `Package_Version` with different content unless `FORCE=1`; or embed a build counter in the version |
| S2 | The kernel step is skipped when the debs exist; patches/config edits without a `BOARD_KERNEL_REV` bump reuse the old kernel | `build-firmware.sh` step 1 checked file presence only | **resolved 2026-12-17** by per-component input-hash stamps (`kernel`, `kmod-*`, `vendor`, `rootfs-pkgs`, `images`, `stamps/` under `out/<board>/`) in `build-firmware.sh` + `tools/lib.sh`: a changed input rebuilds that component. Evidence `log/2026-12-17-incremental-rootfs/run4-stamps-build2.txt` (stamps fresh, stage 5 incremental, images rebuilt) |
| S3 | `config-diff.txt` compares against `out/flash/rootfs/boot/config-$KVER`, a leftover of the old flow | tools/build-kernel-deb.sh:162 | take the QLI config from the QLI linux-image deb (download it), or drop the report when absent, documented |

## 2. Structure / board-agnostic debts

Before porting this SDK to another board, read `skills/add-board/SKILL.md` §4a:
several things here are correct only for the Quectel Pi H1 display hardware.

| ID | Issue | Where | Fix direction |
|---|---|---|---|
| B1 | Board names in shared code | `debian/recipes/rootfs.yaml` (`/usr/lib/quectel-pi-h1/gis-session.sh`, first-boot unit), `tools/get-bootaa64.sh` (DEST path) | move board files into `boards/<board>/rootfs/` (vendor deb); give get-bootaa64.sh a `<board>` argument |
| B2 | Board binaries in two places: `boards/<board>/` and `debian/<board>/hw/` (stub, bootaa64.efi) | tools/make-uki.sh, tools/make-flash-image.sh | single `boards/<board>/hw/` (git-ignored binaries) |
| B3 | Container tags bumped by hand; `tools/run-debos.sh` defaults to `debos-trixie:2`, `tools/lib.sh` to `:3` | a Dockerfile fix without a tag bump is silently ignored (hit once) | tag = short hash of the Dockerfile; run-debos.sh sources lib.sh |
| B4 | Legacy tools and outputs still present | `out/{kernel-build,kernel-deb,kmod,drmmod,drmmod2,offtest,local-repo,flash,rootfs.tar,rootfs-x,*.efi}` | **done 2026-12-16**: `tools/integrate-lt9611.sh` and `tools/yocto-build-driver.sh` deleted with the Yocto layer; cleaning the `out/` top level is still open |
| B5 | A board's display logic lives in the **shared** recipe: `debian/recipes/rootfs.yaml` writes `/etc/modprobe.d/lt9611-uxd-only.conf` (a driver blacklist) and the GIS session wrapper | found 2026-12-16 while fixing the UXC path; removing the blacklist entry there changed all boards at once | move every such file to `boards/<board>/rootfs/` and ship it in the vendor deb |
| B6 | `patches/0002-lt9611uxc-respect-panel-arbitration.patch` reads `lcd_info`, a symbol that only exists because the vendor UXD driver defines it | any other board copying the patch needs the vendor tree too | re-implement without the symbol: `depends-on = <&panel_ws>` in the DTS, each bridge deciding from its own I2C answer |
| B7 | One full kernel build (~30 min cold) per board, for a handful of fragments and patches | `tools/build-kernel-deb.sh <board>` builds per board by design | fine for one or two boards; with more, share one kernel + `of_machine_is_compatible()`-guarded patches + per-board DTBs |

## 3. Image correctness

| ID | Issue | Evidence | Fix direction |
|---|---|---|---|
| I1 | `/etc/machine-id` is filled in `rootfs.tar`; every board shares one id | `tar xOf rootfs.tar ./etc/machine-id` is 33 bytes | truncate it to empty at the end of the recipe (systemd generates it on first boot) |
| I2 | No default `FW_SRC` for the firehose programmer since outputs moved to `out/<board>/` | builder had to copy `prog_firehose_Qcm6490_ddr.elf` by hand | default FW_SRC from `board.env` (e.g. `boards/<board>/hw/`), clear error otherwise |
| I3 | `tee-supplicant.service` failed on boot | `systemctl --failed` on board 44AFA12F | not investigated |
| I4 | `WARNING kernel/sched/idle.c:269 do_idle` once on CPU5 at ~3.5 s, non-fatal | serial log of board 44AFA12F | compare with the QLI prebuilt kernel; try `cpuidle.off=1` as A/B |
| I5 | LT9611UXC boards got no display: the image **blacklisted** `lontium_lt9611uxc`, the driver refused to probe unless `lcd_info.detected == 3`, it oopsed twice once those were fixed (`drm_bridge_add+0x48`, then `pc : 0x0` in `drm_bridge_edid_read`), and after all that its `mode_set` still never enabled HDMI TX | UXC board 2026-12-16: 0 UXC lines in the boot log, `tar xOf rootfs.tar ./etc/modprobe.d/lt9611-uxd-only.conf` shows the blacklist, manual `modprobe` prints `Waiting for LT9611UXD probe`, both oops traces are in `log/2026-12-16-board-refactor/build/`, and the vendored driver's `mode_set` only writes `0xd00d`.. | **fixed and verified on hardware**: blacklist entry and `detected == 3` gate removed, and the bridge now uses the **in-tree** `lontium-lt9611uxc` driver instead of the vendor port (the vendor one probes, reads EDID and reports HPD but never lights the screen). Display works at 1920x1080. Intermittent black screen (about 40% of boots, late EDID) fixed by `patches/0003`, see display §1g. Details in `gpu-drm/files/ADAPTATIONS.md` §5 |
| I6 | adbd started but no adb device appeared on the host | cause was the Type-C port having no USB **data** cable to a host: `/sys/class/udc` is empty then, and `adbd-usb-gadget` does `[ "${UDC}" ] || exit 0`, so the gadget is never created; the board DTS has `usb@a600000` `dr_mode = "otg"` for that port | resolved, not a defect: with a data cable attached the UDC appears as `a600000.usb`, the host sees `18d1:0100`, and `adb shell` works as root. The gadget script's silent exit is still worth knowing when adb "does not work" |
| I7 | Board **hangs** when it suspends: desktop idle 15 min -> black screen, adb and USB gone, the power key does not wake it, only a power cycle recovers | 2026-12-17 on ebaf82c6: GNOME defaults are `sleep-inactive-ac-timeout=900`, `sleep-inactive-ac-type='suspend'`; `systemctl suspend` with `mem_sleep=s2idle` lost USB after 4 s and never returned; `/sys/power/mem_sleep` defaults to `deep`, and `a600000.usb` / `usb1` have `power/wakeup=disabled`, so there is no way back even if the suspend itself worked | **fixed and verified on ebaf82c6 (2026-12-18)**: `wakeup-source` on `&usb_2` (else dwc3-qcom powers the GDSC off instead of arming the PHY wake IRQs), udev `70-quectel-usb2-wakeup.rules` enables wakeup on the USB-A chain, `system-sleep/50-adbd-usb-resume` re-binds adb. `systemctl suspend` in `deep` (default) and `s2idle`: USB keyboard/mouse and power key wake it, HDMI returns. The black screen after an unblank was DPU `-119` (1920 wide split over LM_2/LM_3 without DSPP), fixed by `kernel/patches/0004-0006` (upstream FROMLIST); 43 blank cycles, no per-cycle leak. Evidence `log/2026-12-18-suspend-wake/` |
| I8 | Headset-mic capture on `hw:0,3` (2ch 48k S16_LE) returned all-zero or ch0 peak=32768 rms~5264 mean~-1174 zc=2 / ch1=0 (DC, not audio); DMIC worked; `AT+HEADSET_START` logged round1 DC / round2 `FAIL` silence | **resolved with caveats 2026-12-28** (`log/2026-12-28-mic-compare/e2e/`): DTS drops `qcom,mbhc-headset-vthreshold-microvolt=<2000000>` and adds `qcom,mbhc-headphone-vthreshold-microvolt=<2000000>`; `atci_media` jack check accepts `hp \|\| mic` instead of `hp && mic`. Option A DTB + updated atci deb on board 44afa12f: baseline capture rms~180-245 zc~49k (AC, not DC/zero); 1 kHz probe amp1k mid 200 vs early 8.6 at sink 1.0; `AT+HEADSET_START` logs jack hp=1 mic=0, record peak=1474 rms=169.4, gain=8.0 peak_after=11792 rms_after=1355.4, restore sink 55 volume 0.40 rc=0/0, `PASS`; user audibly confirmed sound. `Mic Jack` evdev=0 is expected (headset classified HEADPHONE; both `hph_thr` 2000 > default `hs_thr` 1700, so `wcd_mbhc_get_plug_from_adc` no longer returns HEADSET). Root cause beyond these measured fixes is not claimed; headset buttons, 3-pole and Line Out/HDMI edge cases are not verified. Evidence `log/2026-12-28-mic-compare/` | do not change mixer defaults; run `log/2026-12-28-mic-compare/e2e/VERIFICATION.txt` for final board acceptance, including the unverified edge cases |

## 4. Missing features

| ID | Feature | Notes |
|---|---|---|
| F1 | Stage selection in `build-firmware.sh` (`STAGES=` / `--from N`), e.g. images only, rootfs only | today only `FORCE_KERNEL=1`; every run rebuilds kmods, vendor deb and the whole rootfs |
| F2 | Cached base rootfs (53 min -> ~3 min when only debs change) | researched and feasible: `log/2026-12-16-rootfs-cache/PLAN.md`; parked by the user |
| F3 | Record installed package versions per build in rolling mode | needed to diff two rolling builds |
| F4 | Skip the ~1 GB `linux-image-*-dbg` deb | most of the ~7 min incremental kernel time |
| F5 | Package QAIRT/QNN userspace as debs (vendor-packaging) and run a model on HTP/CDSP | no QNN/QAIRT/QNN-EP deb in the image; pin one version (meta-qcom 2.50.0.260828 vs Pi-H1 2.47.0.260601 vs Edge Impulse .eim 2.47 ABI risk), QCS6490 = Hexagon/HTP V68; acceptance: `qnn-net-run` or `.eim` executes on HTP/CDSP with log. Evidence `log/2026-12-25-hackster-yolov5-analysis/README.txt`, `taskA-sdk-static.md` §2.3-2.4, `log/2026-12-23-npu-investigation/README.txt` §5, `le2.1/meta-qcom/recipes-ml/qairt/qairt-sdk_2.50.0.260828.bb` | build deb via `tools/build-vendor-debs.sh` / local repo per `skills/vendor-packaging/SKILL.md`, pin the version set |
| F6 | Hexagon DSP lookup gap for `Quectel Pi H1` and QAIRT skel path mismatch | `/usr/share/hexagon-dsp/conf.d/*.yaml` has no machine entry for `Quectel Pi H1`, and QAIRT recipe installs skels under `/usr/share/qcom/qcm6490/...` while Debian fastrpc 1.0.10 searches `/usr/share/hexagon-dsp/...`; default `fastrpc_test -d 3` fails 0x80000600 (passes 3/3 only with /tmp symlinks). Evidence `log/2026-12-23-npu-investigation/README.txt` §3, `log/2026-12-23-npu-apt-trial/task1-fastcv.md`; acceptance: default `fastrpc_test -d 3` 3/3 PASS and FastCV default `FASTCV_OP_EXT_QDSP`/`EXT_CDSP` PASS without /tmp symlinks | add yaml mapping (e.g. `qcm6490/Thundercomm/RB3gen2/dsp`) and align skel install path; wait for backports `hexagon-dsp-binaries` 0~20261124 which still lacks the Quectel Pi H1 yaml |
| F7 | Edge Impulse Linux runner + Python SDK/deps for the article workflow | none of edge-impulse runner, `edge_impulse_linux`, OpenCV/PyAudio/sox is in the current rootfs. Evidence `log/2026-12-25-hackster-yolov5-analysis/taskA-sdk-static.md` §2.3, `hackster-article.md`; acceptance: two `.eim` models run via runner/Python on NPU/CDSP with version-aligned QNN stack and logs | package via local repo, aligned with F5; treat as optional until F5/F6 pass |

## 5. Not yet verified

| What | Status |
|---|---|
| `DEBIAN_MODE=pinned` build | never run |
| add-board flow with a second board directory | never run |
| Waveshare DSI panel board | flashed twice 2026-12-16; boots to `login:` once the serial cable is connected; **the panel itself is still untested** (flex cable broken), so the panel-present path — mux to the panel side, `lcd_info.detected = 1`, both bridges bowing out — has never run on hardware |
| LT9611UXC path (HDMI) | verified 2026-12-16 with the in-tree `lt9611uxc` driver: `card0-HDMI-A-1` connected/enabled at 1920x1080. The vendor UXC port was abandoned (it never enables HDMI TX), and `patches/0002` (panel arbitration, reads `lcd_info`) has not been exercised either |
| LT9611UXD path on a UXD carrier | PASS 2026-12-16 19:50 on board 44AFA12F with the final image (`5quecpih1`, Debian-only layout): `lt9611uxd 0-0041: HDMI connected`, 2560x1440, GDM active, `eth0` up; UXC fails harmlessly (`0-002b: failed to read revision: -6`) |
| Board EBAF82C6 | flashed OK, never powered back after qdl reset (no UART at all) |
| NPU/QNN/Edge Impulse on QCS6490 | never verified: no QNN/QAIRT/Edge Impulse in image; FastRPC/CDSP/ADSP healthy and `fastrpc_test -d 3` pass only via /tmp symlink workaround (`log/2026-12-23-npu-investigation/README.txt`); FastCV test ran CPU mode only. Board currently offline/EDL (`adb` no device; last `lsusb` 05c6:9008 per `log/2026-12-23-npu-apt-trial/task1-fastcv.md` §9), so no on-board retest |

## 6. LT9611 adaptive detection (fixed 2026-12-16)

The design (`boards/quectel-pi-h1/kernel/drivers/ADAPTATIONS.md`,
sources in the same directory) is one DTB declaring all three display clients and
letting them arbitrate at runtime through the global `struct lcd_panel_info
lcd_info`, whose `detected` byte means:

| Value | Written by | Meaning |
|---|---|---|
| `-1` | default | undecided: the LT9611 probes defer |
| `1` | panel probe, I2C read OK | MIPI panel owns DSI, LT9611 bows out |
| `2` | panel probe, I2C read failed | no panel, mux stays on HDMI, LT9611 may probe |
| `3` | LT9611UXD error path | 0x41 got no answer, try UXC at 0x2b |

The variant is decided by which I2C address answers (0x2b = UXC, 0x41 = UXD),
and the DSI owner by `tlmm6` (low = LT9611, high = panel). Both LT9611 drivers
are built from vendor sources (`lontium-lt9611uxd.c`, now under
`boards/quectel-pi-h1/kernel/drivers/lt9611uxd/`; the vendor UXC port was deleted —
UXC runs from the in-tree driver plus `patches/0002`).

Measured on the UXC board (2026-12-16 17:15, serial capture):

```
[   11.332997] lt9611uxd 0-0041: Failed to write unlock register: -6
[   11.342592] lt9611uxd 0-0041: failed to read chip id.      <- sets detected=3
[   11.359787] ws_touchscreen 3-0045: I2C read failed: 1      <- panel sets detected=2
[  223.907082] lt9611uxc 0-002b: Waiting for LT9611UXD probe   <- manual modprobe
```

Three independent defects (the first one is the root cause; my first reading blamed a
lost udev autoload before the rootfs existed, which was **wrong** — the module was
blacklisted in the recipe):

1. **The image blacklisted the UXC driver.** `debian/recipes/rootfs.yaml` wrote
   `/etc/modprobe.d/lt9611-uxd-only.conf` with `blacklist lontium_lt9611uxc`, a
   leftover from when only UXD carriers existed. Blacklists stop alias autoload,
   so nothing ever loaded it. The manual `modprobe` succeeded, which is what made
   the blacklist visible at all.
2. **Last writer wins.** UXD sets `3` at 11.34 s, then the panel probe overwrites
it with `2` at 11.36 s. UXC requires exactly `3`, so it defers forever.
3. **`-EPROBE_DEFER` with nothing pending is a permanent defer.** UXD returns
`-ENODEV`, so it never probes again and `3` is never restored.

Board 44AFA12F works only because the UXD chip itself answers at 0x41; the
adaptive path that is supposed to cover UXC carriers has never run.

Fix applied 2026-12-16: drop the `detected == 3` gate entirely (the UXC driver now
probes whenever the panel does not own the DSI and returns `-ENODEV` when 0x2b is
silent), un-blacklist the module, and load both bridges from
`boards/quectel-pi-h1/rootfs/etc/modules-load.d/lt9611.conf`. A presence check
(`i2c_smbus_read_byte` before the driver's reset sequence) was written first and
**rejected**: a chip that is really there can NACK before reset, which would break
the working UXD board. `lcd_info` is still defined in the UXD module, so a carrier
with UXC and the panel but no UXD would need the definition moved.

Open: this fix has not been booted on hardware yet (image rebuilt 2026-12-16).

## 7. Work order

1. S1, S3 (stale artifacts) — now the top priority, because the LT9611 work
   needed four kernel-deb revisions in one afternoon (`1quecpih1` -> `5quecpih1`)
   and S1 is exactly the trap that makes that dangerous. S2 (skipped kernel step)
   is resolved by the input-hash stamps, see §1.
2. B5, B6 (board logic leaking into shared files) — cheap now, expensive with a
   second board in the tree.
3. F1 (stage selection) — the user asked for a `buildall`-style flow;
   `./build-firmware.sh <board>` already chains all stages.
4. I1, I2, B1–B3.
5. F2–F4, then I3/I4 investigations.
6. F6 first (yaml machine mapping / skel path): cheap config fix that unblocks
   default `fastrpc_test -d 3` and F5/F7. Then F5 (QAIRT/QNN debs, pin one
   V68 version: meta-qcom 2.50 vs Pi-H1 2.47 risk) and verify HTP/CDSP inference.
7. F7 (Edge Impulse runner/Python stack) only if reproducing the article flow.
   Never copy Pi-H1 Yocto `QCM6490_fw.zip`/`QCM6490_dspso.zip` into the image;
   track backports `hexagon-dsp-binaries` (20261124 still has no Pi H1 yaml).
   The article's LT9611 edits, suspend mask and Yocto build flow are not needed.

Done and verified on hardware 2026-12-16: I5 (LT9611UXC display) and I6 (adb needs
nothing but a data cable; not a defect).

Each item is one commit, verified with the cheapest real check (`bash -n`,
`CONFIG_ONLY=1`, deb listing, `tar tf`); anything touching the recipe needs a
rebuild and a boot before it is called done.
