HDMI audio stable endpoint — first PoC (compile-only, 2026-12-21)

Contract: log/2026-12-21-dp-hdmi-audio/PROXY-POC-PLAN.md
Scope: no existing file, DTS, normal patch directory, board.env, rootfs,
local repo, version, out tree, or other project was modified. No SDK build,
module install, flash, reboot, or service change was performed.

New files
---------
Source (board-owned):
  boards/quectel-pi-h1/kernel/drivers/hdmi-audio-proxy/hdmi-audio-proxy.c
  boards/quectel-pi-h1/kernel/drivers/hdmi-audio-proxy/Makefile
Evidence (new experiment directory):
  log/2026-12-21-dp-hdmi-audio/proxy-poc/README.txt (this file)
  log/2026-12-21-dp-hdmi-audio/proxy-poc/build.out
  log/2026-12-21-dp-hdmi-audio/proxy-poc/modinfo.txt
  log/2026-12-21-dp-hdmi-audio/proxy-poc/undefined-symbols.txt
  log/2026-12-21-dp-hdmi-audio/proxy-poc/defined-symbols.txt
  log/2026-12-21-dp-hdmi-audio/proxy-poc/objdump-ops.txt
  log/2026-12-21-dp-hdmi-audio/proxy-poc/sha256.txt
  log/2026-12-21-dp-hdmi-audio/proxy-poc/git-status-after.txt

No standalone experimental patch was created. The PoC is built as a
standalone external module with its own Makefile, so no kernel Kconfig or
Makefile edit was needed for this compile-only test.

What was checked in the pinned 7.2 source before coding
-------------------------------------------------------
1. include/sound/hdmi-codec.h:
   - ops signatures are audio_startup(dev, data),
     audio_shutdown(dev, data), prepare(dev, data, fmt, params),
     get_eld(dev, data, buf, len),
     hook_plugged_cb(dev, data, fn, codec_dev).
   - pdata requires ops, at least one DAI (i2s or spdif), and mandatory
     audio_shutdown plus hw_params or prepare.
2. sound/soc/codecs/hdmi-codec.c:
   - hdmi_codec_probe validates hcd, dai_count >= 1, ops presence, and
     either hw_params or prepare; devm_snd_soc_register_component() owns
     component registration.
   - hdmi_codec_startup() applies the hcd lock, checks busy, calls
     audio_startup first, then get_eld on playback if present; an error from
     audio_startup returns without setting busy.
   - hdmi_codec_prepare() fills params then calls ops->prepare.
   - hdmi_codec_shutdown() always calls audio_shutdown, then clears busy.
   - hdmi_probe() calls hook_plugged_cb(component->dev->parent, data, cb,
     component->dev); hdmi_remove() calls hook_plugged_cb(..., NULL, NULL).
   - plugged_cb() uses dev_get_drvdata(codec_dev) (the hdmi-codec child),
     jack report is safe with hcp->jack == NULL, and false clears the ELD.
3. soc-core.c:
   - soc_component_to_node() uses component->dev->of_node, then
     component->dev->parent->of_node. A child platform device created with
     parent = the stable OF platform device has no own OF node, so ASoC
     component matching resolves through the stable parent OF node.
   - devm_snd_soc_register_component() releases through
     snd_soc_unregister_component_by_driver(), which unbinds the card and
     calls the component remove path if bound.

PoC endpoint design
-------------------
- Platform driver compatible: "quectel,pi-h1-hdmi-audio-proxy"
  Platform driver name: "quectel-hdmi-audio-proxy"
  (defined only in the board-owned driver; no shared script edits).
- Probe allocates per-device state with devm_kzalloc(), stores it on
  platform_set_drvdata(), and registers one hdmi-codec child using
  platform_device_register_data(&pdev->dev, HDMI_CODEC_DRV_NAME,
  PLATFORM_DEVID_AUTO, &pdata, sizeof(pdata)). Child parent is the stable
  platform device, giving component identity via the parent OF node.
- No provider registry, no global state, no fake ELD/EDID/connected state.
- No IRQ or work is requested because this stage has no hardware/provider;
  no asynchronous callback or work lifetime can outlive the device.
- Ops:
  * audio_startup returns -ENODEV (no provider).
  * prepare returns -ENODEV (no provider).
  * get_eld returns -ENODEV without touching the buffer (no fake ELD).
  * audio_shutdown is a harmless empty function.
  * hook_plugged_cb is non-storing: if fn and codec_dev are valid it calls
    fn(codec_dev, false), otherwise returns 0. hdmi_remove's NULL callback
    invocation is safe, and no callback pointer is retained across unbind.
- pdata uses i2s = 1 and max_i2s_channels = 2 only because hdmi-codec
  requires a non-zero DAI/channels_max to register; all stream paths fail
  with -ENODEV, so this does not claim a sink or provider capability.
- Remove unregisters the hdmi-codec child synchronously and clears the
  pointer. Registration failure returns PTR_ERR before storing any child.
  devm owns the per-device state so probe failure frees it automatically.

Isolated compile-only test
--------------------------
The original out tree was not used as a writable build tree. A fresh
directory /tmp/hdmi-audio-proxy-poc.LSXIp1 was created; the pinned source
(out/quectel-pi-h1/kernel/src) and configured object tree
(out/quectel-pi-h1/kernel/obj) were copied into it. Inside the existing
qcs6490-kmod:4 container (aarch64 gcc 14.2.0, matching the kernel build
toolchain), the copies were mounted at the original absolute paths so all
generated Makefile paths resolved to the copies; the host original out tree
was not mounted into that container. Only the module copy directory was
writable for output. The module source copy came from the new board-owned
files.

Exact command form:
  docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp \
    -e LV="-qcom-next-20260826" \
    -v "$POC/src:$SDK/out/quectel-pi-h1/kernel/src:ro" \
    -v "$POC/obj:$SDK/out/quectel-pi-h1/kernel/obj" \
    -v "$POC/mod:/tmp/hdmi-audio-proxy-mod" \
    -w /tmp/hdmi-audio-proxy-mod qcs6490-kmod:4 \
    bash -c 'make -C "$SDK/out/quectel-pi-h1/kernel/obj" \
      M=/tmp/hdmi-audio-proxy-mod ARCH=arm64 \
      CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION="$LV" V=1 modules'

Raw result: BUILD_RC=0. No compiler warnings or errors.
Output artifact in /tmp copy: hdmi-audio-proxy.ko (457816 bytes).

modinfo output (modinfo.txt):
  license:        GPL
  description:    Stable no-provider HDMI audio endpoint PoC
  alias:          of:N*T*Cquectel,pi-h1-hdmi-audio-proxyC*
  alias:          of:N*T*Cquectel,pi-h1-hdmi-audio-proxy
  depends:
  name:           hdmi_audio_proxy
  vermagic:       7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64

Vermagic matches the pinned kernelrelease.txt exactly:
  7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64

Undefined symbols (undefined-symbols.txt): only
  devm_kmalloc, memset, platform_device_register_full,
  platform_device_unregister, __platform_driver_register,
  platform_driver_unregister, __stack_chk_fail.
There is no symbol dependency on snd_soc_hdmi_codec; the child is created
by name string as the kernel hdmi-codec platform driver expects.

Disassembly checks (objdump-ops.txt):
  - hdmi_audio_proxy_audio_startup, prepare, get_eld: return -19
    (mov w0, #0xffffffed = -ENODEV).
  - hdmi_audio_proxy_audio_shutdown: return only.
  - hdmi_audio_proxy_hook_plugged_cb: if either fn or codec_dev is NULL,
    returns 0 without a call; otherwise calls fn(codec_dev, false)
    (w1 = 0) and returns 0.
  - hdmi_audio_proxy_remove: null-checks state and child pointer before
    platform_device_unregister(), then stores NULL.
  - hdmi_audio_proxy_probe: devm_kmalloc state, registers child, returns
    -ENOMEM on allocation failure and PTR_ERR on child registration error.

Worktree/out isolation check:
- git status after the test shows the pre-existing dirty/untracked entries
  unchanged plus only the two new driver files and this log directory.
- Original out key files retained their original timestamps and md5 sums:
  out/quectel-pi-h1/kernel/obj/Makefile
    mtime 2026-12-16 14:43:29, md5 3adf064fcd95b80cc870e132545e956e
  out/quectel-pi-h1/kernel/obj/Module.symvers
    mtime 2026-12-21 10:05:39, md5 57bfd9368b91884b723cc5b80c30121b
  out/quectel-pi-h1/kernel/obj/.config
    mtime 2026-12-21 10:05:28, md5 bc6e48ad35d36e2ced89847cb56db5b9
  out/quectel-pi-h1/kernel/src/Makefile
    mtime 2026-12-16 14:29:52, md5 d91c0c38fb9dce0ce6b04fe48d5a1c23
- No normal patch directory, boards DTS, rootfs, board.env, versions or
  local repo files were touched.

Rollback
--------
Only new files were added, so rollback is deletion of the new files (no
git checkout/reset and no existing file restoration is needed):
  rm -rf boards/quectel-pi-h1/kernel/drivers/hdmi-audio-proxy
  rm -rf log/2026-12-21-dp-hdmi-audio/proxy-poc
If the /tmp build copy is still present:
  rm -rf /tmp/hdmi-audio-proxy-poc.LSXIp1 /tmp/hdmi-audio-proxy-poc-path

Unverified / residual risks
---------------------------
- Compile-only result. The module was not loaded on hardware; no DTS node
  was added and it is not wired into any image or sound card.
- The no-provider PCM open error contract (-ENODEV) and its effect on
  ACP/PipeWire/GNOME Dummy Output behavior are not measured. This is a
  separate integration/desktop policy gate per PROXY-POC-PLAN.md.
- No provider registration interface exists here; future UXC/UXD/panel
  provider attach/detach, HPD arbitration, ELD transfer, stream shutdown
  cleanup, and suspend/resume remain unverified and unimplemented.
- hook_plugged_cb reports false synchronously during component probe and
  stores nothing; this is safe for the current no-provider hdmi-codec path
  by source inspection, but is not a substitute for a reviewed provider
  callback lifetime design.
- max_i2s_channels=2 is a minimal hdmi-codec registration value, not a
  tested audio capability or a claim about any physical sink.
