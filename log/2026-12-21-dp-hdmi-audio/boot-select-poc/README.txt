Boot-time HDMI bridge arbitration PoC (synthetic kernel state machine)
=====================================================================

Goal and scope
--------------
This directory contains a small, synthetic per-board/per-endpoint arbitration
model and its KUnit tests. It tests only whether the state machine can separate
probe retry from a final display owner without overloading
lcd_info.detected values. No production driver, ACP, DTS, patch, board.env or
image is modified; no hardware was accessed. All new files live under
log/2026-12-21-dp-hdmi-audio/boot-select-poc/ plus an isolated pinned kernel
source/build tree at /tmp/boot-select-poc-kunit/.

Pinned kernel used for evidence
-------------------------------
Source was extracted with `git archive HEAD` from le2.1/kernel at pinned commit
d49c33864d06e9672dce57738be8851384578fcf (tag qcom-7.2-20260915,
qcom-next-7.2-20260826, Linux 7.2). See logs/00-pinned-kernel.txt.
The test source is copied into the isolated tree at lib/ and enabled only in
that isolated tree through lib/Kconfig.debug and lib/Makefile
(CONFIG_BOOT_SELECT_ARB_KUNIT_TEST); see logs/00-isolated-integration.txt.

API and model
-------------
Files: src/arb_probe_state.h, src/arb_probe_state.c, src/arb_probe_kunit.c
- Per-instance `struct arb_probe` protects all state with a real `struct mutex`;
  there is no global lookup or cross-instance state. Init/destroy manage the
  mutex.
- `arb_probe_report(arb, src, outcome)` returns 0 when an event is consumed and
  negative errno on rejection/invalid input: -EINVAL for invalid or
  out-of-state events, -EEXIST for a conflicting later owner success.
  `arb_probe_get_state()` reads the state under the mutex.
- Sources: PANEL, UXD, UXC. Outcomes:
  * SUCCESS: panel present, or bridge probe completed as owner.
  * ABSENT: explicit not-fitted result (I2C no ACK / not fitted) or panel absent.
  * DEFER: transient EPROBE_DEFER; retryable, never implies absence.
  * IOFAIL: I2C/bus I/O failure; retryable, never implies absence.
  Existing lcd_info.detected values 1/2/3/4 are not used for these meanings.
- States: STARTING, UXD_PROBING, UXC_PROBING, OWNER_UXD, OWNER_UXC,
  OWNER_PANEL, NO_BRIDGE.
- Transitions:
  * STARTING accepts only PANEL reports. SUCCESS -> OWNER_PANEL immediately
    (no bridge probe, no timer/polling). ABSENT -> UXD_PROBING. DEFER/IOFAIL
    keep STARTING without probing bridges. A bridge report before a panel
    decision is rejected.
  * UXD_PROBING: UXD SUCCESS -> OWNER_UXD; UXD ABSENT -> UXC_PROBING;
    UXD DEFER/IOFAIL stay in UXD_PROBING and only increment the isolated UXD
    defer counter. UXC DEFER/IOFAIL during UXD probing increments only the
    separate UXC defer counter and can never finalize; decisive UXC reports in
    this state are rejected.
  * UXC_PROBING: UXC SUCCESS -> OWNER_UXC; UXC ABSENT -> NO_BRIDGE only because
    panel, UXD and UXC are all definitively resolved absent; UXC DEFER/IOFAIL
    stay retryable in UXC_PROBING.
  * Final owner states accept a duplicate SUCCESS from the same selected
    candidate, reject another candidate's success with -EEXIST, and reject all
    other late reports without changing ownership. NO_BRIDGE rejects late
    success with -EEXIST and other events with -EINVAL.
- `arb_probe_action()` maps states to downstream policy: OWNER_UXD/OWNER_UXC
  -> ARB_ACTION_USE_HDMI, OWNER_PANEL -> ARB_ACTION_USE_PANEL, NO_BRIDGE ->
  ARB_ACTION_SKIP_HDMI (skip HDMI link, do not defer), probing states ->
  ARB_ACTION_PROBE_BRIDGES, STARTING -> ARB_ACTION_WAIT_PANEL.
- Hardware facts encoded: panel and UXD/UXC are mutually exclusive owners; one
  bridge candidate cannot convert into another or into a panel after a
  definitive result; cable connection is absent from the model; runtime mux or
  ownership switching is out of scope. Late hdmi-codec registration is an
  independent ASoC dependency and is not solved here.

Contract case mapping
---------------------
1. arb_test_panel_present: panel present -> OWNER_PANEL, bridge report
   rejected before and after, zero bridge deferral/polling transitions.
2. arb_test_uxd_owner_rejects_uxc: panel absent, UXD success -> OWNER_UXD;
   UXC attempt rejected with no effect; later conflicting UXC success ->
   -EEXIST; same-owner success is idempotent.
3. arb_test_uxc_owner_after_uxd_absent: UXD absent -> UXC probing, UXC
   success -> OWNER_UXC; later UXD success/absent cannot steal ownership.
4. arb_test_uxd_defer_then_success: UXD DEFER stays UXD_PROBING and unresolved,
   then UXD success -> OWNER_UXD. This is the targeted negative-control test.
5. arb_test_defer_absent_sequence_to_uxc: explicit sequence UXD DEFER ->
   UXD ABSENT -> UXC DEFER -> UXC SUCCESS -> OWNER_UXC; UXD and UXC failure
   counters/final fields remain isolated.
6. arb_test_both_absent_no_bridge: panel, UXD and UXC all absent -> NO_BRIDGE
   final; card action is SKIP_HDMI, not defer/retry.
7. arb_test_uxc_defer_during_uxd_probe: UXC DEFER while UXD_PROBING stays
   non-final and isolated; decisive UXD success -> OWNER_UXD; later UXC
   success rejected, cannot become owner.
8. arb_test_invalid_events_preserve_owner: NULL arb report and invalid
   source/outcome enums fail safely; invalid transitions after ownership fail
   and leave OWNER_UXD and its policy intact.
9. Negative control (isolated copy only): changed the UXD DEFER transition so
   transient defer sets uxd_resolved=true, uxd_final=ABSENT and
   state=UXC_PROBING. Exact diff is logs/02-negative-control-mutation.diff.
   The targeted KTAP assertion in arb_test_uxd_defer_then_success failed:
   Expected arb_probe_get_state(&arb) == ARB_STATE_UXD_PROBING, got 2.
   Test 5 also failed as collateral; tests 1,2,3,6,7,8 stayed ok.
   After restoring the canonical branch (cmp verified identical), the final
   run passed 8/8.

Runtime evidence (actual UML KUnit)
-----------------------------------
Kernel build/run command (repeated in logs/commands.log):
python3 tools/testing/kunit/kunit.py run --arch um \
  --build_dir /tmp/boot-select-poc-kunit/build \
  --kunitconfig <this-dir>/arb_probe.kunitconfig --jobs 32 \
  --raw_output=all boot-select-arb*

Logs:
- logs/01-build-and-pass.log / .tap: first build + UML KUnit run, 8/8 pass.
- logs/02-negative-control-fail.log / .tap: mutated isolated tree, tests 4 and
  5 not ok; raw tail shows the targeted assertion at lib/arb_probe_kunit.c:98.
- logs/02-negative-control-mutation.diff: exact source mutation.
- logs/03-final-pass.log / .tap: canonical restored; 8/8 pass.
- logs/commands.log: commands and ordering.
- SHA256SUMS: hashes of canonical sources and all evidence logs.
- logs/00-pinned-kernel.txt, logs/00-isolated-integration.txt: isolated tree
  provenance and Kconfig/Makefile hookup.
Note: kunit.py with --raw_output=all returned shell exit 0 even when KTAP
contained `not ok`; the negative control is established by the raw KTAP lines,
not by the process exit status.

Verification boundary
---------------------
Verified: the pure state machine compiles inside the pinned kernel tree and
executes under UML KUnit in an isolated build; all 8 canonical tests pass; a
one-transition negative-control mutation in the isolated tree makes the
targeted KTAP assertion fail as expected.

Not verified / not covered: real DSI mux arbitration or hardware ownership;
actual UXC/UXD I2C no-ACK vs I/O error behavior on carriers; real driver probe
order or EPROBE_DEFER paths; hdmi-codec registration and ASoC card binding
(separate dependency); PCM/ACP/GNOME behavior; HDMI cable hotplug; runtime
bridge/mux switching. This directory produces no installable product change.
