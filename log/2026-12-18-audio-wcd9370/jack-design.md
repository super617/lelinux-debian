# Quectel Pi H1 3.5 mm headset jack detection design (7.2)

Status 2026-12-20: **read-only research revision** (no build, no board, no
DTS/UCM change). It supersedes the earlier draft, which proposed a platform
`.shutdown`, a reboot notifier and `dev_pm_ops` suspend hooks; that draft is
what `review-jackdp.md` rejected, and it is also not how the 1.7 tree ended up.
This revision adopts the 1.7 final design and answers P0-1..P0-3, P1-4..P1-7,
P2-8..P2-10. The three patch files already in
`boards/quectel-pi-h1/kernel/patches/` (0008-0010, untracked) encode the old
design and have to be regenerated - see §5.

Sources: schematic `boards/quectel-pi-h1/docs/Quectel-Pi-H1_SCH_V1.3_20251128.pdf`
(sheets 5 and 6), the board captures in `board/` in this directory, 7.2 sources
in `out/quectel-pi-h1/kernel/src`, and the 1.7 reference tree
`1.7-QuecPi-QCLinux-BL01`: commits `760ad4b3e5`, `4b6e1b8282`, `530b3fabb7`,
`faad6abebc` (the last one is the real suspend fix and was missing from the
task list), userspace `b1a7b6b9c7`, `8e08a3d287`, `44a8c9d32a` (out of scope).

## 1. What the board does on 7.2 (measured)

### 1.1 Six plug/unplug actions with the codec idle: nothing is reported

Capture `board/jack-SUMMARY.txt` (boot `db531fa6`, read-only session, no
playback and no capture started, loggers alive from 211 s to 734 s uptime; the
user did unplug/plug x3 = 6 physical actions):

- Every WCD937x IRQ in `/proc/interrupts` stayed `0`: top-level `wcd937x`
  IRQ (row 247), `mbhc sw intr`, `Button Press/Release detect`,
  `Elect Insert`, `Elect Remove`, `HPH_L/R OCP detect`, `PDM WDOG INT`.
- `/dev/input/event4` (`Quectel-Pi-H1 Headset Jack`) evdev capture got **0
  bytes** across plug/unplug.
- `dmesg` has no MBHC/plug line for those actions.
- Different state, same board: one earlier boot did deliver an insertion while
  playback was running (`t1-idle-diag-later.txt`), 132.9 s after boot rather
  than at the physical plug - see §1.2. The impedance in that log is **33.9
  ohm** (33 959 milliohm), i.e. an ordinary 32 ohm headphone.
- SoundWire master IRQs (`GICv3 187/528 soundwire`) increment, but nested
  `wcd937x` MBHC IRQs do not.

Conclusion for this state: the nested MBHC interrupts are not masked or lost -
the codec generates no alert at all, while the SoundWire master interrupt that
would carry an alert does fire. Same signature as 1.7 measured in
`4b6e1b8282` (`INTR_MASK_0/1/2 = 0x4c/0xff/0x0f`, i.e. unmasked;
`STATUS`/`CLEAR`/`LEVEL` all zero).

### 1.2 The one boot where an insertion was delivered: `Plug type 4`

`board/t1-idle-diag-later.txt` (same board, different boot, playback active
because GNOME had the card open):

```
[  132.884164] wcd937x_codec audio-codec-0: cross connection found, Plug type 4
[  135.944083] ... wcd937x_mbhc_get_result_params: d1=5, c1=3, x1=0x2d37, z_val=33959 (milliohm)
[  136.000443] ... x1=0x2dc8, z_val=33376 (milliohm)
[  136.056617] ... x1=0x2d5e, z_val=33800 (milliohm)
```

- `Plug type 4` is `MBHC_PLUG_TYPE_GND_MIC_SWAP` (`wcd-mbhc-v2.h:87-94`), an
  **error path**, not a classification. It is printed from
  `wcd_correct_swch_plug()` (`wcd-mbhc-v2.c:1179-1186`), which only runs after
  `wcd_mbhc_adc_detect_plug_type()` scheduled it (`wcd-mbhc-v2.c:495-510`,
  called from the insert branch of `mbhc_plug_detect_fn()` at line 541). So on
  that boot the switch-detect IRQ **did** fire once - after the codec came up
  for playback, not at the physical plug.
- Afterwards `Headphone Jack` **and** `Mic Jack` were `on` (`t1-SUMMARY.txt:15`),
  i.e. a 33.9 ohm plug was reported as a headset. That fits the swap path
  flipping `GPIO_AUDIO` (`wcd937x_swap_gnd_mic()`, `wcd937x.c:2638-2647`, called
  from `wcd-mbhc-v2.c:1259-1264`) and the mic input then seeing live micbias.

So the correct statement is not "the IRQ never arrives" but: **the switch-detect
alert is delivered at most once per codec power-up and does not follow plug
edges; the electrical detect never fires; with the codec idle nothing arrives at
all.** A hotplug path therefore must not depend on any IRQ, must keep the codec
readable on purpose, and must classify the plug itself instead of trusting the
swap error path.

### 1.3 `0x305b` bit 4 is still unverified on this board (P1-6)

`0x305b` (`WCD937X_MBHC_MOISTURE_DET_FSM_STATUS`) is volatile
(`wcd937x-sdw.c:915-944`). All three captures read `0x12`
(`jack-regmap-precheck.txt`, `jack-after-snapshots.txt`,
`jack-after-snapshots2.txt`) and there is **no jack-removed control sample**, so
"bit 4 = inserted" is inherited from 1.7 `4b6e1b8282` (removed 0x00/0x02,
inserted 0x10/0x12/0x30) and is unverified here.

One useful detail: the regmap debugfs `registers` file prints `XX` for a
register it cannot read (`drivers/base/regmap/regmap-debugfs.c:255-262`), so a
printed `0x12` proves that read really went to the chip. It does not prove the
codec stayed awake across the six actions - `power/runtime_status` was not
recorded next to it. Both are part of the gate in §8.


## 2. Schematic confirmation (V1.3 20251128, sheets 5–6)

Method note: the sheets were read through the PDF text layer with coordinates
(`pdftotext -bbox-layout`; page 6 of the file is drawing sheet 6, "6 OF 25").
Pages were also rendered (`pdftoppm -r 200 -png`) but the agent in this pass
cannot display images, so the table below is the drawing's **text**, not a
visual inspection. Whoever acts on it must look at the sheet.

| Item | Sheet | What the drawing says |
|---|---|---|
| Codec | 5 | `U0601` **WCD9370**: `HPH_L`, `HPH_R`, `HPH_REF`, `MIC_BIAS1/2`, `AMIC2_INP/INM`, `MIC2_P_CODEC`, `MIC2_N_CODEC`, and **two** MBHC detect pins `MBHC_HSDET_L` / `MBHC_HSDET_G` |
| Jack | 6 | `J0701` `11-058146F-C`: contact 1 `GND`, 2 `MIC+`, 3 `R AUDIO`, 4 `L AUDIO`, 6 `DETECT` |
| Detect | 5+6 | jack pin 6 `DETECT` -> `R0718` 20K -> `HS_DET` -> codec `MBHC_HSDET_L`. `SW_DET` and `ELECT_INS_REM` appear nowhere in the 25-sheet PDF: the only contact signal reaching the codec is `HS_DET` |
| Audio nets | 6 | pin 2 -> `B0705` -> `R0722` 0R -> `MIC2_P`; pin 3 -> `B0709` -> `R0724` 33R -> `HPH_R`; pin 4 -> `B0707` -> `R0723` 33R -> `HPH_L`; pin 1 -> `R0714` 0R + `B0701` -> `HPH_REF` |
| MIC/REF switch | 6 | `U0702`, `U0703` `SGM3718YUWQ10G/TR` between codec-side `MIC2_P_CODEC`/`HPH_REF_CODEC` and jack-side `MIC2_P`/`HPH_REF`; `IN1`/`IN2` from `GPIO_AUDIO` via `R0702`/`R0709` 0R. `GPIO_AUDIO` is module TLMM gpio 8 (sheet 3), i.e. DTS `us-euro-gpios` |
| BOM | 6 | `R0707`, `R0708`, `R0725` are `NM` (not mounted) |

Three consequences the driver has to live with:

1. With no separate mechanical-switch or electrical-detect wire, the codec can
   only see the jack through `HS_DET`; 1.7 measured that neither `SW_DET` nor
   `ELECT_INS_REM` ever asserts on this wiring (masks unmasked, status zero),
   which is exactly what §1.1 shows on 7.2.
2. `GPIO_AUDIO` is *in* the mic path, so the `us-euro` default level is a
   functional choice, not cosmetic (§4.4).
3. `bias-pull-down` in `us_euro_hs_sel` (DTS lines 688-693) describes the pin
   before the driver owns it; once `devm_gpiod_get_optional(..., GPIOD_OUT_*)`
   runs, the output driver wins. It is not an argument against driving it high.

## 3. 7.2 driver map and 1.7 reference commits

### 3.1 7.2 source map

- `sound/soc/codecs/wcd-mbhc-v2.c`: struct `wcd_mbhc` 46–80 (no poll work);
  `wcd_cancel_hs_detect_plug` 418–427 (unlocks around `cancel_work_sync`);
  `wcd_mbhc_report_plug` 402–403 (WARN unless lock held);
  `mbhc_plug_detect_fn` 513–582 (repeated-insert cancel bug at 524–526);
  `wcd_mbhc_mech_plug_detect_irq` 584–592;
  `wcd_mbhc_adc_detect_plug_type` 494–510 (only schedules
  `correct_plug_swch`); `wcd_mbhc_find_plug_and_report` 461–484;
  `wcd_correct_swch_plug` 1147–1322 (first ADC read 1189–1191;
  `pm_runtime_get_sync` 1159); `wcd_mbhc_start` 1433–1444;
  `wcd_mbhc_stop` 1446–1453; `wcd_mbhc_init` IRQs 1539–1590;
  `wcd_mbhc_deinit` 1615–1632.
- `sound/soc/codecs/wcd937x.c`: MBHC callbacks 1384–1973;
  `wcd937x_mbhc_init/deinit` 2015–2052; component probe MBHC init 2591;
  codec remove 2598–2608; `set_jack` 2610–2622; platform probe 2905–2973;
  remove 2975–2984; no `.shutdown` or system `.pm` today; `us-euro`
  requested `GPIOD_OUT_LOW` at 2927.
- `sound/soc/codecs/wcd937x-sdw.c`: interrupt callback 121–127; probe 964;
  remove 1059–1064; runtime suspend/resume 1072–1094; no `.shutdown`.
- `sound/soc/codecs/wcd-common.c`: `wcd_interrupt_callback` 124–141.
- `drivers/soundwire/qcom.c`: alert lookup 620; IRQ handler alert branch
  760–880 (`sdw_handle_slave_status`).
- `sound/soc/qcom/common.c`: `qcom_snd_wcd_jack_setup` 342–396 creates card
  jack `"Headset Jack"` with pins `"Headphone Jack"`/`"Mic Jack"`.
- DTS: `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`; `wcd9370` node
  427–445 (`us-euro-gpios` line 432), `us_euro_hs_sel` 596–603 (contains
  `bias-pull-down`); no `qcom,mbhc-*`, so probe defaults `linein_th=5000`,
  `hs_thr=1700`, `hph_thr=50` apply (wcd937x.c 2944–2951).

The ranges above are the earlier, coarser ones. Exact anchors for the patch
series were re-checked in §5.1; two corrections: `wcd_mbhc_report_plug()` is
405-416 with the `WARN_ON` at 409 (not 402-403), and the
`pm_runtime_get_sync()` calls are at 762 (`wcd_mbhc_initialise`) and 1162
(`wcd_correct_swch_plug`), not 761/1159.

### 3.2 The 1.7 commits, read in full (including one the task list missed)

| Commit | What it adds | Root cause, from its own message |
|---|---|---|
| `760ad4b3e5` | optional `mbhc_plug_state()` callback; 200 ms `plug_poll_dwork`, 3-sample debounce on `0x305b` bit 4; arm in `wcd_mbhc_start`, `cancel_delayed_work_sync` in `wcd_mbhc_stop`; first version reports a hardcoded HEADPHONE and deliberately skips `wcd_mbhc_find_plug_and_report()` because `linein_th=5000` reclassifies the board's ~33 ohm plug as LINEOUT | jack not wired to the MBHC switch/electrical inputs, so `wcd_mbhc_mech_plug_detect_irq()` / `..._elec_plug_detect_irq()` never run; the moisture-FSM status is the only register that follows the plug (inserted `0x10/0x12/0x30`, removed `0x00/0x02`). Cost measured on 1.7 HW: ~37 us CPU per poll, 416 us wall clock |
| `4b6e1b8282` | poll insert branch runs the real ADC path (bias, micbias ramp, `wcd_mbhc_adc_detect_plug_type()`) with a runtime-PM ref around the `0x305b` read and the report; `wcd_correct_swch_plug()` runs `wcd_mbhc_compute_impedance()` before the first ADC read, then `wcd_measure_adc_once(MUX_CTL_IN2P)` + 2 x 100 ms HEADPHONE rechecks; `us-euro` default becomes `GPIOD_OUT_HIGH`; `wcd_mbhc_mech_plug_detect_irq()` reads the detection type before `wcd_mbhc_cancel_pending_work()` | (a) hardcoded HEADPHONE never set the mic bit, so the headset mic device was never selected; (b) a cold MBHC FSM returns a stale 0 mV, which `wcd_mbhc_get_plug_from_adc()` calls "3-pole headphone" - the real 1187 mV appears only after impedance runs; (c) with `us-euro` low the MIC is shorted to GND until some interrupt path flips the pin, so capture was digital silence; (d) a repeated insert event cancelled a classification in flight |
| `530b3fabb7` | `system_state` guards in the poll worker and in `wcd937x_mbhc_plug_state()`; on `SYSTEM_SUSPEND` requeue without bus access, otherwise stop | reboot/poweroff panicked twice: the poll lives on `system_wq` (not freezable) and the codec has **no** `shutdown()` callback, so nothing cancelled it before the SoundWire master powered down. Symptoms: `Asynchronous SError Interrupt` in `qcom_swrm_cpu_reg_read()` `readl()`, plus an oops in `wcd937x_mbhc_plug_state() -> pm_runtime_get_sync()`; board ended in EDL/9008 |
| `faad6abebc` (**the real suspend fix, missing from the task list**) | poll moved to `system_freezable_wq`; a `pm_notifier` sets a `suspended` flag on `PM_SUSPEND_PREPARE` and clears it on `PM_POST_SUSPEND`, because **s2idle keeps `system_state == SYSTEM_RUNNING`**; `wcd_mbhc_deinit()` gains `cancel_delayed_work_sync()` + `unregister_pm_notifier()`; `wcd937x_mbhc_plug_state()` returns `-EACCES` while the ADSP remoteproc is not `RPROC_RUNNING`, resolved from a `qcom,adsp-rproc` phandle via `rproc_get_by_phandle()` | `530b3fabb7` was not sufficient: s2idle kept polling with LPASS powered down, and ADSP SSR removed the SoundWire clock under a running poll - both still crashed |

`b1a7b6b9c7`, `8e08a3d287`, `44a8c9d32a` are 1.7 **userspace** fixes
(`pal-jack-default` 1 s polling -> evdev-triggered, PW-PAL default-selection and
volume restore). Out of scope here: this tree runs stock PipeWire/WirePlumber
with no PAL plugin, so none of it is portable.

### 3.3 What that history tells us not to build

- **No** platform `.shutdown`, **no** SoundWire `.shutdown`, **no** reboot
  notifier. `kernel_restart_prepare()` sets `system_state = SYSTEM_RESTART`
  before `device_shutdown()` (`kernel/reboot.c:94-99`), so a `system_state`
  check inside the poll covers reboot/halt/poweroff with no new lifetime
  problem. This removes review items P0-2 and P0-3.
- **No** `dev_pm_ops` / `pm_runtime_force_*` on the platform device. A
  freezable workqueue plus a PM notifier covers s2idle and deep suspend without
  touching the device's runtime-PM state. This removes P1-4.
- The poll takes its runtime-PM reference **outside** `mbhc->lock`; 1.7 takes it
  inside the lock in `wcd_mbhc_plug_poll_report()`, which works but is exactly
  the inversion P1-5 warns about.

## 4. Design: one optional poll, and nothing else

Everything is opt-in through `mbhc_plug_state`; a codec that does not provide
it (everything except WCD937x here) keeps today's IRQ/ADC behaviour bit for bit.

### 4.1 Mechanism and ownership (P0-1..P0-3, P1-5, P2-10)

```
  wcd_mbhc_start()            <- set_jack from qcom_snd_wcd_jack_setup
        |                        (sound/soc/qcom/common.c:342-396)
        +-- queue_delayed_work(system_freezable_wq, plug_poll_dwork, 0)
                 |
    every 200 ms: system_state / suspend flag
                 -> pm_runtime_get_sync(component->dev)      [outside lock]
                 -> read 0x305b bit 4 -> put_autosuspend      [outside lock]
                 -> 3 identical samples -> under mbhc->lock:
                      insert: bias on, micbias ramp,
                              wcd_mbhc_adc_detect_plug_type()   (async)
                      remove: wcd_mbhc_cancel_pending_work(),
                              wcd_mbhc_report_plug(0, <type>)
```

- **Owner** stays `wcd937x_priv`; nothing is added to `wcd937x_sdw_priv`, so the
  two SoundWire slaves cannot hold stale `mbhc` copies. Teardown is the
  existing `component_del()` -> `wcd937x_soc_codec_remove()`
  (`wcd937x.c:2598-2608`) -> `wcd937x_mbhc_deinit()` (`wcd937x.c:2047-2052`) ->
  `wcd_mbhc_deinit()` (`wcd-mbhc-v2.c:1615-1633`).
- **PM** is taken on `component->dev` (the platform device). That device already
  has `device_link_add()` to both slaves (`wcd937x.c:2803-2810`) and the codec
  regmap is the TX slave (`wcd937x.c:2817`), whose runtime-suspend path sets
  `regcache_cache_only()` (`wcd937x-sdw.c:1072-1094`). This is the same device
  `wcd_mbhc_initialise()` (`wcd-mbhc-v2.c:762`) and `wcd_correct_swch_plug()`
  (line 1162) already resume; **no** new `mbhc_pm_get/put` callback pair is
  needed (the existing 0008 patch adds exactly that - it goes away).
- **Lock rule:** never hold `mbhc->lock` across `pm_runtime_*` or
  `cancel_*_sync()`. The worker takes the PM ref, reads, and releases before it
  touches the lock; `wcd_mbhc_report_plug()` keeps its
  `WARN_ON(!mutex_is_locked())` contract (`wcd-mbhc-v2.c:405-416`) because the
  report helper locks.
- **Removal drains the classifier:** `wcd_mbhc_report_plug_removal()`
  (292-311) does *not* cancel `correct_plug_swch`, so an unplug inside the
  600 ms debounce would otherwise be followed by a stale insertion report. The
  removal branch calls the existing `wcd_mbhc_cancel_pending_work()` (427-433),
  which is meant to be called with `mbhc->lock` held (it drops it around
  `cancel_work_sync()`).

### 4.2 Lifecycle (P0-1, P0-2, P0-3, P1-4, P1-7)

| Phase | What happens | Where in 7.2 |
|---|---|---|
| start | after `wcd_mbhc_initialise()` succeeds: `plug_poll_prev = false`, debounce 0, `insert_deadline = 0`, `queue_delayed_work(system_freezable_wq, ..., 0)`. `prev = false` means a jack already inserted at start is reported after the debounce | `wcd_mbhc_start` 1433-1444 |
| running | 200 ms worker; every codec access under an explicit PM ref taken **outside** `mbhc->lock`; report helpers take the lock themselves | new worker |
| system suspend | no callback needed. `system_freezable_wq` stops the work at freeze; during s2idle `system_state` stays `SYSTEM_RUNNING` (`kernel/power/suspend.c:448-460` sets `SYSTEM_SUSPEND` only on the non-idle path), so a `PM_SUSPEND_PREPARE` flag makes the tick requeue without touching the bus | `wcd_mbhc_pm_notifier` + worker |
| resume | work is thawed and the next tick reads a real register; a plug/unplug that happened during sleep is reported after the normal 3-sample debounce (600 ms worst case). No seeding, no re-arm callback | worker |
| stop | `cancel_delayed_work_sync()` **before** taking the lock, then clear `current_plug`/`hph_status` under the lock. Fixes P1-7: today `wcd_mbhc_stop()` clears those fields with no lock at all | `wcd_mbhc_stop` 1446-1453 |
| reboot / halt / poweroff | worker returns without requeueing when `system_state` is neither RUNNING nor SUSPEND; `wcd937x_mbhc_plug_state()` also returns `-EACCES` there | worker + callback |
| deinit / unbind | `cancel_delayed_work_sync()` + `unregister_pm_notifier()` **before** `free_irq()`/`kfree()`; nothing else holds a pointer, so no UAF (P0-2), and the notifier cannot outlive the object (P0-3) | `wcd_mbhc_deinit` 1615-1633 |
| ADSP SSR | `wcd937x_mbhc_plug_state()` returns `-EACCES` while the remoteproc is not `RPROC_RUNNING`; the worker treats any error as "unknown, keep state" | `wcd937x.c` |

No lock is held across `pm_runtime_*` or `cancel_*_sync()`: the worker updates
its debounce state under the lock, drops it, and the report helper takes it
again (P0-1, P1-5).

Only WCD937x provides `mbhc_plug_state`; every behaviour above is opt-in, and
other codecs keep the generic IRQ/ADC path unchanged.

### 4.3 ADC classification (P2-9 plus the 4b6 root causes)

Applied in `wcd_correct_swch_plug()` for opt-in codecs:

- run `wcd_mbhc_compute_impedance()` (313-330) before the first ADC read when
  the HPH PA is off - that is what moves `MUX_CTL` to AUTO and restarts the MBHC
  FSM, so the ADC actually converts;
- read with `wcd_measure_adc_once(mbhc, MUX_CTL_IN2P)` (898-956, waits for
  ADC_COMPLETE) instead of the stale `wcd_measure_adc_continuous()` (859-896);
- keep a 2 x 100 ms HEADPHONE recheck as a cheap safety net (1.7 measured it
  never fires once impedance runs first);
- **never** turn a failed read into 0 mV. 0 mV means "3-pole headphone" to
  `wcd_mbhc_get_plug_from_adc()` (1082-1100), which is exactly how the wrong
  type gets reported. On `output_mv < 0` leave through the existing `exit:`
  label (`wcd-mbhc-v2.c:1299-1321`, micbias + pull-down cleanup, PM put), do
  not report, and let the next poll retry (`insert_deadline` expiry). Note the
  `exit:` path assumes `plug_type` is valid for its headphone branch - with an
  aborted classification it skips that branch, which is intended;
- read the detection type before `wcd_mbhc_cancel_pending_work()` in
  `mbhc_plug_detect_fn()` (513-582). 7.2 cancels at line 524 and only then reads
  the type at 526, so a repeated insert event destroys a classification that is
  still running - the 7.2 form of the 4b6 defect.

Insertion stays asynchronous (P2-9): the poll only *schedules*
`correct_plug_swch`; the report happens later in `wcd_correct_swch_plug()` ->
`wcd_mbhc_find_plug_and_report()` (455-484). To avoid restarting it on every
tick, the worker keeps an `insert_deadline` (15 s) and suppresses further
insert scheduling while `current_plug == NONE` and the deadline has not
passed; once reported, `current_plug != NONE` suppresses it anyway. The removal
branch clears `insert_deadline`, otherwise the next insertion after a removal
would be suppressed for the rest of the old window.

### 4.4 `us-euro` / GPIO_AUDIO (P2-8): evidence now exists, still not in this series

Measured on 7.2 with the current default `GPIOD_OUT_LOW` (`wcd937x.c:2927`):

- The first insertion after a boot in which the codec was powered for playback
  is reported as `cross connection found, Plug type 4`
  (`board/t1-idle-diag-later.txt`): the codec sees MIC shorted to GND, which is
  what a switch parked on the wrong side looks like electrically.
- The driver then flips the pin itself (`wcd937x_swap_gnd_mic()` ->
  `gpiod_set_value(..., !value)`, `wcd937x.c:2638-2647`) and the same plug ends
  up reported as a **headset** (`Headphone Jack` + `Mic Jack` on) although its
  impedance is 33.9 ohm - an ordinary 3-pole headphone.
- Headset-mic capture does work once that flip has happened
  (`board/s2c-capture-rms.txt`: ch0 RMS 297.381 lsb, ch1 0.000), but every boot
  starts from the wrong side again.

So LOW is not harmless: one false cross-connection, one swap cycle and one
wrong first classification per boot, and a mic path that depends on the error
path having run. 1.7's fix (default HIGH) is the right direction, but it is a
probe-time hardware state change and `us_euro_hs_sel` carries a pull-down. It
stays **out of this series** as a separate one-line patch with its own A/B
(2 boots LOW, 2 boots HIGH: `cross connection` present? first reported type?
mic RMS?). Recorded here, not changed.

### 4.5 Review mapping (P0-1..P2-10)

| Item | Resolution |
|---|---|
| P0-1 cancel-inside-lock deadlock | poll cancelled only outside `mbhc->lock`; `deinit` cancels before `free_irq`; no shutdown path holds the lock |
| P0-2 dangling `wcd_mbhc` UAF | no platform/SDW `.shutdown`, no reboot notifier; single owner; `deinit` runs once from component remove |
| P0-3 unteardown notifier | the only notifier is the PM notifier owned by `struct wcd_mbhc`, unregistered in `wcd_mbhc_deinit()` |
| P1-4 suspend callback bypassed by direct-complete | no `dev_pm_ops` at all; freezable workqueue + `system_state` + PM-notifier flag |
| P1-5 PM ref inside the lock | PM ref taken before locking and released before unlocking, in the worker only |
| P1-6 `0x305b` unverified | §8 gate; the series is not built before the paired capture exists |
| P1-7 `wcd_mbhc_stop()` without lock | worker cancelled outside the lock, state cleared under it |
| P2-8 us-euro default high | §4.4: separate follow-up with an A/B, not in this series |
| P2-9 async insertion | `insert_deadline` + `current_plug` gating; removal drains the classifier first |
| P2-10 two SDW slaves, one MBHC | `wcd937x_priv` stays the only owner; nothing added to `wcd937x_sdw_priv` |

## 5. Patch series: what exists today and what has to change

Three untracked files exist in `boards/quectel-pi-h1/kernel/patches/`
(`0008-sound-soc-wcd-mbhc-v2-add-plug-state-poll-fallback.patch`,
`0009-...-classify-jack-by-ADC-before-reporting.patch`,
`0010-...-add-MBHC-suspend-shutdown-lifecycle.patch`, written 2026-12-19,
`git apply --check` clean against `out/quectel-pi-h1/kernel/src`, never
compiled). They implement the **previous** revision and must be regenerated:

| File | Keep | Change |
|---|---|---|
| `0008` | callback, worker, debounce, freezable workqueue, cancel in deinit/stop | drop the `mbhc_pm_get/put` callback pair and the 3-state enum; use `pm_runtime_get_sync(component->dev)` outside `mbhc->lock`; add `insert_deadline` + removal-drain |
| `0009` | impedance-before-ADC, `wcd_measure_adc_once()`, 2 x 100 ms recheck, detection-type-before-cancel | do **not** map a failed ADC read to 0 mV (retry instead); drop the `us-euro` default change (now a separate follow-up, §4.4) |
| `0010` | ADSP rproc guard idea and the DTS phandle | drop `wcd_mbhc_suspend()`, `wcd_mbhc_shutdown()`, the platform `.shutdown`, `dev_pm_ops`, `pm_runtime_force_*` and `DPM_FLAG_NO_DIRECT_COMPLETE`; the freezable queue + PM notifier replace all of it |

### 5.1 Exact 7.2 places to touch (line numbers re-checked in this pass)

| File:line | Change |
|---|---|
| `wcd-mbhc-v2.h` `struct wcd_mbhc_cb` (~264) | add `int (*mbhc_plug_state)(struct snd_soc_component *)` |
| `wcd-mbhc-v2.c:16-29` | `WCD_MBHC_PLUG_POLL_MS 200`, `WCD_MBHC_PLUG_POLL_DEBOUNCE 3` |
| `wcd-mbhc-v2.c:46-80` | `plug_poll_dwork`, `pm_nb`, `plug_poll_prev`, `plug_poll_dbnc`, `suspend_in_progress`, `insert_deadline` |
| `wcd-mbhc-v2.c`, before `wcd_mbhc_start` (1433) | worker, report helper, PM notifier |
| `wcd-mbhc-v2.c:1433-1444` | arm the poll after a successful `wcd_mbhc_initialise()` |
| `wcd-mbhc-v2.c:1446-1453` | cancel poll outside the lock, clear state under it |
| `wcd-mbhc-v2.c:1503-1607` | `INIT_DELAYED_WORK` (next to line 1536) + `register_pm_notifier` |
| `wcd-mbhc-v2.c:1615-1633` | cancel poll + unregister notifier **before** `free_irq()`/`kfree()` |
| `wcd-mbhc-v2.c:522-526` | read detection type before `wcd_mbhc_cancel_pending_work()` |
| `wcd-mbhc-v2.c:1189-1191` | impedance first, `wcd_measure_adc_once()`, rechecks, no 0 mV fallback |
| `wcd937x.c:1960-1973` | `.mbhc_plug_state = wcd937x_mbhc_plug_state` |
| `wcd937x.c` ~2085 (moisture helpers) | `wcd937x_mbhc_plug_state()` |
| `wcd937x.c:2015-2052` | resolve / `rproc_put` the ADSP rproc |
| `wcd937x.h:88` | `WCD937X_MBHC_MOISTURE_DET_STATUS_PLUG BIT(4)` |
| DTS `wcd9370` node (~505) | `qcom,adsp-rproc = <&remoteproc_adsp>;` |

### 5.2 Sketches (shape, not final code; one-line comments)

Worker (the parts that differ from 1.7):

```c
static void wcd_mbhc_plug_poll_fn(struct work_struct *work)
{
	struct wcd_mbhc *mbhc = container_of(work, struct wcd_mbhc,
					     plug_poll_dwork.work);
	struct device *dev = mbhc->component->dev;
	bool present, do_report = false;
	int val;

	if (!mbhc->mbhc_cb->mbhc_plug_state)
		return;
	/* reboot/halt: the SWR master is already being torn down */
	if (system_state != SYSTEM_RUNNING && system_state != SYSTEM_SUSPEND)
		return;
	/* s2idle keeps system_state RUNNING; the notifier covers that case */
	if (system_state == SYSTEM_SUSPEND || READ_ONCE(mbhc->suspend_in_progress))
		goto requeue;

	/* PM ref outside mbhc->lock: resume may take component/regmap locks */
	val = pm_runtime_get_sync(dev);
	if (val < 0 && val != -EACCES) {
		pm_runtime_put_noidle(dev);
		goto requeue;
	}
	val = mbhc->mbhc_cb->mbhc_plug_state(mbhc->component);
	pm_runtime_mark_last_busy(dev);
	pm_runtime_put_autosuspend(dev);
	if (val < 0)
		goto requeue;			/* unknown: keep the last state */

	present = val;
	mutex_lock(&mbhc->lock);
	if (present == mbhc->plug_poll_prev) {
		mbhc->plug_poll_dbnc = 0;
	} else if (++mbhc->plug_poll_dbnc >= WCD_MBHC_PLUG_POLL_DEBOUNCE) {
		mbhc->plug_poll_dbnc = 0;
		mbhc->plug_poll_prev = present;
		/* never restart a classification that is still in flight */
		do_report = !present || mbhc->current_plug != MBHC_PLUG_TYPE_NONE ||
			    time_after(jiffies, mbhc->insert_deadline);
	}
	mutex_unlock(&mbhc->lock);

	if (do_report)
		wcd_mbhc_plug_poll_report(mbhc, present);	/* takes the lock */

requeue:
	queue_delayed_work(system_freezable_wq, &mbhc->plug_poll_dwork,
			   msecs_to_jiffies(WCD_MBHC_PLUG_POLL_MS));
}
```

Report helper (insert = schedule classification, remove = drain then report):

```c
static void wcd_mbhc_plug_poll_report(struct wcd_mbhc *mbhc, bool present)
{
	enum snd_jack_types jack_type;

	mutex_lock(&mbhc->lock);
	if (present) {
		mbhc->insert_deadline = jiffies + msecs_to_jiffies(15000);
		mbhc->mbhc_cb->mbhc_bias(mbhc->component, true);
		if (mbhc->mbhc_cb->mbhc_micb_ramp_control)
			mbhc->mbhc_cb->mbhc_micb_ramp_control(mbhc->component, true);
		wcd_mbhc_adc_detect_plug_type(mbhc);	/* schedules, no report */
		mutex_unlock(&mbhc->lock);
		return;
	}

	switch (mbhc->current_plug) {
	case MBHC_PLUG_TYPE_HEADPHONE:	jack_type = SND_JACK_HEADPHONE;	break;
	case MBHC_PLUG_TYPE_HEADSET:	jack_type = SND_JACK_HEADSET;	break;
	case MBHC_PLUG_TYPE_HIGH_HPH:	jack_type = SND_JACK_LINEOUT;	break;
	default:			jack_type = 0;			break;
	}
	mbhc->insert_deadline = 0;	/* a later insert must not be suppressed */
	if (jack_type) {
		/* a pending classification would re-report the plug afterwards */
		wcd_mbhc_cancel_pending_work(mbhc);
		wcd_mbhc_report_plug(mbhc, 0, jack_type);
	}
	mutex_unlock(&mbhc->lock);
}
```

Notifier, start/stop/deinit delta:

```c
static int wcd_mbhc_pm_notifier(struct notifier_block *nb, unsigned long action,
				void *data)
{
	struct wcd_mbhc *mbhc = container_of(nb, struct wcd_mbhc, pm_nb);

	if (action == PM_SUSPEND_PREPARE)
		WRITE_ONCE(mbhc->suspend_in_progress, true);
	else if (action == PM_POST_SUSPEND)
		WRITE_ONCE(mbhc->suspend_in_progress, false);

	return NOTIFY_OK;
}
```

```c
 /* wcd_mbhc_start(), after wcd_mbhc_initialise() succeeded */
+	if (mbhc->mbhc_cb->mbhc_plug_state) {
+		mbhc->plug_poll_prev = false;	/* report an inserted jack */
+		mbhc->plug_poll_dbnc = 0;
+		mbhc->insert_deadline = 0;
+		queue_delayed_work(system_freezable_wq, &mbhc->plug_poll_dwork, 0);
+	}

 /* wcd_mbhc_stop() */
+	cancel_delayed_work_sync(&mbhc->plug_poll_dwork);	/* outside lock */
+	mutex_lock(&mbhc->lock);
 	mbhc->current_plug = MBHC_PLUG_TYPE_NONE;
 	mbhc->hph_status = 0;
+	mutex_unlock(&mbhc->lock);

 /* wcd_mbhc_deinit() - before free_irq() and kfree() */
+	cancel_delayed_work_sync(&mbhc->plug_poll_dwork);
+	unregister_pm_notifier(&mbhc->pm_nb);
```

`wcd937x_mbhc_plug_state()`:

```c
static int wcd937x_mbhc_plug_state(struct snd_soc_component *component)
{
	struct wcd937x_priv *wcd937x = snd_soc_component_get_drvdata(component);
	struct device *dev = component->dev;
	unsigned int val;
	int ret;

	if (system_state != SYSTEM_RUNNING)
		return -EACCES;
	/* volatile register: a cache-only regmap cannot answer it */
	ret = pm_runtime_get_sync(dev);
	if (ret < 0 && ret != -EACCES) {
		pm_runtime_put_noidle(dev);
		return ret;
	}
	ret = regmap_read(wcd937x->regmap,
			  WCD937X_MBHC_MOISTURE_DET_FSM_STATUS, &val);
	pm_runtime_mark_last_busy(dev);
	pm_runtime_put_autosuspend(dev);
	if (ret)
		return ret;

	return (val & WCD937X_MBHC_MOISTURE_DET_STATUS_PLUG) ? 1 : 0;
}
```

ADC hunk (`wcd_correct_swch_plug()`, replaces 1189-1191):

```c
-	/* Find plug type */
-	output_mv = wcd_measure_adc_continuous(mbhc);
-	plug_type = wcd_mbhc_get_plug_from_adc(mbhc, output_mv);
+	/* the impedance run also starts the ADC FSM; a cold FSM reads 0 mV */
+	if (!wcd_mbhc_read_field(mbhc, WCD_MBHC_HPH_PA_EN))
+		wcd_mbhc_compute_impedance(mbhc);
+
+	output_mv = wcd_measure_adc_once(mbhc, MUX_CTL_IN2P);
+	if (output_mv < 0) {
+		/* 0 mV would mean "3-pole headphone": never fake it */
+		dev_warn_ratelimited(component->dev, "MBHC ADC failed: %d\n",
+				     output_mv);
+		goto exit;	/* micbias/pull-down cleanup; poll retries later */
+	}
+	plug_type = wcd_mbhc_get_plug_from_adc(mbhc, output_mv);
+
+	for (i = 0; plug_type == MBHC_PLUG_TYPE_HEADPHONE && i < 2; i++) {
+		msleep(100);
+		output_mv = wcd_measure_adc_once(mbhc, MUX_CTL_IN2P);
+		if (output_mv < 0)
+			break;
+		plug_type = wcd_mbhc_get_plug_from_adc(mbhc, output_mv);
+	}
```

`mbhc_plug_detect_fn()` hunk (7.2 lines 522-526):

```c
-	wcd_mbhc_cancel_pending_work(mbhc);
-
 	detection_type = wcd_mbhc_read_field(mbhc, WCD_MBHC_MECH_DETECTION_TYPE);
+	if (detection_type && mbhc->current_plug != MBHC_PLUG_TYPE_NONE)
+		goto exit;
+
+	wcd_mbhc_cancel_pending_work(mbhc);
```

The later `if (mbhc->current_plug != ...) goto exit;` at 536-537 stays; it is
the same test, just moved ahead of the cancel.

Build dependencies: `CONFIG_SND_SOC_WCD_MBHC`, `CONFIG_SND_SOC_WCD937X`,
`CONFIG_SND_SOC_WCD937X_SDW`, runtime PM, `CONFIG_PM_SLEEP`/`CONFIG_SUSPEND`,
and `CONFIG_REMOTEPROC` (guarded with `IS_ENABLED`, so a config without it
still compiles). No new Kconfig symbol.

## 6. Risks and what is still unknown

| # | Risk | Why it matters | Mitigation / how it would show up |
|---|---|---|---|
| R1 | `0x305b` bit 4 may not track presence on this board (P1-6) | the whole poll rests on it | §8 gate; if it fails, the series is dropped and the option is a jack-detect GPIO/U0702 redesign, not a patch |
| R2 | 200 ms poll with a PM ref keeps the codec out of runtime autosuspend | idle power and SoundWire activity | 1.7 measured CPU only (37 us/poll), never power. Measure `power/runtime_status`, `runtime_suspended_time` and `/proc/interrupts` over 60 s idle, before and after |
| R3 | latency: 3-sample debounce (600 ms) + ADC + impedance run (1.7 saw 357 ms from event to HEADSET) | user-visible delay, GNOME default-sink switch is later still | acceptance allows <= 1 s; lowering the poll period trades R2 for latency |
| R4 | re-scheduling classification while it is still running | double reports, cancelled classification | `insert_deadline` + `current_plug` gate (P2-9); test step 6 |
| R5 | ADSP SSR guard needs the rproc to be registered at codec probe | SSR during a poll still crashes | best effort like 1.7; check the `no ADSP rproc` info line; SSR test step 9 |
| R6 | `wcd_mbhc_cancel_pending_work()` (427-433) calls `cancel_work_sync()` with `mbhc->lock` held | latent deadlock if it races the work it cancels | same pattern as the existing removal paths; lockdep + step 8; keep the removal-drain before `wcd_mbhc_report_plug()` |
| R7 | `us-euro` LOW misclassifies the first insertion (measured, §4.4) | headphone reported as headset, mic device offered with no mic | separate one-line patch with the A/B of §4.4; not in this series |
| R8 | buttons: the DTS has no `qcom,mbhc-buttons-vthreshold-microvolt`, so all four thresholds default to 500 mV (and every boot logs the missing property) | media/volume buttons cannot be told apart | out of scope for hotplug; add only with a measurement of the real button ladder |
| R9 | `us-euro` swap means the *first* classification after boot is the one that flips the pin | until R7 is fixed, R1's gate must be measured twice: with the pin still LOW and after a swap | §8 requires both idle and playback/after-swap samples |

## 7. Board test plan (after §8 passes and the lead grants a slot)

1. Build gate: kernel deb only (`tools/build-kernel-deb.sh quectel-pi-h1`), then
   UKI; report the applied patch list and the rc. No flash in the build step.
2. Boot: `cat /proc/asound/cards` shows `Quectel-Pi-H1`; jack input device
   exists (`/dev/input/by-path/platform-sound-event`), `evtest` available.
3. 20 plug/unplug cycles, 3-pole headphone: exactly one `SW_HEADPHONE_INSERT`
   on and one off per action, `Headphone Jack` control follows, latency
   <= 1 s, no duplicate/stale event; the `wcd937x` IRQ rows stay 0 (that is
   the poll-only confirmation).
4. 20 cycles, 4-pole headset: `SND_JACK_HEADSET` + `Mic Jack` on, mic capture
   non-zero RMS (`arecord` on the headset mic, spoken stimulus), classification
   never reports a plain headphone first (the 4b6 symptom).
5. 20 cycles with nothing plugged, and 20 with the jack held half-inserted for
   200 ms: no chatter, no double reports (debounce).
6. Race: plug then unplug within 300 ms, 20x: no stale insertion after the
   removal, no `Unexpected current plug_type` WARN, no work left queued.
7. Suspend: codec autosuspended (idle > 1 s, check
   `power/runtime_status`); 5 x s2idle and 5 x deep, plugging or unplugging
   during sleep each time: no SoundWire/SError in `dmesg`, state reported after
   resume, polling resumes (a later unplug is seen).
8. Reboot/poweroff: 10 x `reboot` and 10 x poweroff/cold boot: no SError,
   oops, panic or EDL/9008 fallback; `dmesg` clean around `system_state`.
9. ADSP SSR: this SDK documents no supported way to trigger an ADSP recovery;
   if the lead has one (vendor crash test / `remoteproc` debug), run it and
   confirm the poll logs `-EACCES` skips and recovers with no panic. Otherwise
   mark this step **not run**.
10. Unbind/rebind and `rmmod`/`insmod` of the codec modules while idle: poll
    cancelled, notifier unregistered, subsequent reboot/poweroff clean (P0-2,
    P0-3). Both SDW slaves share one owner, so only one cancel should happen.
11. Re-run the §8 register/interrupt capture after the tests; store raw logs in
    this directory. Acceptance: one event per action for 3- and 4-pole, correct
    jack bits, no duplicates, correct recheck after a mid-sleep change, no
    access after teardown, no suspend/reboot faults.

## 8. Gate: prove the alert is dead and the bit tracks the plug (P1-6)

Do this **before** the patches are built. Read-only: no register writes, no
reboot, playback only where stated. Keep the raw output in this directory.

```bash
SR=/sys/kernel/debug/regmap/sdw:3:0:0217:010a:00:3-wcd937x_csr
SDW=/sys/bus/soundwire/devices/sdw:3:0:0217:010a:00:3/power
PLT=/sys/bus/platform/devices/audio-codec-0/power
snap() {                       # $1 = label
  echo "== $1"; date +%T
  grep -E '^(305[ab]|3125|346[b-f]|347[0-6]):' "$SR/registers"
  echo -n 'slave '; cat "$SDW/runtime_status" "$SDW/runtime_suspended_time"
  echo -n 'plat  '; cat "$PLT/runtime_status" "$PLT/runtime_suspended_time"
  grep -E 'wcd937x|mbhc sw intr|Elect (Insert|Remove)' /proc/interrupts
}
```

- `0x346b-d` are the interrupt masks, `0x346e-f`/`0x3470` the status,
  `0x3471-73` clear, `0x3474-76` level; `0x3125` is the plug-detect FSM status
  and `0x305b` the moisture/contact status the poll would use.
- The regmap debugfs file prints `XX` when a read fails
  (`drivers/base/regmap/regmap-debugfs.c:255-262`), so `305b` showing `XX`
  means "codec not readable at this sample" and must not be counted as removed.
- Sequence, codec idle: `snap idle-removed`, insert 3-pole, `snap idle-3pole`,
  remove, `snap idle-removed2`, insert 4-pole, `snap idle-4pole`, remove,
  `snap idle-removed3`. Then repeat the whole sequence with playback running
  (`speaker-test -D hw:0,2` or a 10 s `aplay`), because §1.2 shows the FSM only
  runs once the codec is powered.
- Pass: bit 4 of `0x305b` is 0 in every removed sample and 1 in every inserted
  sample, same polarity for 3-pole and 4-pole, in the idle and the playback
  runs; masks `0x346b-d` unchanged; status `0x346e-f`/`0x3470` and level
  `0x3474-76` all zero across physical actions (this is the proof the alert is
  never generated, and the justification for the poll); the `wcd937x` IRQ rows
  stay 0 while the `soundwire` master rows move.
- Fail (bit 4 flat, or set with the jack empty): **stop**. There is no presence
  source in that register on this board; the design has to use a different
  signal (jack-detect GPIO, or poll the U0702 side), not a workaround.

