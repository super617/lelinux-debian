Task #30 isolated UML KUnit hdmi-codec startup rollback A/B (2026-12-21)
==========================================================================
Scope and isolation
-------------------
- Work was done only in a fresh /tmp tree:
    /tmp/hdmi-codec-rollback-ab-kunit/src
  copied with cp -a --reflink=auto from the existing isolated tree
  /tmp/hdmi-audio-proxy-of-kunit/src (never modified in this task).
- No repository production source, existing test source, out/, DTS, patch,
  board.env, board or installed package was modified. Only new files were
  created under log/2026-12-21-dp-hdmi-audio/proxy-poc/rollback-test/ and the
  separate /tmp tree. No install, flash, or board access was performed.
- This isolated KUnit A/B experiment is NOT a production patch and is
  unrelated to any production patch integration. The isolated-tree diff is
  evidence only.

References read first
---------------------
- skills/surgical-edits/SKILL.md
- log/2026-12-21-dp-hdmi-audio/proxy-poc/PROVIDER-REVIEW.txt
- log/2026-12-21-dp-hdmi-audio/proxy-poc/kunit/CARD-LEAD-REVIEW.txt
- out/quectel-pi-h1/kernel/src/sound/soc/codecs/hdmi-codec.c
- out/quectel-pi-h1/kernel/src/sound/soc/soc-dai.c

Test design (new file hdmi-codec-rollback-test.c)
-------------------------------------------------
- Real hdmi-codec registration: platform_device_register_data() with
  HDMI_CODEC_DRV_NAME and struct hdmi_codec_pdata (i2s=1, max_i2s_channels=2,
  mock hdmi_codec_ops with audio_startup/prepare/get_eld/audio_shutdown).
- Real component/DAI lookup: snd_soc_lookup_component(&pdev->dev, NULL), then
  the DAI from component->dai_list; verified component->num_dai == 1 and DAI
  driver name "i2s-hifi".
- Calls exported snd_soc_dai_startup(dai, &substream) with a minimal zeroed
  playback substream (no PCM runtime; get_eld returns -ENODATA before any
  runtime/ELD constraint access), and snd_soc_dai_shutdown(dai, &substream, 1)
  as the ASoC rollback path. The DAI mark_startup check is also asserted.
- Cases:
  1. hdmi_codec_rollback_get_eld_failure_test:
     mock audio_startup returns 0, get_eld returns -ENODATA.
     Asserts startup called once, get_eld called once, returned -ENODATA,
     no startup mark, and shutdown calls equal the expected A/B value both
     after failed startup and after ASoC rollback shutdown(rollback=1),
     i.e. rollback does not add a second call.
  2. hdmi_codec_rollback_audio_startup_failure_test:
     mock audio_startup returns -EIO; asserts startup called once, get_eld 0,
     startup returns -EIO, shutdown 0 both after startup failure and after
     rollback shutdown(rollback=1).
  3. hdmi_codec_rollback_success_no_eld_test:
     ops without get_eld; startup returns 0, shutdown 0 during startup (proves
     the ret==0 success path falling into err does not call audio_shutdown),
     then explicit shutdown(rollback=0) calls shutdown once.
- The same unchanged test source is used for before/after runs. A boot
  parameter hdmi_rollback_expected_shutdown=<0|1> (via __setup) only supplies
  the expected shutdown count for the get_eld failure case:
  expected=0 models the pre-patch baseline, expected=1 models the fixed
  behavior. Case 2 always expects 0 so the fix cannot unconditionally call
  shutdown when audio_startup itself failed.

Pre-patch results (hdmi-codec.c SHA256 ab59d9d4...)
--------------------------------------------------
- Baseline run with hdmi_rollback_expected_shutdown=0:
  KTAP pass:3 fail:0 skip:0 total:3 (prepatch-baseline-*.log).
  KTAP info shows get_eld failure expected_shutdown=0,
  observed_shutdown_after_startup=0, after_asoc_rollback shutdown=0.
- Control run with hdmi_rollback_expected_shutdown=1:
  KTAP pass:2 fail:1 skip:0 total:3 (prepatch-expected-fix-*.log);
  only get_eld failure case fails with observed 0 vs expected 1 both after
  startup and after rollback, confirming the test detects the missing
  shutdown. (kunit.py returned RC=0 even with KTAP failure; KTAP verdict is
  authoritative.)

Isolated-tree patch applied with edit (no repository file changed)
------------------------------------------------------------------
- Backup before edit: /tmp/hdmi-codec-rollback-ab-kunit/
  hdmi-codec.c.prepatch-backup (copied to hdmi-codec.c.prepatch here).
- hdmi-codec.c SHA256 before:
    ab59d9d41e6628cbb8369856fa552c4540109ca6458f56f6972f24d7e75e935a
  after:
    a002ab18d88b3914bc9b18f1bef5b1ec42e863fb245daae89ed9a91fd680978e
- Exact minimal diff in hdmi-codec-startup.patch.diff:
  bool started=false; set started=true after successful audio_startup;
  in err under hcp->lock: if (ret && started) call ops->audio_shutdown.
  Success path (ret==0) and audio_startup failure (started==false) do not call
  audio_shutdown.

Post-patch results (isolated tree only)
---------------------------------------
- Fixed expectation run with hdmi_rollback_expected_shutdown=1:
  KTAP pass:3 fail:0 skip:0 total:3 (postpatch-fixed-*.log).
  KTAP info shows get_eld failure expected_shutdown=1,
  observed_shutdown_after_startup=1, after_asoc_rollback shutdown=1
  (exactly once, no double call). Case 2 still passes with shutdown 0;
  case 3 still passes with startup shutdown 0 and explicit shutdown 1.
- Control run with hdmi_rollback_expected_shutdown=0:
  KTAP pass:2 fail:1 skip:0 total:3 (postpatch-baseline-*.log);
  only get_eld failure case fails with observed 1 vs expected 0 both after
  startup and after rollback, confirming the behavior change.
- W=1 compile of sound/soc/codecs/hdmi-codec-rollback-test.o: RC=0, no warnings
  (w1-test-build.log).

Evidence files
--------------
- hdmi-codec-rollback-test.c         new test source (also copied into /tmp tree)
- hdmi-codec.c.prepatch/.postpatch   full isolated hdmi-codec.c before/after
- hdmi-codec-startup.patch.diff      exact minimal isolated patch diff
- isolated-tree-Kconfig.diff         isolated Kconfig hook vs previous tree
- isolated-tree-Makefile.diff        isolated Makefile hook vs previous tree
- kunitconfig.txt, kernel-config-relevant.txt, config.log, build.log
- prepatch-baseline-raw.log / -ktap.txt
- prepatch-expected-fix-raw.log / -ktap.txt
- postpatch-fixed-raw.log / -ktap.txt
- postpatch-baseline-raw.log / -ktap.txt
- w1-test-build.log
- commands.txt                       exact commands
- sha256.txt                         hashes of artifacts and unchanged sources

Limits / unverified (do not overclaim)
--------------------------------------
- UML host (ARCH=um, x86_64) only; no arm64 build, no board, no real
  WCD9370/LPASS/ACP/provider, no DT/card binding, no /dev/snd or userspace
  PCM open/data/trigger/hw_params.
- get_eld success / ELD parsing / snd_pcm_hw_constraint_eld path was not
  exercised (would need a real PCM runtime); the success case covers only
  get_eld absent. No HPD cable, provider removal, suspend/resume or forced
  unbind.
- No concurrency or lock-contention testing; mocked callbacks only show the
  call occurs once and no re-entry from ASoC rollback. The patch calls
  audio_shutdown while hcp->lock is held; no real provider callback lock
  compatibility was tested.
- No real provider resource allocation/free or lifetime verification, and no
  production patch was applied, proposed as ready, or built into any image.
  This result only validates the specific minimal hypothesis in the isolated
  UML KUnit harness.
