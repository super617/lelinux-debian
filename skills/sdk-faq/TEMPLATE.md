# FAQ entry template

Copy this file to `entries/<slug>.md`, replace the placeholders, keep every
section, and mark each statement **MEASURED** or **UNVERIFIED**. Add a row to
`INDEX.md` and run `tools/check-skills.sh`.

---

# <Title: what problem this answers>

- **Status:** `ACTIVE` | `PROTOTYPE` | `ABANDONED-REVERTED`
- **Date:** <YYYY-MM-DD>
- **Scope / lifecycle:** <what this covers; whether code still exists or was
  rolled back; where evidence lives>

## Scope

<One short paragraph: what this entry answers and what it deliberately does
not cover.>

## Deciding facts

<The few measured facts that change the whole approach. Use a table with a
**Fact** and **Value (label)** column. Put exact values, formats, sizes, node
names and error strings here.>

| Fact | Value |
|---|---|
| ... | ... |

## Symptom -> Cause -> Fix

<One row per observed failure. Quote the exact symptom/error string. State the
verified fix and its evidence path.>

| Symptom (verbatim) | Root cause | Fix / workaround |
|---|---|---|
| ... | ... | ... |

## What we tried and abandoned

<Approaches that failed or were rolled back, with measured results and the
reason for abandoning them. Include feasibility conclusions (copy count, CPU,
daemons, maintenance cost) and the final rollback state.>

## Acceptance

<Command or check -> expected measured value. Only include checks that were
actually run; mark the rest under Open-unverified.>

| Check | Measured result |
|---|---|
| ... | ... |

## Evidence paths

- `log/<date>-<topic>/<report>.md`
- `log/<date>-<topic>/<raw-evidence>.txt`

## Open-unverified

- <What was not measured or not reproduced; say so explicitly.>

---

## Checklist: how to capture a similar lesson later

- [ ] State the symptom exactly as it appeared (error text, log line, trace).
- [ ] Record the root cause with file/line or register evidence.
- [ ] Show the minimal fix and how it was verified on hardware.
- [ ] List failed attempts and why each was rejected; do not hide dead ends.
- [ ] Record measured numbers (rates, sizes, CPU, RSS, counts), not impressions.
- [ ] State the final rollback/cleanup state and whether code still exists.
- [ ] Mark everything not measured as **UNVERIFIED**.
- [ ] Remove secrets and personal absolute paths (`$SDK`, `<board>`,
      `log/<date>-<topic>/`).
- [ ] Write in English; keep it short and table-driven.
- [ ] Update `INDEX.md` with symptom keywords.
- [ ] Run `tools/check-skills.sh` and confirm 0 errors.
