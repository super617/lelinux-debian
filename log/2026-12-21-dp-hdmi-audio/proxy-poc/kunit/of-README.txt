OF KUnit verification for the HDMI audio proxy PoC (2026-12-21)

What ran
--------
- Isolated source copy of out/quectel-pi-h1/kernel/src in
  /tmp/hdmi-audio-proxy-of-kunit/src, built as UML with CONFIG_OF=y.
- A real DTB fixture (of-kunit.dts -> of-kunit.dtb) was loaded with UML
  dtb=<absolute path>.
- The test file includes the unmodified hdmi-audio-proxy.c; only the board
  test source was edited. SHA256 values are in of-sha256.txt.
- Each OF test registers cleanup actions with kunit_add_action_or_reset():
  node refs, platform_device refs, and the test bus device (which also drops
  the DT container ref and depopulates OF-created devices). Assertion failure
  paths therefore run the same deferred cleanup as normal completion.

Results (KTAP: pass 8, fail 0, skip 0)
--------------------------------------
1..8 include the 5 existing tests plus:
6. hdmi_audio_proxy_of_compatible_match_test
   Good DT node binds through compatible even though its device name differs
   from the driver name; verifies of_node, driver, match compatible and codec
   child parent.
7. hdmi_audio_proxy_of_wrong_compatible_test
   Wrong compatible node does not bind, has no drvdata/children, and
   of_match_device() returns NULL.
8. hdmi_audio_proxy_of_find_dai_test
   Codec child has no own dev.of_node; snd_soc_find_dai_with_mutex() finds the
   i2s-hifi DAI through the parent proxy node, and returns NULL for the wrong
   node and the container node.

Evidence files
--------------
of-kunit.dts, of-kunit.dtb       DT fixture
of-kunitconfig.txt               exact KUnit config (CONFIG_OF=y)
of-kernel-config.txt             full resulting .config
of-config.log, of-build.log      raw config/build logs
of-run.log, of-ktap.txt          raw UML output and KTAP
of-commands.txt                  exact commands
of-isolated-tree-*.diff          isolated-tree Kconfig/Makefile changes
of-sha256.txt                    repo and isolated source hashes

Limits / unverified
-------------------
- Not run on arm64 board, hardware, DTS, ASoC card bind or audio path.
- OF_UNITTEST+OF_OVERLAY build logs from an earlier separate config exist
  (of-unittest-*.log), but that kernel was not executed.
