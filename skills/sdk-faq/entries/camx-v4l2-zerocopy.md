# CamX to V4L2 zero-copy prototype: measured facts, crashes, and why it was abandoned

- **Status:** `ABANDONED-REVERTED` (prototype measured; end-to-end zero-copy not achieved)
- **Date:** 2026-12-30
- **Scope / lifecycle:** In-driver `cam_v4l2tap` node (`/dev/video20`), minimal
  QMMF activator and PipeWire `Video/Source` daemon were built, verified on
  `<board>` and then abandoned. The kernel driver changes, activator and
  pw-source are not present in the repo or on the device; only the `log/`
  evidence and the rolled-back master state remain. Old bridge chain restored.

## Scope

Answers: what the CamX camera stack and GNOME Snapshot path look like, what
the hardware output buffer layout actually is, what the in-driver V4L2
zero-copy prototype (`cam_v4l2tap`) achieved, which bugs were hit, and why the
approach was rejected for production. Not a build guide for the prototype.

## Deciding facts

### Nodes and the old copy chain (MEASURED)

| Fact | Value |
|---|---|
| `/dev/video0`, `/dev/video1` | `qcom-iris` mainline codec: Iris Decoder, Iris Encoder (not CamX) |
| `/dev/video2` | `cam-req-mgr` (private CamX V4L2 ioctl/event node) |
| `/dev/video3` | `cam_sync` |
| `/dev/video10` | `CamxBridge` created by `v4l2loopback` (`video_nr=10 exclusive_caps=1`) |
| `/dev/video20` | prototype `camx-v4l2tap` (only while the prototype module was loaded; removed by rollback) |
| GNOME Snapshot path | `/usr/bin/snapshot` -> `xdg-desktop-portal` -> PipeWire `Video/Source` <- `v4l2loopback /dev/video10` <- `camx-v4l2-bridge` <- `cam-server` |
| Bridge copies per frame | 3 full-frame copies: `on_track_data` vector assign, `v4l2_writer_thread` NV12 row repack, `v4l2_loopback_write` `copy_from_user` |
| Bytes copied per 720p frame | 1,382,400 B per copy x 3 = **4,147,200 B/frame** |
| Old-path `/dev/video10` capture | 3 frames = 4,147,200 B, `v4l2-ctl ... rc=0` |

### Real hardware output stream (MEASURED)

| Fact | Value |
|---|---|
| Source of the 1280x720 image | **CamX ICP/IPE output**, not IFE |
| Descriptor (`raw1`) | `src=1 dir=2 fmt=32` (NV12) `rtype=0x9` (`CAM_ICP_IPE_OUTPUT_IMAGE_VIDEO`) `w=1280 h=720` |
| Stride / slice | stride 1280; Y slice 736 (720 active + 16 pad rows); UV slice 368 (360 active + 8 pad rows) |
| Plane 0 (Y) | offset 0, active 921,600 B, allocated 942,080 B |
| Plane 1 (UV) | offset 942,080 (230 x 4096, page aligned), active 460,800 B, allocated 471,040 B |
| Total buffer | 1,413,120 B (345 pages), hardware padded 1280x736; pad rows are zero |
| Source rate | ~60 fps (bridge-facing stream) |
| Required V4L2 exposure | NV12M / `V4L2_CAP_VIDEO_CAPTURE_MPLANE`, 2 planes 942,080 / 471,040 B; single-plane NV12 cannot express `uv_off=942080` |
| Metadata | `mh0=mh1`, one system dma-buf, `EXPBUF` for either plane returns the same inode, `exp_name: system` |

### Prototype design (MEASURED)

- `camx-v4l2tap` registered as `/dev/video20` (module params `video_nr=20`,
  `width=1280`, `height=720`), custom V4L2 capture queue (no vb2 dependency),
  debugfs `/sys/kernel/debug/camx_v4l2tap/stats`.
- Dynamic slot to `tb` delivery: `REQBUFS` does not permanently bind a V4L2
  slot to one CamX buffer. Fixed binding delivered only ~0.7 fps
  (`frames_seen 19285`, `delivered 436`); dynamic delivery reached 600 frames
  at 58.82-60.13 fps with 100% delivery and both-plane `EXPBUF` returning the
  same dma-buf inode.
- Busy semantics: second open `-EBUSY`; conflicting `REQBUFS`/`QBUF`/`STREAMON`
  `-EBUSY`; `DQBUF` with no frame `-EAGAIN`; duplicate/READY-slot `QBUF`
  `-EBUSY`; debugfs counters `busy_err`, `busy_open`, `busy_qbuf`,
  `busy_stream`, `busy_stage`, plus `drop_slow`, `drop_busy`, `drop_idle`.
- Lifecycle passed: 100 open/close, `kill -9` mid-stream and reopen, slow
  consumer (drops `drop_slow +146`, `drop_busy +120`, final `DQBUF -EAGAIN`),
  no deadlock; 2.5-minute soak `verify6 stream 9000` delivered 9000 frames at
  60.02 fps, seq gaps 0, `fallback_copy=0`, `bufinfo` line count unchanged.

## Symptom -> Cause -> Fix

| Symptom (verbatim) | Root cause | Fix / workaround |
|---|---|---|
| `WARNING: drivers/media/v4l2-core/v4l2-dev.c:438 at v4l2_open` and `Failed to open /dev/video20: No such device` (`-ENODEV`) on every open | `tap_open()` returned 0 without a `v4l2_fh`; `v4l2_open()` enforces `V4L2_FL_USES_V4L2_FH` and fails with `-ENODEV` | Use `v4l2_fh_open()` / `v4l2_fh_release()` in tap open/release; keep the single-reader check |
| Hook only saw IFE buffers: `PLAIN128 rtype=0x300E` stats (`w=1382400 h=1 stride=1382400`), no 1280x720 NV12 tuple; `REQBUFS` then `-EAGAIN` with `bind_err=1` | Hooks were only in IFE packet parser; the bridge-facing 1280x720 NV12 stream is produced on the ICP/IPE path | Hook `cam_icp_mgr_process_io_cfg()` in `cam_icp_hw_mgr.c` for ingest and `__cam_icp_handle_buf_done_in_ready()` in `cam_icp_context.c` for completion; filter IPE image `rtype` `0x8`/`0x9`, ignore IFE stats |
| Packed NV12 capture had a 16-row zero band: bytes `921600..942080` all zero, last 16 UV rows missing | Hardware emits padded 1280x736; packed NV12 assumes UV starts at stride x height (921,600), but real UV is at 942,080 | Expose `NM12`/`NV12M` MPLANE with 2 planes (942,080 / 471,040 B), plane offsets 0 and 942,080, `DQBUF` `bytesused` 921,600 / 460,800; padding rows are excluded from active planes |
| During 600-frame per-frame EXPBUF test: `cam_mem_mgr_map:1145 Failed to import dma_buf fd`, `CSLMapBufferHW`, `ImportGrallocBuffer`, `Raise SigAbort`, cam-server `status=6/ABRT`, kernel `fs/file.c:36` imbalanced put | `tap_expbuf()` called `dma_buf_put()` after `dma_buf_fd()` succeeded; `dma_buf_fd()` transfers the caller's reference to the new fd. Per-frame EXPBUF + close for both planes (~1200 `fput` in 600 frames) underflowed the shared dma-buf `file_count` | On success do not `dma_buf_put()`; put only when `dma_buf_fd()` fails. Fixed and re-verified (600 frames, 0 errors, 0 imbalanced puts) |
| `WARNING: fs/file.c:36 at __file_ref_put_badval` and cam-server ABRT on `/dev/video10` capture teardown, stack through `cam_icp_mgr_hw_close`; only when the ICP session fully closes | Vendor bug in `cam_smmu_api.c`: `cam_smmu_reserve_sec_heap()` does not add a dma-buf file reference, but `cam_smmu_release_sec_heap()` unconditionally `dma_buf_put()`s, and reserve `err_put:` also puts a second time. The later legitimate mem-mgr put hits zero | 3-hunk `cam_smmu_api.c` fix: jump to `err_out` on attach failure, delete `err_put: dma_buf_put()`, delete the unconditional put in `cam_smmu_release_sec_heap()`; verified with 6 warm `/dev/video10` captures and full regression |
| GNOME Snapshot log stops at `Calling method org.freedesktop.portal.Camera:OpenPipeWireRemote`; no PipeWire stream, no `/dev/video*` fd, no frames | PipeWire 1.6.9 / WirePlumber 0.5.12 `libspa-v4l2` has no MPLANE support (`mplane`/`multiplanar` strings absent). `/dev/video20` advertises only `V4L2_CAP_VIDEO_CAPTURE_MPLANE` (0x1000, caps `0x84201000`, device-caps `0x04201000`), so WirePlumber exposes only `PipeWire:Interface:Device`, no `Video/Source` node | With bridge stopped this path fails; alternative prototype used its own `pw_stream` node with `media.class=Video/Source` + `media.role=Camera`. `xdg-desktop-portal` 1.20.3 `global_added_cb()` only checks those two properties, so Snapshot linked `[active]` (but visual preview/photo save UNVERIFIED) |
| Bridge stopped, `/dev/video20` read hangs and `frames_seen` does not increase | The tap node does not start a CamX camera session; the bridge was the user-space activator | Minimal QMMF activator: `Recorder::Connect` -> `GetCamStaticInfo` -> `StartCamera(0, 30)` -> `CreateVideoTrack(1, 1280x720@30 kNV12)` -> `StartVideoTracks({1})` and immediately `ReturnTrackBuffer` per callback; detects readers by 200 ms `/proc/<pid>/fd` scan |
| `pipewiresrc ... Buffer is empty, dropping this`, interleaved stale frames, `PTS_MONOTONIC False` | `on_process()` queued `chunk->size=0` when `latest_seq==0` or frame age >500 ms, and re-sent old `latest` without checking `latest_seq > last_seq_sent`; PTS was sampled at dequeue time | Session epoch isolation (reset on pause/streaming, discard old-session frames), send only `latest_seq > last_seq_sent` new frames, PTS from capture timestamp forced monotonic `max(ts, last + 1e9/fps)`. After fix: `PTS_MONOTONIC True`, 0 GStreamer errors, `GST_FRAME_CHANGED 169/171` |

## What we tried and abandoned

Feasibility verdict: **do not productize this path for GNOME Snapshot**.

| Reason | Measured / stated |
|---|---|
| End-to-end zero-copy not achieved | Tap to userspace is mmap/dma-buf zero-copy, but hardware layout is padded 1280x736 two-plane while PipeWire/GStreamer/Snapshot expect linear 1280x720 NV12; the daemon must repack active rows once per frame (one userspace copy) |
| Maintenance surface | Two new self-maintained daemons (`camx-tap-activator` + `camx-tap-pw-source`) plus in-driver hooks; no packaging/systemd/suspend integration done |
| Driver re-port cost | 8 vendor driver files modified plus 2 new `cam_v4l2tap` files; must be re-ported on every vendor camera driver upgrade |
| CPU did not improve | New path active: cam-server 113.74%, snapshot 25.37%, pw-source 6.00%, activator 2.62%. Old loopback chain active: bridge 17.5%, snapshot 18.8-23.2% (baseline snapshot ~20.6%, bridge ~15.7%). Idle new path: cam-server 0.00%, pw-source 0.00%, activator 2.00% |
| Applicability | Only suitable as a prototype for a custom application reading `/dev/video20` directly, not for GNOME Snapshot production |

Rollback state (MEASURED): branch `master` at `fd31feb`, factory
`camera_qcm6490.ko` restored (md5 `f5b0929bec31aef640c3f893252b1981`),
`/dev/video20` removed, `/dev/video10` present, `v4l2loopback-setup`,
`camx-v4l2-bridge@0` and `cam-server` active/enabled, `/dev/video10` capture
`rc=0`; activator, pw-source files and processes removed; no commits.

## Acceptance

| Check | Measured result |
|---|---|
| 600-frame MPLANE streaming (`verify6 stream 600`) | rc=0, delivered 600, fps 60.13, seq gaps 0, `fallback_copy=0`, layout valid, `EXPBUF` both planes same inode (size 1,413,120) |
| 2.5-minute soak (`verify6 stream 9000`) | rc=0, delivered 9000, elapsed 149,953 ms, fps 60.02, seq gaps 0, no dma-buf leak (`bufinfo` 743 -> 743) |
| Busy / EBUSY matrix | All expected errnos: open/REQBUFS/QBUF/STREAMON `-EBUSY`, empty DQBUF `-EAGAIN`; counters `busy_err=6 busy_open=1 busy_qbuf=2 busy_stream=1 busy_stage=2` |
| 100 open/close + `kill -9` + slow consumer | Open/close fails=0; kill -9 leaves `opened=0 slots=0 streaming=0`; slow consumer drops `drop_slow +146`, `drop_busy +120`, final `DQBUF -EAGAIN`, no deadlock |
| Refcount fixes | After `tap_expbuf` fix and `cam_smmu_api.c` 3-hunk fix: 0 `fs/file.c:36`, 0 cam-server ABRT, 0 `v4l2-dev.c:438`, 0 `CSLMapBufferHW` |
| PipeWire / portal / Snapshot stream (prototype) | `Video/Source` + `media.role=Camera` accepted; Snapshot linked `[active]`; `PTS_MONOTONIC True`, 0 GStreamer errors, 0 empty-buffer drops; **visual preview and photo save UNVERIFIED** |
| Rollback | Factory module restored, `/dev/video20` gone, old `/dev/video10` chain active and capturing |

## Q&A

**Why did `cam-server` suddenly have many processes/threads?**
`cam-server` is one multi-threaded process, not many processes. `ps -eLf` (or
`top -H`) shows its threads; `pgrep -c -f cam-server` can also match the shell
or wrapper running the command, overcounting by one or more. Measure with
`ps -L -p <pid>` / `ps -o nlwp,rss -p <pid>`, not `pgrep -f`.
Measured RSS in the evidence reports: 252 MB baseline, 644,972 kB old chain
during a long test session, 774-823 MB on the new path. Exact idle/streaming
thread counts and a 314 MB -> 600-800 MB RSS range are not recorded in these
two `log/` directories and remain **UNVERIFIED** here.

**Why is `/dev/video20` missing now?**
The prototype was abandoned and rolled back. `cam_v4l2tap` code was not kept in
the repo and the factory `camera_qcm6490.ko` was restored; only the evidence in
`log/` remains.

**Why did GNOME Snapshot not see `/dev/video20` via WirePlumber?**
PipeWire/WirePlumber in this image cannot expose MPLANE/NV12M V4L2 nodes as
camera `Video/Source`; the portal requires a `Video/Source` node with
`media.role=Camera`, which is why a custom `pw_stream` source was tested.

**Could a custom app still use the idea?**
Only as a prototype: a custom consumer can read `/dev/video20` (MPLANE/NV12M,
2 planes) with `EXPBUF` zero-copy, but it must still repack padded rows for a
linear NV12 consumer and provide an activation path (the tap does not start
CamX). Production use would need re-porting the 8 modified vendor driver files
and maintaining the activator/source daemons.

## Evidence paths

- `log/2026-12-30-camx-v4l2-in-driver/PLAN.md`
- `log/2026-12-30-camx-v4l2-in-driver/impl-plan.md`, `impl-report.md`,
  `impl-report-fix.md`, `impl-report-fix2.md`, `impl-report-fix3.md`,
  `impl-report-fix4.md`, `impl-report-fix5.md`, `impl-report-fix6.md`
- `log/2026-12-30-camx-v4l2-in-driver/verify-report.md`,
  `verify-report2.md`, `verify-report3.md`, `verify-report4.md`,
  `verify-report6.md`, `verify-report7.md`, `verify-report9.md`
- `log/2026-12-30-camx-v4l2-in-driver/solve-plan.md`, `phaseb-spike.md`,
  `pw-source-report.md`, `pw-source-fix-report.md`, `activator-report.md`,
  `ramdump-report.md`, `rollback-report.md`
- Raw evidence: matching `*-evidence*.txt`, `impl-build*.log` in the same dir
- `log/2026-12-29-camx2v4l2-zerocopy/evidence.md`, `evidence-extended.md`,
  `kernel-feasibility.md`, `zerocopy-design.md`

## Open-unverified

- GNOME Snapshot visible preview rendering and photo save: never visually
  confirmed (no screenshot/input injection permission on the board; photo
  directory stayed empty). Only the active PipeWire link and stream-level
  counters/PTS were measured.
- 10-minute soak: only a 2.5-minute (9000-frame) soak was run.
- Activator reconnect after `cam-server` restart takes ~16 s before first
  post-restart frame; exact blocking point not isolated.
- Suspend/resume, multi-reader and deb/systemd packaging for the prototype were
  not implemented or measured.
- `cam-server` idle/streaming thread counts and the 314 MB baseline RSS figure
  are not present in the current evidence logs (UNVERIFIED).
- Latent leak noted in `impl-report-fix6.md`: `cam_mem_util_unmap()` clears
  `buf_handle` before the release callback, so the tap pool may retain a
  dma-buf reference until table cleanup; intentionally left unchanged in the
  minimal fix and not measured as a leak rate.
