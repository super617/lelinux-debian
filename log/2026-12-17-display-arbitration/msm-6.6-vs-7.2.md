# Waveshare 8" MIPI panel: 6.6 vendor kernel vs our 7.2 kernel, code-level comparison

Task #16, 2026-12-17. Read-only: no tracked file edited, nothing built, no board /
serial / adb touched. All conclusions below are from source reading; anything that
needs a boot is marked **unverified**.

Trees compared (abbreviated in citations):

| tag | path | version |
|---|---|---|
| **V6.6** | `/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/sources/quectel-src/kernel/qcom-6.6` | 6.6.116, git repo, branch `master_r02`, HEAD `be90100374` |
| **O7.2** | `out/quectel-pi-h1/kernel/src` (this SDK, patched) | 7.2.0 qcom-next, `Makefile:2-3` |

Context read first: `log/2026-12-17-display-arbitration/panel-hang-analysis.md`.
Symptom being explained: hard hang ~150 ms after `[drm] Initialized msm`, right
after `msm_fbdev allocated 1280x800 fb`, i.e. during the first automatic fbdev
modeset commit onto DSI0 -> `panel_bridge(waveshare)`.

## TL;DR

1. **No vendor hack is missing.** V6.6's only panel-path vendor code is the
   endpoint 0-4 loop (ported, `dsi.c:121-148`) and `disp-enable-gpios` (not in our
   DT, so inert). The DSI enable/PHY/lane/mode_flags code is the same in both trees.
2. **We found one provable defect in our own tree**, on exactly the code path that
   runs in the silent window: our panel driver's port of `drm_panel_init()`
   (`.../panel-waveshare-dsi.c:644-647`) lost `INIT_LIST_HEAD(&panel->followers)`
   and `mutex_init(&panel->follower_lock)`, and 7.2's `drm_panel_prepare()` walks
   that zeroed list (`drm_panel.c:151-161`). Vendor 6.6 calls the real
   `drm_panel_init()` (`:631`) and is immune. This fires in the *first* bridge
   pre_enable callback, before any DSI register is touched, which is why no DSI
   timeout/PLL message appears — and it fires while holding the new 7.2
   `encoder->bridge_chain_mutex`, which is why the whole system goes quiet.
3. Verification cost: static defect, so the check is the fix; the panel driver is a
   module (~45 s rebuild) but delivery still needs a deb + rootfs + UKI + flash
   because adb is unusable with the panel attached. Ranked causes and per-cause
   checks in §6.

---

## 1. Vendor changes under the paths in question (V6.6 git evidence)

V6.6 is a real git repo, so this is `git log --oneline -- <paths>` rather than a grep.
15 commits touch `drivers/gpu/drm/msm` at all; per-file stats from
`git show --stat`:

| commit | touches (of the 5 paths in scope) | display-relevant? |
|---|---|---|
| `8b6d015f79` "实现LCM HDMI UXD UXC兼容" | `msm/dsi/dsi_manager.c` (+26), `panel/panel-waveshare-dsi.c` (new, 782), `panel/Makefile` | **yes** — the endpoint loop + the panel driver itself |
| `608ac408a4` "开机在DSI面板显示Quectel启动logo" | `msm/msm_fbdev.c` (+11) | **yes** — removes `.owner` from `msm_fb_ops` so the kernel logo is drawn |
| `c7c277023a` "合入 stable 6.6.116-155 + LE1.8/2.0" | `msm/dsi/dsi_host.c` (+30), `disp/dpu1/dpu_kms.c` (-2) | **yes** — DSC bonded pclk, `ctrl_size -= io_offset`, drop `dev_pm_opp_set_rate(dev,0)` in `dpu_runtime_suspend` |
| `a37f2711d2` "新增分支，用于qclinux基线提升" | `drm_of.c` (+55), `msm/dsi/dsi_host.c`, `dsi_manager.c`, `phy/dsi_phy_7nm.c`, `msm_mdss.c` | **yes** — this is the 6.6.116 baseline rebase: adds `drm_of_get_lane_mapping()`, moves `msm_dsi_phy_set_usecase()` **before** `msm_dsi_host_register()`, DSI PLL inverter/rate fixes |
| `554e202075` "本地化管理的内核代码同步更新到1.3版本" | `msm_mdss.c` (+95), `msm/dsi/dsi_host.c` (+3) | **yes** — adds the `cpu-cfg` register-bus ICC vote (see 1.4) |
| `36371f3b6c` | `dp/dp_display.c`, `dpu_kms.c` | no (DP only) |
| `0777373146` | `dp/dp_display.c` | no |
| `d4575ad9e7`, `8adc7a0e97`, `0b20eab06e`, `85ffdf0ccf`, `ab1072f7f0`, `45877de9a9`, `7f44563e64` | `adreno/*`, `msm_gem_submit.c`, `msm_gpu*`, `msm_iommu.c` | no (GPU, not DSI) |
| `4368984406` | whole kernel, initial import | n/a |

`grep -rn 'quectel\|Quectel\|QUECTEL\|lcd_info\|waveshare'` over
`msm/`, `panel/`, `bridge/panel.c`, `drm_bridge.c`, `drm_of.c` in V6.6 adds nothing
beyond the comments quoted below.

### 1.1 `dsi_manager.c` — the endpoint 0-4 loop (V6.6 `8b6d015f79`)

V6.6 `msm_dsi_manager_ext_bridge_init()`, `dsi_manager.c:516-560`:

```c
516 int msm_dsi_manager_ext_bridge_init(u8 id)
...
525	 for (i = 0; i < 5; i++) {
533		ext_bridge = devm_drm_of_get_bridge(&msm_dsi->pdev->dev,
534			msm_dsi->pdev->dev.of_node, 1, i);
536		if (!IS_ERR(ext_bridge)) break;
537		pr_err("bridge/panel No:%d attach failed\n", i);
539	 pr_err("Using bridge/panel on endpoint %d\n", i);
541	msm_dsi->external_bridge = ext_bridge;
...
545	ret = drm_bridge_attach(encoder, ext_bridge, int_bridge,
546			DRM_BRIDGE_ATTACH_NO_CONNECTOR);
547	if (ret == -EINVAL) {
549		ret = drm_bridge_attach(encoder, ext_bridge, int_bridge, 0);
...
555		connector = drm_bridge_connector_init(dev, encoder);
```
Note the **`-EINVAL` fallback to `flags = 0`** (line 549): for a bridge that rejects
`NO_CONNECTOR` the bridge makes its own connector. Our port of this loop is in a
different file and function (see §4), and the fallback does not exist in 7.2's
design at all.

### 1.2 `msm_fbdev.c` — logo gate (V6.6 `608ac408a4`)

`msm_fbdev.c:59-71`: `static const struct fb_ops msm_fb_ops = { /* no .owner */ ... }`.
This only affects whether `fbcon` draws the logo; it does not change the modeset
path. Listed for completeness because it is in `drivers/gpu/drm/msm`.

### 1.3 `dsi_host.c` (V6.6 `c7c277023a`, `a37f2711d2`)

* `dsi_adjust_pclk_for_compression(mode, dsc, is_bonded_dsi)` — DSC-only; our panel
  has no DSC (`msm_host->dsc == NULL`), inert.
* `msm_host->ctrl_size -= cfg->io_offset;` in `msm_dsi_host_init()` (`dsi_host.c:1900`
  area) — an **out-of-bounds guard on the register mapping window**, not an enable
  path change. Not present in 7.2 (§3.5).
* `a37f2711d2`: `dsi_mgr_setup_components()` now sets the PHY usecase before
  `msm_dsi_host_register()` (`dsi_manager.c:74-116`). 7.2 has the same shape.

### 1.4 `msm_mdss.c` — register-bus ICC vote (V6.6 `554e202075`)

V6.6 adds `reg_bus_path` (`of_icc_get(dev, "cpu-cfg")`) and, in `msm_mdss_enable()`,
`icc_set_bw(msm_mdss->reg_bus_path, 0, mdss_data->reg_bus_bw ?: DEFAULT_REG_BW /* 153600,
msm_mdss.c:33 */)` (`msm_mdss.c:49, 57-74, 287-293, 347`).

**7.2 has the same feature upstream** (O7.2 `msm_mdss.c:44-47, 51-76, 258-262, 312`,
`msm_mdss->reg_bus_bw = mdss_data->reg_bus_bw` at `:418`) with `reg_bus_bw` taken from
the match data; `qcom,sc7280-mdss` -> `data_74k` = 74000 (O7.2 `msm_mdss.c:593`), and
V6.6 `sc7280_data.reg_bus_bw = 74000` from the same vendor patch. **Same vote, no difference.** The `devm_of_icc_get`/`of_icc_get` difference
(leak vs devm) is irrelevant at boot.

### 1.5 `dsi_host.c` — `disp-enable-gpios` (vendor-only feature, V6.6)

V6.6 hosts a downstream feature that 7.2 does not have:
`dsi_host_init_panel_gpios()` `dsi_host.c:1594-1614` (parses `"disp-enable-gpios"` on
the panel node, called from `dsi_host_attach()` `dsi_host.c:1633`), and
`msm_dsi_host_power_on()` asserts it `dsi_host.c:2404-2405`,
`power_off()` de-asserts it `dsi_host.c:2436-2437`.

**But our board DT declares no `disp-enable-gpios`** (`boards/quectel-pi-h1/dts/
qcs6490-quectel-pi-h1.dts:251-271`, panel node has only `switch`/`power`/`dsi`;
the vendor DTS has none either), so this difference is inert. Ruled out.

**Conclusion for §1: there is no vendor hack in the msm DSI enable path.** The only
V6.6-only logic that touches the panel present case is (a) the endpoint loop and
(b) `disp-enable-gpios` (unused). Everything else in the vendor tree is either
upstream 6.6.116 + stable backports or GPU code. So the hang is a *7.2-side*
behaviour change in generic DRM/msm, not a lost Quectel patch.

---

## 2. Enable sequence for a DSI encoder with a `drm_panel` next bridge

### 2.1 Who calls what (identical in both trees)

`msm_atomic_commit_tail()` -> `drm_atomic_helper_commit_modeset_enables()`:
V6.6 `msm_atomic.c:238`, `drm_atomic_helper.c:1489`;
O7.2 `msm_atomic.c:256`, `drm_atomic_helper.c:1760`.

7.2 split that helper into three calls but **kept the order**
(`drm_atomic_helper.c:1760-1766`):

```
1. drm_atomic_helper_commit_crtc_enable()               -> dpu_crtc atomic_enable
2. drm_atomic_helper_commit_encoder_bridge_pre_enable() -> bridge chain pre_enable
3. drm_atomic_helper_commit_encoder_bridge_enable()     -> encoder atomic_enable + bridge enable
```
V6.6 does the same inline: CRTC loop first, then
`drm_atomic_bridge_chain_pre_enable(bridge, old_state)` (`:1544`), encoder enable,
`drm_atomic_bridge_chain_enable(bridge, old_state)` (`:1555`).

### 2.2 Chain order: panel prepare runs *before* the DSI host powers on, in BOTH trees

Chain is built by `drm_bridge_attach()` appending to `encoder->bridge_chain`, so it
reads `[msm_dsi_bridge, panel_bridge]`.
`drm_atomic_bridge_chain_pre_enable()` walks it with `list_for_each_entry_reverse`
(V6.6 `drm_bridge.c:758-812`; O7.2 `drm_bridge.c:959-1015`, same algorithm, plus the
new `encoder->bridge_chain_mutex` at `:970`), i.e. it calls the **sink-side bridge
first**:

| step | bridge callback | what it does |
|---|---|---|
| pre_enable #1 | `panel_bridge_atomic_pre_enable` (V6.6 `bridge/panel.c:113-143`; O7.2 `:113-131`) | `drm_panel_prepare(panel)` — V6.6 `panel.c:131`, O7.2 `panel.c:129` |
| pre_enable #2 | `dsi_mgr_bridge_pre_enable` (V6.6 `dsi_manager.c:308-360`; O7.2 `:278-330`) | `dsi_mgr_bridge_power_on()` -> `dsi_mgr_phy_enable()` + `msm_dsi_host_power_on()` + `msm_dsi_host_enable()` |
| encoder | `dpu_encoder_virt_atomic_enable` | `dpu_encoder_phys_vid_enable` -> `setup_timing_engine` (INTF timing programmed) |
| enable | `panel_bridge_atomic_enable` | `drm_panel_enable(panel)` — V6.6 `panel.c:151`, O7.2 `panel.c:148` |

`pre_enable_prev_first` would have flipped steps 1 and 2 (that is exactly what the
flag is for, `panel.c:302`/`:422` in V6.6 and `panel.c:302` in O7.2 carry
`bridge->pre_enable_prev_first = panel->prepare_prev_first`). **The panel driver in
both trees leaves `prepare_prev_first` = 0**, so panel prepare first, DSI host second
— *no difference between the trees*, but it does mean the very first thing the
commit does is call into `drm_panel_prepare()`, i.e. before any DSI register is
touched. That is worth remembering for §6.

### 2.3 `panel.c` diff (V6.6 vs O7.2) — mechanical only

`diff -u` of the two `drivers/gpu/drm/bridge/panel.c`:

* `panel_bridge_attach()` gained an explicit `struct drm_encoder *encoder` parameter
  (O7.2 `:61-63`) and lost the `if (!bridge->encoder) return -ENODEV` check; both
  still `return 0` on `DRM_BRIDGE_ATTACH_NO_CONNECTOR` (V6.6 `:65`, O7.2 `:69`).
  -> **the connector is never created by the panel bridge in either tree**, the
  `drm_bridge_connector` in msm is what provides it (see §4).
* `atomic_pre_enable/enable/disable/post_disable` signatures changed from
  `struct drm_bridge_state *` to `struct drm_atomic_commit *` (API change only); the
  `self_refresh_active` early-return and the `drm_panel_*()` call are unchanged.
* `drm_panel_bridge_add_typed()`: `devm_kzalloc` -> `devm_drm_bridge_alloc`, and
  `pre_enable_prev_first` moved from the two devm wrappers into the common helper
  (O7.2 `:302`). Same net effect.

No behavioural difference on this path.

### 2.4 `dsi_host.c` enable functions: same code, same order

`msm_dsi_host_power_on()` V6.6 `dsi_host.c:2355-2421` vs O7.2 `:2479-2541`
— byte-identical except V6.6's `disp_en_gpio` (`:2404`). Sequence:
`regulator_bulk_enable` -> `pm_runtime_get_sync` -> `link_clk_set_rate/enable` ->
`pinctrl_pm_select_default_state` -> `dsi_timing_setup` -> `dsi_sw_reset` ->
`dsi_ctrl_enable`.

`msm_dsi_host_enable()` V6.6 `:2304` vs O7.2 `:2428` — identical
(`dsi_op_mode_config(..., video, true)`, `enabled = true`).

`dsi_ctrl_enable()` V6.6 `:731-843` vs O7.2 `:805-925` — identical writes, plus 7.2
adds `DSI_VID_CFG0_DATABUS_WIDEN` / `..._MDP_CTRL2_DATABUS_WIDEN` under
`msm_dsi_host_is_wide_bus_enabled()` (O7.2 `:796-802` = `msm_host->dsc && DSI >= 6G
v2.5`). `dsc == NULL` for this panel -> both bits stay 0 -> **inert**.

All PHY/PLL waits are bounded in both trees (`readl_poll_timeout_atomic` at V6.6
`phy/dsi_phy_7nm.c:345, 906` and O7.2 `:385, 1002`), and `dsi_wait4video_done()`
has its own timeout (V6.6 `:1086`, O7.2 `:1196`). Their "…lock failed" messages do
not appear in the hang captures.

### 2.5 The one *real* 7.2 behaviour change in this sequence

`dsi_mgr_bridge_pre_enable()` / `post_disable()` lost the guard

```c
V6.6 dsi_manager.c:316-317 and :377-378
	if (!msm_dsi_device_connected(msm_dsi))
		return;
```

7.2 (O7.2 `dsi_manager.c:278-286`, `:334-342`) has no such check, so the host is
powered on unconditionally. With the panel attached the guard was true anyway ->
**inert for this bug.**

---

## 3. `mode_flags`, lanes, `data-lanes = <0 1 2 3>`

### 3.1 attach-time validation (identical)

V6.6 `dsi_host.c:1616-1645` vs O7.2 `:1708-1745`:

```c
	if (dsi->lanes > msm_host->num_data_lanes)
		return -EINVAL;
	msm_host->channel = dsi->channel;
	msm_host->lanes  = dsi->lanes;      /* 2, from the panel driver */
	msm_host->format = dsi->format;     /* RGB888 */
	msm_host->mode_flags = dsi->mode_flags;
```
7.2 only adds the `MIPI_DSI_FMT_RGB101010` sanity check (`:1730-1743`) — inert for
RGB888.

### 3.2 lane map from DT (identical)

`dsi_host_parse_lane_data()` V6.6 `:1697-1760` == O7.2 `:1804-1867` (byte-identical,
including `supported_data_lane_swaps[]` and the `dlane_swap` translation). Both use
`drm_of_get_data_lanes_count(ep, 1, 4)` and both parse the endpoint returned by
`of_graph_get_endpoint_by_regs(np, 1, -1)` (V6.6 `:1809`, O7.2 `:1930`).

`data-lanes = <0 1 2 3>` sets `num_data_lanes = 4`, `dlane_swap = 0`; `dsi->lanes = 2`
is `<` 4 so attach is accepted, and `dsi_ctrl_enable()` programs
`(DSI_CTRL_LANE0 << 2) - DSI_CTRL_LANE0` (V6.6 `:806-808`, O7.2 `:884-886`) — same
value. The 4-lane DT property is therefore inert in *both* kernels (as the earlier
analysis said), it is only misleading. **No difference.**

`drm_of_get_lane_mapping()` (added to V6.6 by `a37f2711d2`, `drm_of.c:498-552`) is
not called by msm DSI in either tree.

### 3.3 clock derivation (identical)

`dsi_get_pclk_rate()` V6.6 `:560` / O7.2 `:616`, `dsi_calc_pclk()` V6.6 `:605` /
O7.2 `:661`, `dsi_byte_clk_get_rate()` — same formulas; `pclk 83333 kHz`,
bpp 24, lanes 2 -> same byte clk in both. msm judges the byte clock against the OPP
table in `dsi_mgr_bridge_mode_valid()` (V6.6 `:445-470`, O7.2 `:405-434`) — identical.

### 3.4 `MIPI_DSI_CLOCK_NON_CONTINUOUS`

`dsi_ctrl_enable()` skips the `DSI_LANE_CTRL_CLKLN_HS_FORCE_REQUEST` /
`msm_dsi_phy_set_continuous_clock()` branch when the flag is set (V6.6 `:820-830`,
O7.2 `:894-904`). Our panel sets `VIDEO | VIDEO_HSE | CLOCK_NON_CONTINUOUS`
(`panel-waveshare-dsi.c:234-235`), so that branch is skipped in both. Also, neither
tree's `dsi_phy_7nm_7280_cfgs` has a `.set_continuous_clock` op
(V6.6 `phy/dsi_phy_7nm.c:1246-1265`, O7.2 `:1298-1317`) — same.

**§3 conclusion: nothing about mode_flags / lanes / lane map differs.**

---

## 4. The endpoint loop, `devm_drm_of_get_bridge`, `drm_bridge_connector`

This is where our port and the vendor tree diverge structurally, because upstream
7.2 refactored the whole thing.

| | V6.6 (works) | O7.2 (hangs) |
|---|---|---|
| where the next bridge is discovered | `msm_dsi_manager_ext_bridge_init()` called from `msm_dsi_host_modeset_init()` (V6.6 `dsi.c:248-261`, function at `dsi_manager.c:516`) at **modeset-init** time | `dsi_bind()` at **component-bind** time, `dsi.c:121-148`, patched by `boards/quectel-pi-h1/kernel/patches/0001-dsi-bind-allow-missing-ext-bridge.patch` |
| `devm_drm_of_get_bridge()` implementation | `include/drm/drm_of.h` inline, wraps `drm_of_find_panel_or_bridge()` and `devm_drm_panel_bridge_add()` | moved to `drivers/gpu/drm/bridge/panel.c:505-523`, same semantics (panel -> `devm_drm_panel_bridge_add`), 7.2 additionally grew `of_drm_get_bridge_by_endpoint()` for bridge-only lookups |
| attach | **two** `drm_bridge_attach()` calls: int bridge with `flags=0` (`dsi_manager.c:487-489`), then ext bridge with `NO_CONNECTOR`, `-EINVAL` -> retry `flags=0` (`:545-552`) | **one** call; `dsi_mgr_bridge_attach()` forwards `flags` to `msm_dsi->next_bridge` (O7.2 `dsi_manager.c:436-444`), invoked from `drm_bridge_attach(encoder, dsi_bridge, NULL, NO_CONNECTOR)` in `msm_dsi_manager_connector_init()` (O7.2 `dsi_manager.c:456-489`, attach at `:477`) |
| connector | `drm_bridge_connector_init()` when the ext bridge accepted `NO_CONNECTOR` (`:555`), else the bridge's own connector | always `drm_bridge_connector_init()` (`dsi_manager.c:482` -> `dsi.c:266-271`) |
| `msm_dsi->external_bridge` | used by `msm_dsi_manager_set_split_display()` | removed; `msm_dsi->next_bridge` only (`dsi.h:42`) |

For the **panel** case the observable outcome is the same in both trees: the panel
bridge accepts `NO_CONNECTOR` (V6.6 `bridge/panel.c:65-66`, O7.2 `:69-70`), so a
`drm_bridge_connector` is created regardless, and the chain ends
`dpu_encoder -> msm_dsi_bridge -> panel_bridge`. The `-EINVAL -> flags=0` fallback
only matters for bridges that reject `NO_CONNECTOR` (lt9611), and in 7.2 that case
would fail *loudly* (`failed to create dsi connector`), which the hang logs do not
show.

Also relevant: 7.2's `drm_bridge_attach()` and the chain walk are additionally
protected by `encoder->bridge_chain_mutex` (O7.2 `drm_bridge.c:970, 1013, 1335`) — a
lock V6.6 does not have at all. See §6 cause 1 for why this matters.

**§4 conclusion: no difference that can be blamed for the hang** (the panel bridge
is found, attached and in the chain in both trees — `[drm] Initialized msm` printing
proves it).

---

## 5. The panel driver: what the 7.2 port of `drm_panel_init()` lost

### 5.1 The driver is otherwise vendor-identical

`diff -u V6.6/panel/panel-waveshare-dsi.c boards/quectel-pi-h1/kernel/drivers/
panel-waveshare/panel-waveshare-dsi.c` shows only:

* `EXPORT_SYMBOL` -> `EXPORT_SYMBOL_GPL` for `lcd_info`, plus `lcd_info.detected = 1`
  now set in probe (§ earlier analysis).
* `ws_panel_no_panel()` error-exit helper, `ws_panel_dt_available()` /
  `ws_panel_init()` module-init.
* **the `drm_panel_init()` replacement** (below).
* comments / whitespace (`usleep`/`udelay`, I2C register map, mode tables,
  `prepare`/`enable`, `mode_flags`, `lanes = 2` all unchanged).

Probe ordering of `dsi->mode_flags`/`format`/`lanes` is the same in both: V6.6
`drm_panel_add()` at `:649` then `mode_flags/format/lanes` at `:651-653` then
`devm_mipi_dsi_attach()` at `:655`; ours `drm_panel_add()` at `:664`, the three
assignments at `:666-668`, `devm_mipi_dsi_attach()` at `:670`. Harmless in both,
because nothing reads `dsi->*` between `drm_panel_add()` and attach — `dsi_host_attach()`
is what copies them (O7.2 `dsi_host.c:1720-1723` / V6.6 `:1627-1630`). So the
"assign after add, before attach" pattern is **vendor behaviour, not our bug.**

### 5.2 The one thing that IS different, and it is a real defect

V6.6 `panel-waveshare-dsi.c:631-632`:

```c
	drm_panel_init(&ts->base, dev, &ws_panel_funcs, DRM_MODE_CONNECTOR_DSI);
```

Ours (`:644-647`), because 7.2 made `drm_panel_init()` **static**
(O7.2 `drivers/gpu/drm/drm_panel.c:59-72`, no `EXPORT_SYMBOL`):

```c
	ts->base.funcs = &ws_panel_funcs;
	ts->base.dev = dev;
	ts->base.connector_type = DRM_MODE_CONNECTOR_DSI;
```

`drm_panel_init()` does four more things (O7.2 `drm_panel.c:66-70`):

```c
	INIT_LIST_HEAD(&panel->list);
	INIT_LIST_HEAD(&panel->followers);      /* :67 */
	mutex_init(&panel->follower_lock);      /* :68 */
```
plus the `connector_type == Unknown` warning. `ts` comes from `devm_kzalloc()`
(`:537`), so `list`, `followers` and `follower_lock` are **all zero**, not
"initialised to empty".

Consequences in 7.2 (the follower API exists in 6.6 too — V6.6 `drm_panel.c:64-65,
111-142` — but the vendor driver initialises it, so 6.6 is safe):

`drm_panel_prepare()` (O7.2 `drm_panel.c:138-173`):

```
151	mutex_lock(&panel->follower_lock);      /* zeroed mutex: ok without DEBUG_MUTEXES */
160	list_for_each_entry(follower, &panel->followers, list) {
161		if (!follower->funcs->panel_prepared)
```
`struct drm_panel_follower` is `{ funcs; list; panel; }`
(O7.2 `include/drm/drm_panel.h:179-193`), so with `followers.next == NULL`
`list_first_entry()` yields `NULL - 8` and line 161 dereferences
`0xfffffffffffffff8`. `CONFIG_DEBUG_MUTEXES`, `PROVE_LOCKING`, `DEBUG_LOCK_ALLOC`,
`DEBUG_LIST` are all **not set** (`out/quectel-pi-h1/kernel/obj/.config:9873-9896`),
so nothing warns before the fault.

The same loop repeats in `drm_panel_enable()` (O7.2 `drm_panel.c:253, 267`),
`disable()` (`:312, 314`) and `unprepare()` (`:206, 208`) — four fault sites, the
first two on exactly the fbdev-modeset path.

Why this matches the observed trace, and why nothing was printed:

* it fires in `panel_bridge_atomic_pre_enable()` -> `drm_panel_prepare()`, i.e. the
  **first** step of the first commit, ~150 ms after `[drm] Initialized msm` when the
  fbdev client runs — before *any* DSI register is touched, which is why none of the
  bounded DSI waits (`DSI PLL lock failed`, `dsi_wait4video_done timeout`) appear.
* in 7.2 the fault happens **inside** `drm_atomic_bridge_chain_pre_enable()` while
  `encoder->bridge_chain_mutex` is held (O7.2 `drm_bridge.c:970`). The oopsing
  context dies with that mutex held; every later bridge-chain/attach operation on
  that encoder blocks forever, which is the "no further output at all, not even
  userspace" shape of the failure.
* why no oops text: **unverified** — most likely the oops print itself is stuck on
  the console (the last thing printed was a `drm`/`msm_fbdev` message from the same
  commit), but this needs a boot with `keep_bootcon` to confirm, and
  `CONFIG_SOFTLOCKUP_DETECTOR` / `WQ_WATCHDOG` / `DETECT_HUNG_TASK` are off so a
  stuck thread can never report itself (see the earlier analysis, §5c).

Cheapest way to falsify this without a rebuild: none — it is a two-line source
defect; the discriminating experiment is the fix (see §6).

---

## 6. Top 3 concrete code-level causes, ranked, each with the cheapest check

### Cause 1 (primary) — `struct drm_panel` never initialised by our 7.2 port

`boards/quectel-pi-h1/kernel/drivers/panel-waveshare/panel-waveshare-dsi.c:644-647`
replaced `drm_panel_init()` with three assignments, dropping
`INIT_LIST_HEAD(&panel->followers)` + `mutex_init(&panel->follower_lock)` (O7.2
`drm_panel.c:67-68`). First `drm_panel_prepare()` (O7.2 `drm_panel.c:151-161`,
reached via `bridge/panel.c:129` from `panel_bridge_atomic_pre_enable()`, O7.2
`:113`) walks that zeroed list and dereferences `0xfffffffffffffff8`; the fault
happens while holding `encoder->bridge_chain_mutex` (O7.2 `drm_bridge.c:970`), so the
encoder chain stays locked and the system goes quiet. Vendor 6.6 calls the real
`drm_panel_init()` (`:631`) and is immune.

Fix (2 lines, plus the `container`/`refcount` question): either add
`INIT_LIST_HEAD(&ts->base.list); INIT_LIST_HEAD(&ts->base.followers);
mutex_init(&ts->base.follower_lock);` before `drm_panel_add()`, or allocate with
`devm_drm_panel_alloc()` (O7.2 `drm_panel.c:425-455`) which does all of it and also
sets `container`/`refcount` — the latter is what all 129 in-tree 7.2 panel drivers
use.

Cheapest verification: the defect is deterministic and static, so the check is the
fix itself. Delivery cost: the panel driver is a module
(`panel_waveshare_dsi.ko`), so the rebuild is 45 s per
`skills/kernel-driver-debug`, **but** adb is unusable while the panel is attached, so
the experiment still needs a deb + rootfs + UKI + flash (~1 h). Predicted result:
boot proceeds past the modeset (panel either lights up or the next failure is a
*printed* DSI/DPU error).

### Cause 2 — 7.2 `msm_dsi_manager_connector_init()` attaches the whole chain with `NO_CONNECTOR` and has no fallback; the connector is always `drm_bridge_connector`

O7.2 `dsi_manager.c:436-444, 477-489`. V6.6 could fall back to `flags = 0` and let
the next bridge own the connector (`dsi_manager.c:545-560`). For a `drm_panel` this
is a no-op (the panel bridge accepts `NO_CONNECTOR` in both trees, so both end up
with `drm_bridge_connector`), so it does **not** explain today's hang — but it is the
reason a `next_bridge == NULL` (e.g. our patch's `-EPROBE_DEFER`-swallowing
`ext_bridge = NULL` at `dsi.c:143-145`) now yields `-EINVAL` from
`drm_bridge_attach()` instead of a usable bridge, i.e. the next failure mode in line.
Cheapest check: `grep`-level — it only becomes live if cause 1's fix makes
`dsi_bind` return `-EPROBE_DEFER`; watch for `failed to attach bridge` /
`failed to create dsi connector: -22` in the next boot.

### Cause 3 — `pre_enable_prev_first` is 0 in our panel, so DSI host power-on happens *after* `drm_panel_prepare()`

O7.2 `drm_bridge.c:959-1015` + `bridge/panel.c:129, 302`; V6.6 identical
(`drm_bridge.c:758-812`, `panel.c:131`). Since `drm_panel_prepare()` is the *first*
thing the commit does, any fault inside it (cause 1) or any future panel `prepare`
that talks DSI is executed with the link still off — the opposite of what
`dsi_mgr_bridge_power_on()` (V6.6 `dsi_manager.c:273-276`, O7.2 `:243-246`) promises. Not the root cause today (vendor has
the same ordering and works because its `prepare` never touches DSI), but it is a
latent trap and the reason the hang lands *before* all instrumented DSI waits.
Cheapest check: set `ts->base.prepare_prev_first = true` in the same edit as cause 1
and compare — if the boot now fails *later*, with a printed DSI/PLL error, that also
proves cause 1; costs nothing extra.

### Explicitly ruled out (so they are not re-investigated)

| candidate | why not |
|---|---|
| lost Quectel patch in the DSI enable path | §1: the only vendor-only logic is the endpoint loop (ported) and `disp-enable-gpios` (not in our DT) |
| `data-lanes = <0 1 2 3>` vs `lanes = 2` | §3.2: identical parse/lane-map in both, inert |
| `mode_flags` / `CLOCK_NON_CONTINUOUS` / byte clock | §3.3-3.4: identical formulas and branches |
| `mdss` register-bus ICC vote (`cpu-cfg`) | §1.4: 7.2 upstream has it, same 74000 B/s for `qcom,sc7280-mdss` |
| DSI PHY 7nm config / PLL inverters / `set_continuous_clock` | §2.4, §3.4: same cfg struct, same quirk `V4_1`, no `set_continuous_clock` op in either |
| `msm_dsi_device_connected()` guard removal | §2.5: true anyway with the panel attached |
| `msm_fbdev` logo `.owner` change (V6.6-only) | §1.2: only affects logo drawing |

---

## 7. Not verified / out of scope

* No build, no board, no serial, no adb. Nothing here was executed on hardware.
* **Unverified: whether the oops text is actually produced but the console is
  wedged.** Cause 1 predicts a fault at `0xfffffffffffffff8`; the captures show no
  oops. The only way to settle it is the debug boot already specified in
  `panel-hang-analysis.md` §5b (`initcall_debug ignore_loglevel keep_bootcon`) or a
  kernel with lockup/hung-task/watchdog detectors enabled.
* **Unverified: that cause 1 is the hang** (as opposed to a second, independent
  defect that fires in the same window). It is, however, the only *provable* defect
  found on the code path that runs in exactly the silent window, and it is a
  difference that exists only in our tree.
* The DPU-side code (`dpu_encoder_phys_vid.c`, `dpu_crtc.c`) differs a lot between
  6.6 and 7.2 but was only checked for unbounded waits: `_dpu_crtc_wait_for_frame_done()`
  uses `wait_for_completion_timeout` in both (V6.6 `dpu_crtc.c:933-944`,
  O7.2 `:1018-1029`), and `dpu_encoder_phys_vid_enable()` /
  `dpu_encoder_phys_vid_setup_timing_engine()` are functionally identical
  (O7.2 adds `intf_cfg.intf_master` for split DSI and a per-phys `cached_mode` copy).
  Not a targeted audit.
* Timing tables (the porch swap found in the earlier analysis) are unchanged by this
  comparison: they are wrong in both trees relative to the vendor mdss panel DT, and
  are a picture-quality bug, not the hang.
