Isolated synthetic provider state machine experiment (2026-12-21)

Scope and non-claims
--------------------
This is an isolated experiment, not a production provider implementation and
not an integration with the HDMI audio proxy, ASoC card, PCM, DRM, HPD, ELD,
or any hardware. It ran only as an isolated UML KUnit kernel built from a copy
of the pinned kernel source under /tmp/provider-state-kunit. No board was
accessed, nothing was installed or flashed, and no existing repository source,
out/ artifact, DTS, board.env, patch, rootfs or recipe was modified.

It does prove only the synthetic endpoint state-machine locking and drain
ordering under KUnit in UML. It does not prove hardware behavior, audio stream
startup/shutdown, real provider removal, bounded provider I/O, active-stream
teardown, startup/ELD rollback, module unload, HPD/ELD, ACP, PipeWire or GNOME.

Final build/test status
-----------------------
- Isolated config: CONFIG_KUNIT=y, CONFIG_SOUND=y, CONFIG_SND=y,
  CONFIG_SND_SOC=y, CONFIG_PROVIDER_STATE_KUNIT_TEST=y (kunitconfig.txt).
- Build: BUILD_RC=0 (build.log); W=1 object build: W1_RC=0, no warnings
  (w1-build.log).
- Test run: RUN_RC=0, raw KTAP pass:4 fail:0 skip:0 total:4 (run.log,
  ktap.txt). The full raw UML output is in run.log.
- Source hashes for repo and isolated copies match exactly (sha256.txt).
- out/ key file md5 values still match the earlier recorded baseline
  (out-md5-after.txt, out-mtime-after.txt).

State machine and external lifetime contract
--------------------------------------------
provider-state.c implements one explicit endpoint instance with EMPTY, ACTIVE
and DRAINING states, a mutex, an in-flight atomic token, and a wait queue.
provider_state_ep_call() takes the in-flight token under the endpoint lock,
releases the lock, calls the synthetic provider, then decrements the token and
wakes the drain wait queue. provider_state_ep_detach() atomically sets
DRAINING to reject new calls and attaches, releases the endpoint lock, waits
outside the lock for in-flight calls to reach zero, then clears the provider
pointer and returns to EMPTY. Attach is rejected with -EBUSY in ACTIVE and
DRAINING; call returns -ENODEV in EMPTY and DRAINING. No provider lock is taken
or held while waiting.

Endpoint ownership is external: the caller must guarantee that the endpoint
memory (and any provider context) is not freed while another caller may still
enter or own the endpoint, and must join all users before final cleanup.
provider_state_ep_cleanup() only confirms EMPTY and returns -EBUSY otherwise;
it deliberately does not implement an implicit refcount or free memory. The
provider context may be freed immediately after provider_state_ep_detach()
returns because all prior calls have completed. The old provider context is
kept valid through the drain and poisoned by the test only after detach
returns; the test then frees it after detach completion.

Important boundedness caveat
----------------------------
provider_state_ep_detach() uses wait_event() without a timeout. This is a
controlled experiment choice, NOT a claim of bounded production removal. It is
safe here because the only in-flight operation is the synthetic test provider
whose release barrier is completed or cleaned up by the test, and the test
bounds every KUnit wait with explicit completion timeouts. Real removal must
separately solve potentially unbounded provider I/O, active streams,
startup/ELD rollback and endpoint ownership; this experiment does not claim a
bounded production detach or removal path.

Test cases (positive and negative controls)
-------------------------------------------
1. provider_state_no_provider_and_attached_test
   Positive: attached provider returns its own value (0x1234) and records the
   argument. Negative: EMPTY and detached calls return -ENODEV; detach EMPTY
   returns -ENODEV; NULL arguments return -EINVAL; cleanup while ACTIVE
   returns -EBUSY and does not free the endpoint.
2. provider_state_duplicate_attach_isolation_test
   Positive: two endpoints attach independent providers and calls/counters/
   arguments stay per endpoint. Negative: duplicate attach of same or other
   provider returns -EBUSY without replacing the active provider; detaching
   endpoint 1 returns endpoint 2 to normal operation and cross-provider attach
   remains rejected.
3. provider_state_detach_drains_and_race_test
   Positive: a blocked synthetic operation is entered through a completion
   barrier; detach enters DRAINING (observed by wait_event_timeout on the
   endpoint state) while the blocked operation holds an in-flight token. New
   call returns -ENODEV with provider call count unchanged; second attach and
   cleanup return -EBUSY during DRAINING. Negative: receiving detach_done
   within a bounded 100 ms negative observation window fails; the blocked
   operation remains incomplete. Releasing the operation allows
   op_completed and detach_done within 2000 ms. The old provider magic stays
   valid for the blocked call after release and is poisoned only after detach
   returns; bad_magic and after_detach_calls remain 0, then the old context is
   actually kfree()d after detach. A call after the free returns -ENODEV with
   no provider callback, and a new provider attached after detach receives
   only the new call. Cleanup action registration releases the blocked barrier,
   stops/joins both kthreads with extra task references (kthread_stop_put),
   detaches/checks the endpoint and frees any unfreed provider context on
   failure paths.
4. provider_state_reattach_new_ctx_test
   Positive: after detach, attaching a new provider routes calls only to the
   new context and returns its own value. Negative: old provider counters and
   last argument do not change; calls after final detach return -ENODEV.

Development notes (intermediate failures fixed before final logs)
-----------------------------------------------------------------
- First build missed <linux/sched.h> in provider-state.c (TASK_NORMAL and
  schedule undeclared).
- First test run asserted wait_for_completion_timeout() == 1; it returns
  remaining jiffies (200), so timeout waits now assert > 0.
- First race cleanup called kthread_stop() after a thread self-exited (task
  refcount warning/panic); spawn helper now uses kthread_create() plus
  get_task_struct() before wake_up_process() and kthread_stop_put().
Final build.log/run.log/ktap.txt contain only the successful fixed run.
No source comment exceeds one line (all added comments are one or two lines).

Isolation evidence
------------------
- Isolated tree: /tmp/provider-state-kunit/src (copy of pinned
  out/quectel-pi-h1/kernel/src); build dir /tmp/provider-state-kunit/build.
- Isolated-tree changes: sound/soc/codecs/Kconfig and Makefile diffs in
  isolated-tree-Kconfig.diff and isolated-tree-Makefile.diff, plus three new
  files copied byte-identically from this directory (sha256.txt). No other
  isolated tree file was changed for the experiment.
- git-status-after.txt captures the worktree status after the run; this
  experiment only adds files under this directory.
- Rollback: rm -rf log/2026-12-21-dp-hdmi-audio/proxy-poc/provider-experiment
  and rm -rf /tmp/provider-state-kunit.
