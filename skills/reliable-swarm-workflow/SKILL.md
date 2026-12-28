---
name: reliable-swarm-workflow
description: >-
  Domain-agnostic workflow for reliable multi-agent (swarm) collaboration and
  acceptance verification: splitting multi-step work, writing contracts,
  delegating with disjoint ownership, independent review and consensus,
  mandatory acceptance gates, failed-fix rework loops, model/cost assignment
  across roles, and handling stalled or stale tasks. Use when a task spans
  multiple files or modules, needs parallel agents or delegation, requires
  review/acceptance before claiming success, investigates a regression or failed
  fix, asks which model or capability tier to use for implementation or review,
  compares a cheap worker with a strong reviewer, or needs a verified handoff
  report. Not for trivial one-line answers or a single obvious typo fix where
  swarm overhead buys nothing.
---

# reliable-swarm-workflow

A reusable, domain-agnostic process for delivering engineering work with
multiple agents (a "swarm") and proving the result before calling it done. It
applies to software changes, configuration, investigations, documentation and
shared test rigs alike.

This skill deliberately does **not** cover tool-specific setup, a particular
repository's build commands, or any external account or device. Substitute the
project's own real commands wherever a command is shown.

## When to use / when not to use

Use it when at least one of these holds:

- The task spans multiple files, modules, services or artifacts.
- Parallel workers or an independent reviewer would reduce risk or time.
- A change must pass review and reproducible verification before acceptance.
- The work is an investigation: a regression, a failed fix, or unexplained
  behavior needing evidence and controlled A/B comparison.
- You need a handoff report that clearly separates verified from unverified.

Skip the full swarm for trivial work: a single clear answer, a one-line
question, or an obvious typo fix. Do the minimal check and answer. When unsure,
ask "would an independent reviewer change the outcome?" If no, skip.

## Companion swarm plugin (optional)

The workflow works with any agent or multi-agent tool. For Pi, the optional
companion plugin `@tmustier/pi-agent-teams` adds teammate sessions, a shared
task list, messaging, and `/swarm`. It was tested with version 0.5.5.

Install and verify:

```sh
pi install npm:@tmustier/pi-agent-teams
# then in a Pi session:
/team id        # confirms the plugin is loaded
/swarm <task>   # let the agent spawn and coordinate a team
```

Agents also get the `teams` tool for spawning teammates, assigning tasks,
messaging, and lifecycle control. If the plugin is unavailable, use the same
workflow with a single agent plus an independent reviewer/verifier, and state
that limitation in the handoff report.

## Workflow overview

```
assess & split -> contract -> delegate -> execute -> independent verify/review
      -> accept or rework -> report & handoff
                 ^                 |
                 +---- rework <----+  (failed fix loop)
```

Scale the team to risk:

| Risk / size | Shape |
|---|---|
| small, single file | 1 worker + 1 reviewer (the lead may review) |
| multi-file feature | lead + 2-4 workers on disjoint units + reviewer |
| high-risk / shared target | lead + single owner per shared resource + independent verifier |

The lead owns the contract, reviews diffs, reruns key checks and reports. The
lead does not silently implement worker-owned changes.

## Task split and ownership

Divide the work into units that are independently verifiable and have clearly
disjoint write ownership.

1. **List the units** with one-line deliverables and the check each one must
   pass.
2. **Assign ownership by file or resource, never by topic.** Two workers must
   never be allowed to write the same file or shared resource at once.
3. **Choose an isolation mode** per unit: separate git worktree/branch, a
   copy of the tree, or a shared workspace with strict disjoint files. State
   which mode applies so nobody collides.
4. **Mark read-only roles.** Analysts who only read code/logs must be told
   explicitly "read-only, do not modify any file".
5. **Order dependencies.** If unit B consumes unit A's output, run A first or
   freeze the interface both agree on before starting.
6. **Single-writer rule for shared resources.** A physical device, shared test
   rig, control channel, build cache or shared dataset has exactly one owner at
   a time. Everyone else gets "read-only, no access".
7. **Stale-task hygiene.** Before a new round, close obsolete pending or
   in-progress tasks and confirm the worker picked up the *new* task, not an
   older queued one. If in doubt, stop and respawn.

## Contract and lead responsibilities

Before delegating, write a short plan capturing:

- **Goal** and **explicit non-goals** (e.g. "read-only, no commit").
- **Interfaces**: shared names, formats, function signatures, file locations.
- **File ownership** per worker, and files/actions forbidden to each.
- **Acceptance criteria**: exact commands, expected outputs and thresholds.
- **Stop conditions** and risk/rollback plan.
- **Budget** per worker (tool-call cap or time box).
- **Final report format** expected from each worker.

The lead:

- investigates enough to write a correct contract before splitting;
- writes the contract itself so workers cannot diverge;
- reviews every diff and reruns the key verification commands personally;
- records any change to the plan when it happens, rather than quietly drifting;
- never claims a result it did not observe or rerun.

## Delegation packet

Every delegated task text contains, in order:

1. **Goal and non-goals** (one short paragraph).
2. **Owned files** and **forbidden files/actions**.
3. **Read-first references**: exact files, logs, specifications or commands to
   read so the worker does not rediscover context.
4. **Environment / model / tool** assumptions if relevant; include the
   recorded default or user-specified model/tier (do not re-ask if a standing
   default is already recorded).
5. **Deliverables**: exact file locations or artifacts.
6. **Verification commands** with expected results and pass thresholds, and the
   exact stop condition if a check fails.
7. **Budget and stop rule**: max tool calls; when reached, stop investigating
   and report what is already known.
8. **Final message limit**: e.g. "under 200 words with file locations and a
   verified/unverified split".

After spawning:

- confirm the task is assigned and actually active;
- watch progress, not just the initial acknowledgement;
- nudge a worker that goes idle without completing;
- verify the delivered files exist before trusting the text summary.

## Execution and reliability rules

Workers and leads follow the same discipline:

- **Investigate before changing.** Read the relevant source, logs or docs first.
- **Reproduce a baseline.** Record the failing or current behavior before
  editing, and freeze inputs/artifacts/versions so comparisons are valid.
- **Evidence before claims.** A statement is only "verified" when a command you
  or the reviewer can rerun shows it. Mark everything else "unverified".
- **One variable at a time.** When diagnosing, change a single factor and keep
  all else fixed.
- **Small reversible steps.** Prefer a copy, git branch, stash or patch you can
  revert; know how to undo each step before taking it.
- **Surgical edits.** Use targeted edits with unique context. Never rewrite
  files with bulk scripts; they silently delete neighboring logic.
- **Preserve existing behavior.** Keep unrelated behavior, comments and bug
  fixes intact; check the full diff, not just your added lines.
- **Stop on the first new failure or contamination.** Do not continue a long
  run or a build further after a new unexpected error. Save the evidence.
- **No hiding failures.** Never omit a failed command, a warning, or a step you
  did not run. No silencing output with broad filters.
- **Bounded reads.** Inspect large logs in chunks rather than repeatedly reading
  them whole; cap loops and allocations.
- **No secrets in output.** Keep credentials, account identifiers and private
  locations out of code, logs and reports.

## Independent review and consensus

Review is a two-way evidence exchange, not a rubber stamp.

- The reviewer reads the **raw diff, source and evidence**, not only the
  worker's summary. If only a summary is available, do not accept.
- The reviewer raises concrete, testable claims: `file:line`, observed
  behavior, log excerpt, and a hypothesis.
- The author responds independently first: agree or refute each point with
  evidence, state uncertainty, and may challenge the reviewer.
- Re-check and align. If both sides still disagree, run the smallest decisive
  check rather than settling by rank.
- **Consensus before closing an item.** Record issue, both sides' evidence,
  agreed action and what remains unverified. Unresolved items are marked
  BLOCKED/OPEN, not PASS or "fixed".
- An independent verifier reruns tests/checks from a documented command and
  inspects actual artifacts (e.g. checksums via `sha256sum`, mtimes, contents).
- Distinguish three states for every item: **verified**, **tested with a stated
  caveat**, and **unverified**.

Treat invalid review as a failure: a review that only says "looks good",
ignores the diff, accepts an unrun test, or dismisses a claim without evidence
must be rejected and redone.

## Acceptance gates (mandatory)

Run these in order; do not skip because a worker said "passed":

1. **State / ownership check**: `git status --short`; list every modified and
   untracked file; confirm disjoint ownership and no unintended edits.
2. **Full diff review**: read every changed source/script/config file, not
   only the summary; check for regressions, leftover debug code, unverified
   assumptions and preserved prior fixes.
3. **Independent build / test / lint**: rerun from the documented command,
   yourself, and record warnings and errors; gate on the project's real
   warning/error policy. Run appropriate syntax checks for scripts/configs.
4. **Evidence audit**: recompute key metrics and verify artifact identity
   (checksums, timestamps, sizes) against the raw data, not the worker's prose.
5. **Functional and regression checks**: exercise the user-visible or
   contract-facing behavior plus the previously working cases.
6. **Failure / rollback check**: confirm failure modes surface clearly and the
   change can be reverted cleanly.
7. **Review consensus**: every material review point closed or explicitly
   OPEN/BLOCKED.
8. **Only then accept**, and only commit/push/merge if the user authorized it
   or it was part of the stated task.

If any gate fails, send exact failing evidence (`file:line`, command, expected
result) back to the owner and rerun the gates after the fix.

## Failed-fix and disagreement loop

When a change has no expected effect, makes things worse, or fails acceptance:

1. **Stop stacking edits.** Do not add another speculative change on top.
2. **Return raw before/after evidence** and the exact test conditions to the
   author.
3. **Author diagnoses** with evidence and proposes: keep, refine, revert, or
   run one decisive check. Both sides agree before editing again.
4. **Two failed rounds in the same direction** means the hypothesis or the
   measurement is wrong: change the hypothesis or the measurement. Do not
   iterate blindly in code.
5. **Revert cleanly or mark experimental.** Record the failed attempt (what was
   tried, the measured result, why rejected).
6. **Reopen closed items** whenever new data contradicts a previous conclusion.

The lead does not silently revert, patch around, or declare "fixed" without a
re-run.

## Swarm topology and communication

- Typical roles: **lead** (plan, review, verify), **workers** (one unit each),
  **reviewer/verifier** (independent), optional **read-only analysts**.
- Track every task with an id and state (pending, active, done, cancelled).
- Communications should be short and evidence-first; use direct messages for
  normal discussion and interrupt/steer only for a stalled or wrong-direction
  worker.
- **Stalled worker**: check its status and recent activity. If it is waiting on
  a long command, keep waiting. If no activity for several minutes, nudge it to
  report and finish; if still stuck, stop and respawn with a tighter task.
  Preserve any partial artifacts, which are still evidence.
- **No overlapping writes** and no "helper" edits outside ownership.
- Match language to the user, but keep code, comments and committed documents
  in the repository's required language (here: English).

## Model capability/cost routing

Provider- and vendor-agnostic. Substitute concrete models, prices and budgets
from your orchestration environment; do not hardcode vendor names or prices.

**Model preference rule: ask once, record the default, then reuse it.**
The user may set a standing default model (for this environment:
`local/deepseek-v4.1-flash-1214`). Once recorded, use it for subsequent task
assignments, reviewers, respawns, and escalations without re-asking every
time. Ask about the model only when no default has been recorded yet, when the
user explicitly names a different model for a task, or when the default model
is unavailable. Record the actual model in the delegation packet and report;
do not silently swap it.

Pick a tier from task risk x uncertainty x blast radius weighed against cost.
Match model strength to the job, not to habit.

| Task class | Tier | Typical role | Verification requirement |
|---|---|---|---|
| Trivial docs, single-line, mechanical bounded edits/tests | Low-cost fast worker | Bulk execution | Deterministic checks or lead spot check |
| Bounded implementation, refactor, tests, focused investigation | Mid-tier worker | Implementation worker | Targeted tests + independent review |
| Contract/architecture design, ambiguous root-cause, security/concurrency, failed-fix diagnosis, conflict adjudication, high-risk acceptance | Strongest reasoning model | Lead / reviewer / verifier | Fresh-context independent review + reproducible checks |
| Bulk read-only recon, log extraction, summarization | Low-cost fast worker | Analyst (read-only) | Raw evidence verified by lead/verifier |

A strong design may be executed by cheaper workers once subtasks are
well-specified and independently checked.

Principles:

- **Cheapest never owns final acceptance for high-risk work.** Acceptance
  gates stay with a reviewer whose capability is at least the risk level; a
  cheap model cannot waive them. Irreversible or high-blast-radius decisions
  need the strongest model or a human.
- **Authorship separation and reviewer independence.** The reviewer uses a
  fresh context and, when feasible, a different model/family from the worker
  to reduce shared blind spots. Same-model review is acceptable only with a
  fresh context plus deterministic tests, never as the sole gate for high-risk
  changes.
- **Match model to task.** Strongest reasoning for planning, architecture,
  hard diagnosis and acceptance; balanced coding model for bounded
  implementation; fast low-cost for mechanical and recon work. Verify the
  chosen model supports required tool use, context size and code reasoning
  before delegating.
- **Record routing in reports.** State provider, model and version (plus cost
  or budget when known) for each role, and state model/version in any AI
  report that relies on the output.
- **Use per-task selection when available.** Use the orchestration tool's
  per-task model override or spawn model option when supported; otherwise pick
  per session/role and state which model each worker and reviewer ran on.
- **Escalate on triggers rather than retrying the same cheap model:** two
  failed rounds, stall, budget hit, ownership-boundary violation, reported
  uncertainty, security or broad blast radius, or reviewer disagreement.
- **Bound cost explicitly.** Give each worker a token/tool/time cap, track
  budget hits and stop at the cap. Reserve strong models for contracts,
  high-risk review, hard failures and decisive A/B checks; delegate bulk work
  to cheaper models. Never trade correctness in acceptance or security gates
  for savings.

## Optional external side effects (generic safety)

When a task may perform an external action on an account, device or remote
service — anything with a real-world effect — apply these safeguards briefly:

- Obtain explicit approval from the user for the exact action.
- Identify the exact target and current state before acting; verify the state
  after acting.
- Act on one authorized target at a time; no bulk calls, no guessing.
- Stop on ambiguity or unexpected state and report instead of retrying blindly.
- Keep credentials and account configuration outside the repository, logs and
  skills; reference them only through the environment or an external secret
  store.

## Compact domain examples

### Example 1: software feature across modules

Goal: add a validated config field used by a parser and a reporting module.
Split into: worker A (parser, owns `parser.py`), worker B (report, owns
`report.py`), reviewer (runs unit tests + a small end-to-end fixture). Contract
freezes the field name and schema. Gates: `git status --short`, full diff read,
tests from the documented command, fixture output contains the new field, old
reports still render. Accept only after both units pass and consensus is
recorded.

### Example 2: bug / regression investigation

Goal: find why an operation worked before a change and fails now. Reproduce on
a known-good baseline, record version/commit/checksum, then isolate one
variable at a time across the suspect change, keeping a control run. Evidence is
raw logs and measured outputs. A proposed fix is accepted only after the failing
case passes, prior working cases still pass, and an independent reviewer
recomputes the key metric.

### Example 3: shared hardware / soak run (brief)

Goal: run a repeated stress or soak check on one physical target. The target is
a single-writer resource: one owner controls it, others are read-only. The owner
sets up and freezes the baseline, captures raw artifacts to disk incrementally,
stops on the first unexpected reset or new error signature, restores normal
state, and reports raw locations plus measured values. Partial data after a
failure is evidence, not a pass.

## Acceptance checklist and final report template

Checklist (command -> expected):

| Check | Command | Expected |
|---|---|---|
| State | `git status --short` | only owned files changed |
| Diff | `git diff` | reviewed line by line, no unintended edits |
| Build / tests | project's documented command | 0 errors; warnings within policy |
| Artifacts | `sha256sum <artifact>` | matches recorded identity |
| Regression | existing test suite / cases | previously passing cases still pass |

Final report template:

```
Scope: <goal and boundaries>
Changed / created files: <locations>
Checks rerun: <command -> result>   (who ran each)
Evidence locations: <raw logs / artifacts / measured values>
Verified: <items with reproducible proof>
Unverified / caveats: <items not run, assumptions, limits>
Residual risks: <known risks and rollback method>
Review: <issue -> lead evidence -> author response -> verdict>
Models used: <role -> provider/model/version, cost/budget when known>
```

## What this skill does not guarantee

- Passing review and tests cannot prove the absence of all defects; they reduce
  risk in proportion to coverage.
- Any check not explicitly run is marked unverified; do not infer it from a
  worker summary or a related test.
- Assumptions about the environment, versions or tooling must be stated, not
  assumed silently.
