Task #37 isolated UML KUnit stream detach/reconnect experiment (2026-12-21)

Scope, isolation, and non-claims
--------------------------------
This is an isolated experiment, not a production provider implementation and
not integrated with the HDMI audio proxy driver, board DTS, patch directory,
rootfs, build scripts, out/ tree, or any board. Only new files under
log/2026-12-21-dp-hdmi-audio/proxy-poc/stream-experiment/ and a fresh /tmp
kernel tree /tmp/stream-experiment-kunit were used. No existing repository
source, out/ artifact, DTS, patch, board.env, recipe, or hardware/flash state
was changed or accessed.

KUnit in UML with synthetic provider fixtures proves only the model's
generation/single-stream-owner locking, synchronous detach drain ordering,
mock quiesce-before-clear, tombstone shutdown routing, and the kernel
hdmi-codec/ASoC callback sequencing exercised below. It does NOT prove and
must not be cited for: arm64/board behavior, real LT9611UXC/UXD, DRM/HPD,
real EDID/ELD, audible audio/PCM data, Q6APM/DSP/ACP graph behavior, PipeWire,
UCM, GNOME visibility, real provider devm release, module unload, or forced
unbind safety. The ELD byte arrays are synthetic test fixtures, not real EDID
or EDID-derived data.

Implementation
--------------
stream-endpoint.h/.c:
- Independent endpoint model with EMPTY/ATTACHED/DRAINING state, a mutex,
  atomic in-flight count plus wait queue, monotonically increasing generation
  on every attach/detach, and single-stream owner token (owner provider +
  generation).
- audio_startup rejects non-attached or active-stream calls, records owner
  token, and calls provider startup as an in-flight op.
- get_eld/prepare are in-flight provider ops requiring attached provider and
  matching owner/generation; reject with -ENODEV without writing the buffer.
- audio_shutdown routes only while attached current provider == owner and
  current generation == owner generation. After detach the retained old owner
  token is a stale tombstone: old close clears it without calling any provider,
  including a newly attached provider.
- detach enters DRAINING, wakes waiters, waits with an explicit 2000 ms
  timeout for in-flight == 0, calls mock provider quiesce while the provider
  pointer and memory are still live, marks active old owner tombstoned, clears
  provider, returns EMPTY and bumps generation. Attach during DRAINING returns
  -EBUSY.
- stream_endpoint_destroy is cleanup-only after all users/card are gone.
- hdmi-codec ops wrapper uses pdata.data = endpoint, including a non-storing
  hook_plugged_cb(false) matching the prior PoC safety shape.

stream-experiment-kunit.c:
- Mock provider with fixed synthetic 32-byte test-fixture ELD A/B, magic and
  poisoned-magic detection, counters, completion barriers for a single blocked
  get_eld (entered/release/completed), completed-op recording, quiesce count
  and quiesce-while-op-active detection, and bounded 2000 ms barrier wait.
- Real pinned kernel hdmi-codec platform device and real ASoC snd_soc_card with
  a mock CPU DAI/component and kernel dummy platform DLC. CPU component open
  supplies explicit test snd_pcm_hardware so snd_pcm_hw_constraints_complete
  succeeds in UML (the dummy platform component alone left runtime hw zero).
- Playback PCM opens/closes use exported snd_pcm_open_substream() /
  snd_pcm_release_substream() with synthetic kernel file; this is not
  userspace /dev/snd and does not transfer PCM data/prepare/hw_params/trigger.
- Test 1 (endpoint_model_test): model-only checks for no provider -ENODEV,
  attach/startup, single-stream -EBUSY, fixture ELD A exact, normal shutdown,
  detach quiesce, stale-owner tombstone after attach B, canary preserved on
  rejected get_eld, fixture ELD B and B shutdown routing.
- Test 2 (hdmi_asoc_detach_reconnect_test): real hdmi-codec + ASoC card:
  provider A get_eld blocked on completion barrier during PCM open; detach
  thread enters DRAINING, attach B is rejected -EBUSY, new get_eld returns
  -ENODEV with canary unchanged, 100 ms negative observation shows detach not
  done, then barrier release drains get_eld, open succeeds, quiesce A occurs
  with zero active provider ops, detach completes and provider A is poisoned
  only after threads are joined. B attaches only after detach completes.
  Held old substream: second snd_pcm_open_substream returns -EAGAIN and direct
  snd_soc_dai_startup on hdmi-codec returns -EINVAL ("Only one simultaneous
  stream supported!"), confirming hdmi-codec busy. Old close invokes
  hdmi-codec shutdown but tombstone path calls neither A nor B shutdown.
  Retry opens a new stream on B with fixture ELD B, then B shutdown exactly
  once on close. CPU startup/shutdown counters are 2/2.
- Cleanup KUnit action releases all provider release completions first, then
  joins threads (kthread_stop_put with extra task ref), then releases any
  remaining substreams, unregisters the card/devices, destroys endpoint state,
  and only then lets KUnit free ctx. All test/endpoint waits use explicit
  timeouts. No barrier is left held; negative no-drain test never frees or
  poisons provider A before joining the blocked op thread, avoiding UAF.

Build and test results (KTAP authoritative, not kunit.py exit code)
------------------------------------------------------------------
- Isolated config: CONFIG_KUNIT=y, CONFIG_SOUND=y, CONFIG_SND=y,
  CONFIG_SND_SOC=y, CONFIG_SND_SOC_HDMI_CODEC=y,
  CONFIG_STREAM_EXPERIMENT_KUNIT_TEST=y (kernel-config-relevant.txt).
- Build RC=0, W=1 object build RC=0 with no warnings (build.log, w1-build.log).
- Canonical run: raw KTAP pass:2 fail:0 skip:0 total:2 (raw.log, ktap.txt).
  Expected log lines include the direct hdmi-codec busy startup -EINVAL.
- Negative control 1 (isolated diff negative-owner-match.diff: shutdown drops
  owner provider/generation match and routes to current provider):
  raw KTAP pass:0 fail:2 skip:0 total:2 (negative-owner-match-raw.log/.txt).
  Both tests catch B shutdown_calls == 1 instead of expected 0 for old close;
  no crash/UAF/hang and kunit.py still exited 0 (hence KTAP check is required).
- Negative control 2 (isolated diff negative-no-drain.diff: detach removes
  wait_event_timeout drain and timeout return):
  raw KTAP pass:1 fail:1 skip:0 total:2 (negative-no-drain-raw.log/.txt).
  Test 2 catches detach_done completing inside the 100 ms negative window
  (Expected wait_for_completion_timeout(...100) == 0, actual nonzero) while
  the get_eld op is still blocked; cleanup releases barrier, joins threads,
  and releases the old substream cleanly. No UAF/crash/hang occurred.
- Final canonical source/tree restored and rerun after both negative controls:
  raw.log/ktap.txt above are the final canonical result; source hashes match
  between repository files and isolated tree copies (sha256.txt).

Evidence files
--------------
stream-endpoint.h/.c, stream-experiment-kunit.c  experiment sources
kunitconfig.txt, kernel-config.txt, kernel-config-relevant.txt
config.log, build.log, w1-build.log
raw.log, ktap.txt                            final canonical full raw / KTAP
negative-owner-match.diff / -raw.log / -ktap.txt
negative-no-drain.diff / -raw.log / -ktap.txt
isolated-tree-Kconfig.diff, isolated-tree-Makefile.diff
sha256.txt                                   sources and unchanged kernel files
out-md5-after.txt, out-mtime-after.txt, git-status-after.txt
commands.txt                                 exact commands and sequence

Residual limits / safety note
-----------------------------
Endpoint detach timeout leaves DRAINING on timeout (-ETIMEDOUT); production
removal/forced-unbind/endpoint teardown while callbacks are stuck is not
solved or claimed here. The real pinned hdmi-codec startup rollback gap
(audio_startup success followed by get_eld/constraint failure without
audio_shutdown) remains unchanged and untested as a fix; these fixtures only
exercise successful startup/ELD and explicit detached tombstone close.
Hardware, ACP, GNOME and real provider devm safety remain unverified.
