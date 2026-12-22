HDMI audio proxy PoC - isolated KUnit execution (2026-12-21)

Scope of this run
-----------------
Executed the actual unmodified PoC driver implementation as a KUnit test in a
real Linux kernel runtime (UML), built from an isolated copy of the pinned
kernel source tree. This is kernel-runtime evidence for the no-provider PoC
logic, not board/hardware validation.

What ran and what is real
-------------------------
- Real kernel, real driver core, real platform bus, real ASoC component core,
  and real sound/soc/codecs/hdmi-codec.c from the pinned source copy.
- The new test file includes the actual hdmi-audio-proxy.c source directly
  (byte-identical copy verified by sha256.txt); the PoC driver source was not
  modified.
- The built-in driver is registered through its normal module_platform_driver
  initcall. Tests create/remove real platform devices and the real hdmi-codec
  child device, and call the real ASoC component probe/remove callbacks.
- Test-only seam: the test file wraps platform_device_register_data with a
  deterministic -ENOMEM injection wrapper used only by the probe-failure test.
  The wrapper delegates to the real platform_device_register_resndata normally.
  It is a call-level failure injection, not a different driver implementation.
- Direct static-call cases invoke the driver's ops table to verify the exact
  return values/callback behavior without requiring a sound card or provider.

Test cases and results (pass 5, fail 0, skip 0)
-----------------------------------------------
1. hdmi_audio_proxy_no_provider_ops_test
   - ops table audio_startup returns -ENODEV.
   - ops table prepare returns -ENODEV.
   - ops table get_eld returns -ENODEV and leaves the ELD buffer untouched.
   - audio_shutdown is present and harmless with NULL arguments.
2. hdmi_audio_proxy_hook_plugged_cb_test
   - hook_plugged_cb with a valid callback/codec_dev calls fn(codec_dev, false)
     once, reporting unplugged/false.
   - hook_plugged_cb with NULL callback and/or NULL codec_dev returns 0 safely
     without calling the callback (unbind NULL-callback contract).
3. hdmi_audio_proxy_remove_null_state_test
   - remove returns safely when drvdata is NULL.
   - remove returns safely when state exists but codec pointer is NULL.
4. hdmi_audio_proxy_platform_lifecycle_test
   - platform device binds to the real driver; probe creates one hdmi-codec
     child with parent set to the stable platform device.
   - Child platform device binds to the real hdmi-codec driver; real ASoC
     component is found and its probe/remove callbacks run:
     hdmi-codec probe invokes the proxy hook -> plugged_cb(false) path;
     hdmi-codec remove invokes the proxy hook with NULL callback/dev.
   - Unbind removes the child; re-bind re-creates it; a second unbind removes
     it again; all cleanup paths complete without warning/oops.
5. hdmi_audio_proxy_probe_child_failure_test
   - Child registration is injected to fail with -ENOMEM; probe returns
     -ENOMEM (driver core logs error -12), no child remains, no drvdata is
     stored, and driver is unbound.
   - Retry with injection cleared binds successfully and creates one child;
     unbind cleans it up.

Isolation and repository hygiene
--------------------------------
- Isolated tree: /tmp/hdmi-audio-proxy-kunit/src (copy of
  out/quectel-pi-h1/kernel/src); build directory
  /tmp/hdmi-audio-proxy-kunit/build.
- Only isolated-tree changes: add Kconfig symbol
  HDMI_AUDIO_PROXY_KUNIT_TEST and Makefile entry, copy the two new board
  files into sound/soc/codecs/. Diffs: isolated-tree-Kconfig.diff and
  isolated-tree-Makefile.diff.
- Existing SDK files were not edited. Only the new test source under
  boards/quectel-pi-h1/kernel/drivers/hdmi-audio-proxy/ and new files under
  this log directory were added/changed.
- out/ was read-only for the copy. Its key file md5/mtime values remain the
  values recorded by the first PoC run (see out-md5-after.txt, out-mtime.txt;
  original out/README prior values match exactly).
- No board build, module install, flash, reboot, service reload, network pull,
  patch directory, DTS, board.env, or existing driver source change was made.

Exact commands (run from the SDK root unless noted)
---------------------------------------------------
mkdir -p /tmp/hdmi-audio-proxy-kunit
cp -a out/quectel-pi-h1/kernel/src /tmp/hdmi-audio-proxy-kunit/src
cp boards/quectel-pi-h1/kernel/drivers/hdmi-audio-proxy/hdmi-audio-proxy.c \
   boards/quectel-pi-h1/kernel/drivers/hdmi-audio-proxy/hdmi-audio-proxy-test.c \
   /tmp/hdmi-audio-proxy-kunit/src/sound/soc/codecs/
# In the /tmp isolated tree only: apply isolated-tree-*.diff and create
# .kunitconfig with the contents of kunitconfig.txt.
cd /tmp/hdmi-audio-proxy-kunit/src
./tools/testing/kunit/kunit.py config --kunitconfig=.kunitconfig --build_dir=/tmp/hdmi-audio-proxy-kunit/build
./tools/testing/kunit/kunit.py build --kunitconfig=.kunitconfig --build_dir=/tmp/hdmi-audio-proxy-kunit/build --jobs=32
./tools/testing/kunit/kunit.py run --kunitconfig=.kunitconfig --build_dir=/tmp/hdmi-audio-proxy-kunit/build --jobs=32 --raw_output=all --timeout=120 'hdmi-audio-proxy*'

Raw evidence files
------------------
- config.log: KUnit configuration run.
- build.log: initial isolated UML kernel build.
- run.log: final raw KUnit run output (UML boot, KTAP result, pass:5 fail:0).
- kunitconfig.txt: exact .kunitconfig used.
- isolated-tree-Kconfig.diff, isolated-tree-Makefile.diff: isolated changes.
- sha256.txt: source/test hashes in repo and isolated copies.
- kernel-config-relevant.txt: relevant enabled UML config options.
- git-status-after.txt: unchanged dirty-status snapshot (only new board test
  file inside the already-untracked driver directory).
- out-md5-after.txt, out-mtime.txt: untouched out/ evidence.

Unverified / limits
-------------------
- Not run on the board, not an arm64 module load, not a DTB/OF-node test, and
  not a sound-card bind test. No ACP probe, PCM open, PipeWire/GNOME, UCM,
  Dummy Output, HPD hardware, ELD, or provider behavior was exercised.
- The component probe/remove callbacks were invoked directly on the real
  registered component; a full ASoC card bind/unbind was not constructed.
- This result must not be represented as hardware/runtime success; it only
  verifies the PoC's isolated no-provider logic and kernel API interactions.

Rollback
--------
rm -rf /tmp/hdmi-audio-proxy-kunit
rm -f boards/quectel-pi-h1/kernel/drivers/hdmi-audio-proxy/hdmi-audio-proxy-test.c
rm -rf log/2026-12-21-dp-hdmi-audio/proxy-poc/kunit
