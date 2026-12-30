---
name: sdk-faq
description: >-
  Searchable FAQ and lessons-learned knowledge base for this SDK: measured
  troubleshooting conclusions, abandoned approaches and vendor traps, stored as
  entries with an INDEX.md. Use when troubleshooting a past experiment, looking
  for known conclusions / lessons learned, or asking about CamX to V4L2
  zero-copy (cam_v4l2tap, /dev/video20), cam-server crash / ABRT, dma-buf
  imbalanced put, PipeWire / GNOME Snapshot MPLANE or Video/Source issues, or
  where to record a new lesson learned; troubleshooting and FAQ lookups start
  here before re-deriving a previously tested fix. Not for open defects
  (known-issues), writing a new skill (skill-authoring), or build/flash
  procedures (build, flash).
---

# sdk-faq: measured conclusions and lessons learned

A growing FAQ for this SDK. Each entry records what was actually measured on
real hardware, what failed, what was abandoned, and why. It exists so a later
agent does not repeat an expensive investigation.

## How to use it

1. Open [`INDEX.md`](INDEX.md) and find the entry by **symptom**, **error
   string**, or **keyword**.
2. Open the linked file under `entries/`.
3. Read **Deciding facts** first, then the **Symptom to Cause to Fix** table,
   then **What we tried and abandoned** and **Acceptance**.
4. Trust only facts labelled **MEASURED**. Anything marked **UNVERIFIED** is an
   open gap, not a conclusion.
5. Follow the **Evidence paths** to the raw reports under
   `log/<date>-<topic>/` before changing code.

Current entries:

- [camx-v4l2-zerocopy](entries/camx-v4l2-zerocopy.md) — CamX to V4L2
  zero-copy prototype, cam-server dma-buf refcount crashes, GNOME Snapshot /
  PipeWire MPLANE limitations, and why the approach was abandoned and reverted.

## When to add an entry

Add an entry when an investigation produces a reusable, evidence-backed
conclusion, such as:

- a non-obvious root cause or vendor bug found during debugging;
- a failed fix or an approach that was abandoned after measurement;
- a vendor trap, wrong assumption, or hard boundary that cost significant time;
- a feasibility verdict (what works, what does not, and at what cost).

Do **not** add an entry for open defects (use `skills/known-issues/SKILL.md`)
or for general procedures (write or update a normal skill with
`skills/skill-authoring/SKILL.md`).

## How to add an entry

1. Copy [`TEMPLATE.md`](TEMPLATE.md) to `skills/sdk-faq/entries/<slug>.md`.
2. Fill every section. Keep exact error strings, register values, sizes, rates
   and thresholds. Label each claim **MEASURED** or **UNVERIFIED**.
3. Keep raw evidence under `log/<date>-<topic>/` in the repo (reports, commands,
   raw output). Do not edit existing log evidence to make it fit.
4. Add one row to [`INDEX.md`](INDEX.md) with topic, symptom keywords, status
   (`ACTIVE`, `ABANDONED-REVERTED`, or `PROTOTYPE`) and evidence paths.
5. Run `tools/check-skills.sh` from the SDK root and fix every reported error.
   Use the `edit` tool for existing files; do not use bulk text rewriting.

## Inclusion rules

- **Measured only.** If it was not run and observed, mark it **UNVERIFIED**.
  Never present a guess as a conclusion.
- **Record the abandoned path.** Negative results and reverted work are the most
  valuable entries: state why the approach was dropped and what state the
  board/repo was rolled back to.
- **Verbatim symptoms.** Quote the exact error text (for example
  `imbalanced put on file reference count`) so future searches match.
- **English only**, as with all skills in this SDK.
- **No secrets and no personal paths.** Use `$SDK`, `<board>`, `<user>` and
  `log/<date>-<topic>/` instead of home-directory absolute paths, tokens or
  device-unique identifiers.
- **State the lifecycle.** Say whether the code still exists in a repo, was
  removed from the device, or only survives as evidence in `log/`.
- **Keep entries tight.** Tables and short bullets beat prose.

## Entry status vocabulary

| Status | Meaning |
|---|---|
| `ACTIVE` | Current, reusable conclusion or working fix. |
| `PROTOTYPE` | Verified only as a prototype; not productized. |
| `ABANDONED-REVERTED` | Tried and measured, then abandoned; code/config rolled back. |
