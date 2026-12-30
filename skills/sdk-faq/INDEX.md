# sdk-faq index

Find an entry by symptom, error string or keyword. Read `SKILL.md` first for
how to use and extend this FAQ.

| Topic | Symptom keywords | Status | Evidence log |
|---|---|---|---|
| [camx-v4l2-zerocopy](entries/camx-v4l2-zerocopy.md) | cam-server crash / ABRT, `imbalanced put on file reference count`, `fs/file.c:36`, `Failed to import dma_buf fd`, `CSLMapBufferHW`, cam_v4l2tap `/dev/video20`, CamX to V4L2 zero-copy, dma-buf EXPBUF, PipeWire MPLANE / NV12M unsupported, GNOME Snapshot `Camera:OpenPipeWireRemote` stuck, stale frames, `PTS_MONOTONIC False`, cam-server many threads/RSS | ABANDONED-REVERTED (prototype measured; end-to-end zero-copy not achieved) | `log/2026-12-30-camx-v4l2-in-driver/`, `log/2026-12-29-camx2v4l2-zerocopy/` |

## Status legend

- `ACTIVE` — current, reusable conclusion or working fix.
- `PROTOTYPE` — verified only as a prototype, not productized.
- `ABANDONED-REVERTED` — tried and measured, then abandoned and rolled back.

## Adding a row

Copy the table row format above. Put the entry file under `entries/<slug>.md`,
link it from the Topic column, list the exact error strings and symptoms a
future agent would search for, set the status, and point to the `log/` evidence
directory. Then run `tools/check-skills.sh`.
