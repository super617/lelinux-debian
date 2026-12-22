# Review of jack-design.md and dp-design.md (read-only)

Reviewer: review-jackdp
Scope: read-only against `out/quectel-pi-h1/kernel/src` (7.2 source with the
pre-existing board patches) and `log/2026-12-18-audio-wcd9370/board/`.
No builds, no edits, no board access.

Line numbers below are from the current tree:
`out/quectel-pi-h1/kernel/src` unless stated otherwise.

---

## A. Headset jack design (`jack-design.md`)

### P0-1 — Cancel-inside-lock deadlock in the proposed poll lifecycle

`jack-design.md` §5.1 req 6 (lines 197-201) and §5.2 (lines 214-219) put the poll
worker under `mbhc->lock` and also require `wcd_mbhc_deinit`/`wcd_mbhc_shutdown`
to cancel the delayed work. The existing deinit already takes the same lock:

- `sound/soc/codecs/wcd-mbhc-v2.c:1625` `mutex_lock(&mbhc->lock);`
- `wcd-mbhc-v2.c:1626-1627` `wcd_cancel_hs_detect_plug()` + `cancel_work_sync()`
- `wcd_cancel_hs_detect_plug()` itself does
  `mutex_unlock(&mbhc->lock); cancel_work_sync(); mutex_lock();`
  (`wcd-mbhc-v2.c:418-427`).

If the poll delayed work is running and blocked on `mbhc->lock` (it must take
the lock per the design), calling `cancel_delayed_work_sync()` while holding
`mbhc->lock` deadlocks. This is worse than the current `correct_plug_swch`
case because the poll work is the one acquiring that lock. The design must
state that poll cancel is done **before** taking `mbhc->lock` (and before
`free_irq`/`kfree`) and must not reuse the lock-holding deinit block.

### P0-2 — Dangling `wcd937x->wcd_mbhc` gives a shutdown UAF

The design adds platform `.shutdown`, SoundWire `.shutdown` and a reboot
notifier that all call `wcd_mbhc_shutdown(wcd->mbhc)` (`jack-design.md:180-184`,
221-225). But the codec component remove path frees `wcd_mbhc` without
clearing the pointer:

- `sound/soc/codecs/wcd937x.c:2598-2608` (`wcd937x_soc_codec_remove` ->
  `wcd937x_mbhc_deinit`)
- `wcd937x.c:2049-2053` calls `wcd_mbhc_deinit(wcd937x->wcd_mbhc)`
- `wcd-mbhc-v2.c:1629` `kfree(mbhc)`

After any module unload / component unbind / rebind, a later reboot/poweroff
calls the shutdown path with a freed `mbhc` pointer. `wcd937x->wcd_mbhc` must
be set to `NULL` after deinit and every shutdown/notifier path must tolerate
NULL and a removed/dead device.

### P0-3 — Reboot notifier registration has no teardown described

`jack-design.md:180-183` registers a reboot notifier per `wcd937x_priv`, but
§5.2 (lines 214-225) and §5.1 don't unregister it in `wcd937x_remove`, probe
error paths, or before module unload. A notifier left registered after
unbind/module removal executes freed code/data on the next reboot. Also note
`wcd937x_remove` currently calls `component_master_del()` first
(`wcd937x.c:2975-2984`), which is what invokes the codec component remove, so
the notifier must be unregistered and the poll shut down before
`component_master_del()` tears the component down.

### P1-4 — System-suspend callback can be bypassed while codec is runtime-suspended

The design relies on platform `dev_pm_ops` `.suspend`/`.resume` to cancel and
re-arm the poll (`jack-design.md:186-194`). The platform device is runtime-PM
enabled with a 1 s autosuspend and no runtime callbacks
(`wcd937x.c:2963-2969`). The kernel has the `direct_complete`/smart-suspend
optimization for runtime-suspended devices (`drivers/base/power/main.c:1969-1985`,
`2254`, `2426`). If the device is autosuspended when system suspend starts and
the bus/PM core takes `direct_complete`, the driver `.suspend` is not called
and the poll work stays armed through system suspend, which is exactly the
path the 1.7 work (`530b3fabb7`) had to suppress.

Need to either use `pm_runtime_force_suspend/resume` (`pm_runtime_force_suspend`
cannot be skipped the same way) or explicitly disable runtime PM / verify on
the target kernel that `.suspend` runs while the codec is autosuspended. The
design currently treats this as guaranteed without evidence.

### P1-5 — Lock ordering / runtime-PM ref inside `mbhc->lock`

§5.1 req 6 and §5.2 put `wcd937x_mbhc_plug_state()` (which does
`pm_runtime_resume_and_get(component->dev)` per req 5) inside `mbhc->lock`.
Meanwhile `wcd_mbhc_cancel_pending_work()` drops `mbhc->lock` around
`cancel_work_sync(correct_plug_swch)` (`wcd-mbhc-v2.c:418-432`), and the correct
work already calls `pm_runtime_get_sync(component->dev)`
(`wcd-mbhc-v2.c:1159`). Combined with `wcd_mbhc_deinit` and remove's
`pm_runtime_disable()` after `component_master_del` (`wcd937x.c:2980`), this
creates lock/runtime-PM inversion in the suspend/remove paths. Take the runtime
PM reference outside `mbhc->lock`, or clearly define the lock order and do not
call `cancel_work_sync()` while holding a lock the work may need.

### P1-6 — Board evidence does not prove `0x305b` bit 4 tracks presence

`jack-design.md:21-23` says `0x305b = 0x12` (bit 4 set) "with the headset
inserted" and that it "is the only observed register that follows jack
presence". Every available header capture has the same single value, with no
paired plugged/unplugged reading:

- `board/jack-regmap-precheck.txt:22` -> `305b: 12`
- `board/jack-after-snapshots.txt:9` -> `305b: 12`
- `board/jack-after-snapshots2.txt:15` -> `305b: 12`
- `board/jack-SUMMARY.txt:17` says "(same as baseline)" but no baseline value
  with the jack removed is recorded in `board/`.

`0x12` has bits 4 and 1 set; without an unplugged control, the criterion
(bit 4 = presence) is unverified. Add an explicit A/B register read with the
jack physically removed vs inserted (and ideally 3/4-pole) before committing to
the patch. Note also the 1.7 commit `4b6e1b8282` claim about the bit is
inherited, not measured here.

### P1-7 — `wcd_mbhc_stop()` resets `current_plug` without the lock

`wcd-mbhc-v2.c:1446-1453` clears `current_plug`/`hph_status` with no
`mbhc->lock`. The proposed poll removal branch maps `current_plug` to a jack
type and calls `wcd_mbhc_report_plug()` (`jack-design.md:199-201`), and
`wcd_mbhc_report_plug()` WARNs unless the lock is held (`wcd-mbhc-v2.c:402-403`).
If `set_jack(NULL)` calls `wcd_mbhc_stop()` while a poll cycle is in flight,
the removal can be dropped or report with `NONE`. The stop path must set state
under the same serialization used by the poll worker and ensure the worker is
stopped before clearing `current_plug`.

### P2-8 — us-euro default-high changes probe hardware state without 7.2 measurement

`wcd937x.c:2927` requests `us-euro` as `GPIOD_OUT_LOW`; the swap callback
toggles it (`wcd937x.c:2643-2646`). Patch 2 (`jack-design.md:140-144`) proposes
changing this to default high based only on 1.7's commit `4b6e1b8282`. The
board pinctrl state `us_euro_hs_sel` includes `bias-pull-down`
(`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts:596-603`), which is in
tension with "default high"; verify the GPIO output setting wins and that no
other consumer owns gpio 8. This is a hardware state change at probe and the
design's own risk section admits it is not reverified on 7.2.

### P2-9 — Insertion is asynchronous; design wording implies synchronous report

The design says a poll present sample runs bias/micbias ramp +
`wcd_mbhc_adc_detect_plug_type()` and "report" (`jack-design.md:197-201`).
In 7.2 `wcd_mbhc_adc_detect_plug_type()` only schedules `correct_plug_swch`
(`wcd-mbhc-v2.c:494-510`); the actual ADC classification and `snd_jack_report`
happen later in `wcd_correct_swch_plug()` (which itself takes
`pm_runtime_get_sync`, line 1159, and `mbhc->lock` via
`wcd_mbhc_find_plug_and_report`, lines 461-484). The debounce/state machine
must treat "insertion scheduled" vs "insertion actually reported" separately,
or else the next poll sample can cancel the work it just scheduled. This is
also the path the design's `wcd_mbhc_cancel_pending_work()` requirement
(lines 199-201) interacts with.

### P2-10 — Two SDW slave devices vs one platform MBHC owner

The design proposes adding an `mbhc` pointer to `wcd937x_sdw_priv`
(`jack-design.md:222-225`). There are two SDW slaves (RX and TX) attached to
one `wcd937x_priv`, and both currently get the same `wcd937x` back-pointer
(`wcd937x.c:2755-2776`). Storing a second `mbhc` copy in both slaves can go
stale independently; either resolve through `wcd->wcd937x->wcd_mbhc` or make
one owner. Also `wcd9370_remove` is called for both slaves; make
`wcd_mbhc_shutdown` idempotent across the two and across the platform remove.

---

## B. DisplayPort audio design (`dp-design.md`)

### P1-D1 — "DP controller binds cleanly" ignores 9 probe errors; no DP connector evidence

`dp-design.md:18-30` cites only `msm_dpu ... bound ae90000.displayport-controller`
(`board/dmesg-full.txt:1021`). The same log has 9 resource errors during
`msm-dp-display` probe:

- `board/dmesg-full.txt:738-740`, `758-764`:
  `msm-dp-display ae90000.displayport-controller: error -EINVAL: invalid resource (null)`

That message comes from `devm_ioremap_resource` / `dev_err_probe`
(`lib/devres.c:135`), meaning the DP driver requested a resource that is
missing/not described in the DT. This is not analyzed in the design and
undermines the claim that the DP path is healthy apart from the SBU mux.

There is also no board capture of `/sys/class/drm/card0-DP-*/status`, modes,
or HPD/altmode GPIO state in `board/`. So "the board has DP hardware" is
supported only by the schematic (J2101, SBU, U2104 at schematic lines
13640-14176, no NB7VPQ904M), not by measured video bring-up. Treat DP video as
unverified (the design does mark it unverified in §1, which is good, but the
probe errors still need root-causing).

### P1-D2 — SBU mux replacement plan is incomplete and exact binding unverified

The inheritance mismatch is real:

- `qcs6490-rb3gen2.dts:753` `typec-mux@1c { compatible = "onnn,nb7vpq904m"; ... }`
- `board/dmesg-full.txt:709` `qcom_pmic_glink ... Failed to create device link
  ... supplier 1-001c`
- `board/dmesg-full.txt:754` `qcom_eud ... failed to get controller node for port 1`
- schematic has U2104 (`DIO32221MP10`) on GPIO165/166, not NB7VPQ904M.

But `dp-design.md:131-140` only says "verify exact 7.2 `gpio-sbu-mux`
binding/ports before editing". The inherited node is wired with three ports
(`redriver_usb_con_ss`/`redriver_phy_con_ss`/`redriver_usb_con_sbu` at
`qcs6490-rb3gen2.dts:769-794`); simply swapping the compatible and adding
enable/select GPIOs is not sufficient unless the port graph to
`pmic_glink`/`usb_dp_qmpphy_out` is correct. Also `orientation-gpios = <&tlmm 140>`
is inherited and the design itself notes it is not traced against H1 schematic.

### P1-D3 — Topology rebuild has no source or packaging path in the tree

The gap analysis is correct and verified:

- `QCM6490-IDP-tplg.bin` (shipped target via
  `boards/quectel-pi-h1/rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin
  -> QCM6490-IDP-tplg.bin`) has no `device104`/`DISPLAY_PORT_RX_0` strings.
- `QCS6490-RB3Gen2-tplg.bin` has `device104.display_port_rx1` /
  `DISPLAY_PORT_RX_0 Audio Mixer/Playback` and no WCD 113/120 graphs.
- So a merged topology is genuinely required.

However, the design's "generate from a QCM6490-IDP m4 copy"
(`dp-design.md:143-146`) has no source to copy: no audioreach/alsa topology
`.m4` source for QCM6490-IDP or RB3Gen2 exists in the repo (only prebuilt
`.bin` under `out/.../firmware`). The build method, `alsatplg` version, and
the vendor-deb packaging route for the new blob are all unverified. Also the
current file is a rootfs symlink; replacing it requires touching the packaged
rootfs content (via the vendor deb channel, per repo rules), not just dropping
a file in `out/`.

### P2-D4 — Kernel DAI/link/graph compatibility claims check out

Spot-checked and consistent with this source:

- `mdss_dp` has `#sound-dai-cells = <0>` (`kodiak.dtsi:5748`) and is
  `status = "okay"` in the parent DTS (`qcs6490-rb3gen2.dts:806-808`).
- `DISPLAY_PORT_RX_0 == 104`
  (`include/dt-bindings/sound/qcom,q6dsp-lpass-ports.h:109,134`).
- `q6apm_lpass_dai_prepare()` opens graph id `dai->id` and streams
  (`sound/soc/qcom/qdsp6/q6apm-lpass-dais.c:279-294`); DP hw_params sets
  `cfg->dp_idx = 0` for `DISPLAY_PORT_RX_0` (lines 172-177).
- `sc8280xp_snd_init()` handles `DISPLAY_PORT_RX_0` and calls
  `qcom_snd_dp_jack_setup(..., "DP0 Jack", ...)` (`sc8280xp.c:157-171`), and
  `qcom,qcm6490-idp-sndcard` maps to this driver (`sc8280xp.c:432`).
- `sc8280xp_be_hw_params_fixup()` forces 48 kHz/S16_LE/2 ch
  (`sc8280xp.c:193-215`), while the DP DAI advertises S24/192k
  (`q6dsp-lpass-ports.c:82-97`); the design correctly flags this limitation.

The design's claim that `sound-dai = <&mdss_dp>` resolves through the
hdmi-codec child created by `drm_connector_hdmi_audio_init()` is plausible:
`drm_bridge_connector.c:1028-1043` creates it during connector init using
`bridge->hdmi_audio_dev` (`dp_drm.c:318`). Note this is **not** gated on sink
presence, so the design's risk item about a conditional DP component creation
(§6 last bullet) is actually the opposite: the codec platform device is
created at DRM connector init; the real risk is whether the inherited
eDP-wired `dp-connector` being disabled leaves a DP bridge connector path at
all.

### P2-D5 — Duplicate `dp-dai-link` risk is in the proposed edit, not current DT

Current board DTS has only `/delete-node/ dp-dai-link;`
(`boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts:529`), and the parent DTS
has one node (`qcs6490-rb3gen2.dts:1255-1266`). There is no duplicate today.
The design's plan to "restore the standard DP BE link (undo the delete)" should
simply remove the `/delete-node/` line; if instead it adds a new `dp-dai-link`
while leaving the delete-node line in place, node ordering/inheritance becomes
fragile and could produce a duplicate or missing node. Use one mechanism only.

### P2-D6 — DP audio is gated on active video, as stated

`msm_dp_audio_prepare()` bails when `active_stream_cnt == 0`
(`drivers/gpu/drm/msm/dp/dp_audio.c:287`), and video must be active first. The
design correctly states this. No DP audio or video measurement exists in
`board/`, so DP audio remains entirely unverified end-to-end.

---

## Priority summary

**Blockers before implementing the jack patch:**
1. P0-1 cancel-inside-lock deadlock.
2. P0-2 dangling `wcd_mbhc` -> shutdown UAF.
3. P0-3 reboot notifier unregister/teardown missing.
4. P1-6 no paired 0x305b plugged/unplugged evidence.
5. P1-4 suspend callback may be skipped while runtime-suspended.

**Blockers before expecting DP audio:**
1. P1-D1 9 `invalid resource (null)` probe errors unexplained; no DRM DP
   connector evidence.
2. P1-D2 GPIO SBU mux port wiring and binding not verified.
3. P1-D3 topology source/build/packaging method absent from repo.
4. P2-D5 avoid duplicate `dp-dai-link`; remove the delete-node line instead.
