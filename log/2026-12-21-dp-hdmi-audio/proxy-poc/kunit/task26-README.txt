Task #26 independent re-verification: minimal ASoC card and PCM no-provider test
==============================================================================
Date: 2026-12-21
Worker: rollback-test

State found
-----------
The requested card/PCM case is already implemented in
boards/quectel-pi-h1/kernel/drivers/hdmi-audio-proxy/hdmi-audio-proxy-test.c
(hdmi_audio_proxy_asoc_card_pcm_test), matching the reviewed state in
CARD-LEAD-REVIEW.txt. Source SHA256 is unchanged from that review:
cd8b80989080355e1972f83063f498a0306aa18e4ec4ae748315bd4c30fe1870.
PoC source SHA256 unchanged:
c852db63410d5c8d27211d013ddb731d5adba6ebe4f8b828feaf921d691df0a5.
No edit to test.c or any other repo source was needed or made. A fresh
backup of the current test file was taken at
/tmp/hdmi-audio-proxy-test.c.task26-backup (same SHA256).

Independent run result
----------------------
PASS: exit 0, KTAP pass:9 fail:0 skip:0 total:9 in UML with CONFIG_OF=y
and the synthetic of-kunit.dtb fixture. Case 9 is
hdmi_audio_proxy_asoc_card_pcm_test; cases 1-8 are the prior tests.
Raw output: task26-run.log. Extracted KTAP: task26-ktap.txt.
W=1 compile of the test object: exit 0, no warnings
(task26-w1-build.log; first invocation with an absolute object path failed
due to make target syntax, corrected to the relative target above).
Config of the built UML kernel: task26-config-relevant.txt.
Hashes and fixture hashes: task26-sha256.txt.
Exact commands: task26-commands.txt.

What the test executes (confirmed by reading the source and logs)
-----------------------------------------------------------------
- UML kernel built ARCH=um with CONFIG_OF=y, CONFIG_KUNIT=y, SND_SOC=y,
  SND_SOC_HDMI_CODEC=y, HDMI_AUDIO_PROXY_KUNIT_TEST=y. The synthetic DTB
  is passed via --kernel_args dtb=... and carries proxy-good/proxy-wrong.
- Real PoC hdmi-audio-proxy.c is included byte-identically; its probe binds
  proxy-good through compatible and registers the real hdmi-codec child.
- Minimal ASoC card uses a test-only simulated CPU DAI platform driver
  ("test-cpu-dai") and kernel snd_soc_dummy_dlc platform, with codec DLC
  identified by parent OF node proxy-good and DAI name "i2s-hifi".
  link.playback_only = 1. This is not WCD9370, LPASS/ACP or a board machine
  driver; no provider exists in this test.
- Verified card instantiated, playback substream exists, capture substream
  is absent, codec_dai dev == real hdmi-codec child dev, driver name
  "i2s-hifi", playback valid, capture invalid, channels 2 / capture 0,
  CPU and codec components probed and attached to card.
- Playback failure was exercised through the exported ALSA kernel API
  snd_pcm_open_substream() -> substream open -> soc_pcm_open() ->
  real hdmi_codec_startup(), not by calling static proxy ops. Raw KTAP
  logs show "snd_soc_dai_startup() on i2s-hifi" error -19 (-ENODEV).
  Both first and second playback opens return -ENODEV with *substream NULL;
  test CPU startup/shutdown counters go 1/1 then 2/2, showing rollback and
  no busy-state leak. Capture open returns -ENODEV without changing the CPU
  counters.
- snd_soc_unregister_card() unbinds both components (remove count 1,
  component->card cleared), frees card/PCM state, card not instantiated and
  snd_card NULL. Then CPU device/driver, card device, OF test bus depopulate
  /proxy device/codec child are unregistered; driver detached, children 0,
  refs dropped. Cleanup action mirrors this for assertion-failure paths.
- API/pattern check: snd_pcm_open_substream() is exported in
  sound/core/pcm_native.c and wraps ALSA's kernel open path; the test follows
  sound/soc/soc-card-test.c's pattern of snd_soc_register_card() against a
  KUnit-owned card device. The test does not open /dev/snd from userspace
  and does not run hw_params/prepare/trigger or transfer PCM data.

Unverified / blockers
---------------------
- No userspace PCM device open, no /dev/snd node, no PCM data path, no
  PipeWire/ALSA UCM, no GNOME/Dummy Output proof.
- No provider-present path; hdmi_codec_startup returns -ENODEV at
  audio_startup before get_eld/chmap/proc or hw_params paths run.
- No HPD cable/valid ELD success path, no WCD/DMIC/ACP/board, no arm64
  module load, no active-stream provider unbind, no suspend/resume.
- The reviewed hdmi-codec startup rollback gap (audio_startup success then
  get_eld/ELD-constraint failure without audio_shutdown) is not reachable
  with this no-provider PoC and remains an open provider-lifecycle blocker.
- Only new files were added under log/2026-12-21-dp-hdmi-audio/proxy-poc/kunit/
  (task26-*) plus /tmp backup; out/, DTS, patches, PoC implementation,
  board and build artifacts were not modified; no install/flash performed.
