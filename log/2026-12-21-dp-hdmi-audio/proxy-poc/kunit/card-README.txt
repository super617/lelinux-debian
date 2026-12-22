Isolated ASoC card and PCM no-provider KUnit test (2026-12-21)

Result
------
PASS: KTAP pass 9, fail 0, skip 0 in UML with CONFIG_OF=y and the
synthetic fixture of-kunit.dtb.  New case:
  hdmi_audio_proxy_asoc_card_pcm_test
The eight prior OF/isolation cases also pass unchanged.

What the new case actually runs
-------------------------------
- Isolated copy /tmp/hdmi-audio-proxy-of-kunit/src of the pinned 7.2 kernel
  source, built ARCH=um; only test.c was changed and copied into the
  isolated sound/soc/codecs/ tree.  hdmi-audio-proxy.c is byte-identical to
  the reviewed PoC source (hashes in card-sha256.txt).
- Existing of-kunit.dts/dtb fixture (unchanged): proxy-good node matches
  compatible "quectel,pi-h1-hdmi-audio-proxy" and binds the real PoC driver
  and its hdmi-codec child.
- Real ASoC card registration with one DAI link:
    CPU      = test-only platform component/driver and "test-cpu-dai"
    CODEC    = parent OF node proxy-good + real DAI name "i2s-hifi"
    PLATFORM = snd_soc_dummy_dlc (kernel ASoC dummy platform component)
    link.playback_only = 1
- Verified card instantiation, one playback PCM substream, no capture
  substream, real codec DAI dev == proxy codec child dev and driver name
  "i2s-hifi", codec playback valid, capture invalid/zeroed by no_i2s_capture,
  both CPU and codec components probed and attached to the card.
- Playback failure is exercised through the exported ALSA kernel PCM open
  API snd_pcm_open_substream() -> soc_pcm_open() -> hdmi_codec_startup(),
  not by calling the static proxy ops directly.  This was an optional,
  explicitly kernel-side probe of the real ALSA/ASoC ops path, not a
  userspace PCM device open and not a PCM data/transfer test.  It returns
  -ENODEV, leaves *substream NULL, invokes the test CPU DAI startup then
  rollback shutdown once, and leaves the card instantiated.  No provider
  failure path ever yields an open substream; cleanup also tracks and
  snd_pcm_release_substream()s any unexpected non-NULL substream before
  card unregister.
- A second playback open also returns -ENODEV (not -EINVAL/EBUSY from
  hdmi_codec's busy flag), showing no busy-state leak on failed startup.
- Capture open returns -ENODEV with no CPU DAI startup/shutdown counters
  changing, consistent with playback-only PCM creation (no capture
  substream).
- snd_soc_unregister_card() unbinds both components (component remove count
  one, component->card cleared), frees that card's PCM runtime/snd_card and
  leaves the proxy/codec device alive; then CPU component/device/driver and
  card device unregister, of_platform_depopulate removes the proxy device and
  its codec child (children count 0, driver detached), node/device refs drop.
  KUnit cleanup action runs the same teardown on assertion-failure paths and
  guards card_pdev/cpu_pdev with IS_ERR_OR_NULL so ERR_PTR from a failed
  platform_device_register_simple() can never reach unregister.

Implementation seams and scope
------------------------------
- The CPU DAI and its platform/probe/startup/shutdown callbacks are
  test-only simulated code; they are not WCD9370, ACP, LPASS or board DMA.
- The platform component is the kernel's existing ASoC dummy platform.  Its
  DAPM/DAI topology is not a board machine driver.
- PCM open uses ALSA's kernel API snd_pcm_open_substream() with a synthetic
  struct file carrying O_RDWR.  It is not a userspace /dev/snd open and does
  not transfer audio data or perform hw_params/prepare/trigger.
- Existing test-only seam platform_device_register_data wrapper for -ENOMEM
  injection is unchanged.  No new seam was added to the PoC implementation.
- The "driver name too long 'hdmi-audio-proxy-kunit' -> 'hdmi-audio-prox'"
  log line is the standard ASoC card driver-name truncation, not a failure.

Not tested / blockers
---------------------
- No board, arm64 kernel/module load, real DTS, real WCD/DMIC/DSP, ACP/UXD,
  HPD cable, valid ELD, HDMI output, userspace ALSA/PipeWire/UCM, provider
  present path, provider removal under a stream, or suspend/resume.
- Because no-provider startup returns -ENODEV immediately, the later
  hw_params/get_eld/chmap/proc paths of the real hdmi-codec DAI and any
  actual PCM data path were not reached; they remain unverified in this
  isolated test.
- This UML run has no provider by design; the provider lifecycle proposal
  remains unapproved and untouched.

Evidence files
--------------
card-commands.txt      exact isolated commands and fixture path
card-build.log         isolated UML build (RC=0)
card-w1-build.log      W=1 object build of test.c (RC=0, no warnings)
card-run.log           full raw UML boot/run output
card-ktap.txt          extracted KTAP block (pass:9 fail:0 skip:0)
card-sha256.txt        repo/isolated source hashes + fixture hashes
card-test-diff.txt     diff from original /tmp backup of the existing test
                        file (/tmp/hdmi-audio-proxy-test.c.pre-card-1797825399)
                        plus post-review fix backup
                        /tmp/hdmi-audio-proxy-test.c.pre-card-fix-*
current test sha256    cd8b80989080355e1972f83063f498a0306aa18e4ec4ae748315bd4c30fe1870
of-kunit.dts/.dtb      unchanged synthetic CONFIG_OF fixture
