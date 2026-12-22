# Agent mechanisms: sub-agent, swarm, Multica

How one worker is spawned and driven, how many workers are coordinated into a
team, and how the separate Multica platform sits next to both. Every claim is
labelled:

- **[implemented]** — read out of the installed code or reproduced with the
  command quoted next to it, on this host;
- **[proposed]** — a design, not built, not measured;
- **[unverified]** — known only from help text or counts, never exercised.

Scope: collaboration mechanics only. Board facts, builds and flashing stay in
`AGENTS.md` and `skills/`. This is not a cloud service: the swarm is local
processes on one developer machine, and the Multica side is a local self-hosted
stack.

Parts: **[I](#part-i--the-sub-agent-mechanism-one-worker)** one sub-agent,
**[II](#part-ii--the-swarm-mechanism-many-workers)** the swarm,
**[III](#part-iii--multica-the-platform-layer)** Multica, and the
[bridge](#35-bridge-topology-proposed) between them.

---

## Part I — the sub-agent mechanism (one worker)

### 1.1 What a sub-agent is [implemented]

A teammate is not a thread or a tool call: it is a **separate `pi` process**
started in RPC mode, one per teammate, long-lived across tasks.

| Fact | Evidence |
|---|---|
| Spawned as `pi --mode rpc`, JSONL requests on stdin, events on stdout, stderr captured per member | `extensions/teams/teammate-rpc.ts`, `start()` → `spawn("pi", ["--mode", "rpc", ...args])` |
| Not a single-shot call: the process stays up, picks up work from the shared task list, idles when empty | worker loop in `extensions/teams/worker.ts` |
| Its session file lives in the team directory, not in the user's session list root | `--session-dir <teamsRoot>/<teamId>/sessions`, named `pi agent teams - teammate <name>` |
| Only the teams extension is loaded into the child | `--no-extensions -e <teams extension entry>` |
| Tool surface is narrowed to the built-in set the leader has active | `--tools read,bash,edit,write,grep,find,ls` (intersection), so no MCP or other extension tools inside a teammate |
| Team directory layout | `<teamsRoot>/<teamId>/{config.json,tasks/<taskListId>/,mailboxes/,sessions/,worktrees/}`; default root `~/.pi/agent/teams` |

### 1.2 Spawn: exact command surface [implemented]

```
pi --mode rpc \
   [--session <leader session file>]              # branch context only
   --session-dir <teamsRoot>/<teamId>/sessions \
   --tools read,grep,find,ls,bash,edit,write      # leader's active ∩ built-in
   [--provider <p>] [--model <m>]                 # only when overridden
   --thinking <off|minimal|low|medium|high|xhigh> \
   --no-extensions -e <teams extension entry> \
   --append-system-prompt "You are teammate '<name>'. You collaborate with the team leader. Prefer working from the shared task list."

env: PI_TEAMS_WORKER=1
     PI_TEAMS_TEAM_ID=<teamId>
     PI_TEAMS_TASK_LIST_ID=<taskListId>
     PI_TEAMS_AGENT_NAME=<name>
     PI_TEAMS_LEAD_NAME=team-lead
     PI_TEAMS_STYLE=<normal|soviet|pirate|custom>
     PI_TEAMS_AUTO_CLAIM=1|0
     PI_TEAMS_PLAN_REQUIRED=1                  # plan mode only
cwd: leader cwd (shared) | <teamsRoot>/<teamId>/worktrees/<name> (worktree)
```

The child is given ~120 ms to boot before the leader treats it as `idle`;
`leader.ts` then renames its session over RPC and also drops a
`set_session_name` mailbox message so manually started workers get the same
label.

```mermaid
sequenceDiagram
  autonumber
  participant L as Leader pi process
  participant R as RPC client (parent)
  participant C as Child pi (--mode rpc)
  participant FS as Team dir (files)

  L->>L: resolve model/thinking/tools, create worktree if asked
  L->>R: start(cwd, env PI_TEAMS_WORKER and friends, args)
  R->>C: spawn pi --mode rpc ... --no-extensions -e teams
  C->>C: session_start
  C->>FS: upsert member status=online (config.json)
  C->>FS: if plan mode, restrict tools to read/grep/find/ls
  C->>FS: idle_notification (no work yet)
  C->>FS: poll loop, every 350-550 ms
  L->>R: setSessionName("pi agent teams - teammate NAME")
  R->>C: RPC set_session_name
  L->>FS: mailbox set_session_name (for manual workers)
```

### 1.3 Three independent spawn choices [implemented]

| Choice | Values | Effect |
|---|---|---|
| Context | `fresh` (default) | child starts with an empty conversation |
| | `branch` | child is given `--session <leader session file>`, i.e. a clone of the leader's context |
| Workspace | `shared` (default) | child cwd = leader cwd, same git working tree |
| | `worktree` | per-agent git worktree under `<teamDir>/worktrees/<name>` plus a branch, cleaned up on session shutdown / `/team cleanup` |
| Governance | normal | full toolset from the first turn |
| | `plan` | `PI_TEAMS_PLAN_REQUIRED=1`: tools cut to `read,grep,find,ls` (no `bash`, no `edit`, no `write`) until the leader sends `plan_approved` |

Model and thinking level are layered per teammate: inherit the leader's model
unless overridden, then validate `<provider>/<modelId>` with
`model_policy_check` before spawning. In this project teammates are deliberately
run on a cheap local model (`local/deepseek-flash`), the leader on the strong one.

```mermaid
flowchart LR
  S["member_spawn / delegate"] --> CTX{"contextMode"}
  CTX -->|fresh| F1["empty conversation"]
  CTX -->|branch| F2["--session leader-session.jsonl<br/>clone of leader context"]
  F1 --> WS{"workspaceMode"}
  F2 --> WS
  WS -->|shared| W1["cwd = leader cwd<br/>one working tree, one writer per board"]
  WS -->|worktree| W2["git worktree + branch<br/>per teammate, auto-cleaned"]
  W1 --> PL{"planRequired"}
  W2 --> PL
  PL -->|no| G1["full toolset"]
  PL -->|yes| G2["read,grep,find,ls only<br/>plan_approval_request -> plan_approve"]
  G1 --> M["model: inherit leader<br/>or provider/modelId override<br/>+ thinking level"]
  G2 --> M
```

### 1.4 The worker loop [implemented]

The child runs a headless loop in `worker.ts`. Each pass, when the agent is not
streaming and holds no task, it works through priorities in this order:

1. **assigned tasks** — a `task_assignment` message queued a task ID; the worker
   re-reads the task from disk, skips it while `blockedBy` is non-empty
   (re-queued), moves `pending` → `in_progress`, prompts itself;
2. **pending DMs** — batched, then delivered as one user message;
3. **auto-claim** — `claimNextAvailableTask` takes the first unassigned,
   unblocked task (randomised delay to stop one fast worker hogging the list,
   skipped when `PI_TEAMS_AUTO_CLAIM=0`).

Then it sleeps `350 + rand(0..200)` ms and polls again; the jitter exists so
workers do not stampede the same task file. A worker that finishes without work
sends `idle_notification`.

```mermaid
stateDiagram-v2
  [*] --> Booting: child pi --mode rpc
  Booting --> Idle: session_start, member online, idle_notification
  Idle --> Working: assigned task / DM / auto-claim
  Working --> PlanWait: plan mode, agent_end without approval
  PlanWait --> Working: plan_approved (tools restored)
  PlanWait --> PlanWait: plan_rejected (feedback, revise)
  Working --> Idle: task completed + idle_notification
  Working --> Idle: aborted (task reset to pending, owner kept)
  Idle --> ShutdownBusy: shutdown_request
  Working --> ShutdownBusy: shutdown_request
  ShutdownBusy --> Idle: rejected while a task is in flight
  ShutdownBusy --> [*]: approved, unassign tasks, member offline
  Working --> [*]: SIGTERM/SIGKILL, tasks unassigned by leader
```

Notes that matter operationally:

- a **busy worker rejects shutdown** (`shutdown_rejected`); only
  `member_kill` is unconditional;
- on `agent_end` a plan-mode worker sends `plan_approval_request` with the last
  assistant text and **keeps the task open** — no completion, no idle notice;
- an urgent DM is delivered as a **steer** and interrupts the running turn;
  ordinary DMs queue for idle;
- abort resets the task to `pending` but keeps the owner, so it does not bounce
  straight back through auto-claim;
- crash/close triggers leader-side `unassignTasksForAgent` and
  `member status=offline` with the exit code recorded.

### 1.5 What a sub-agent cannot do [implemented]

| Constraint | Why |
|---|---|
| No MCP / no extension tools besides teams | `--no-extensions -e <teams>`: a teammate cannot call an MCP bridge (Multica, `rea`) or a custom extension tool |
| No leader-only actions | `delegate`, `task_*`, `member_*`, `hooks_policy_*`, `model_policy_*`, `team_done` are leader-side actions of the `teams` tool |
| No credentials | nothing enforces it, but the spawn surface passes no PAT and §7 keeps secrets out of the child env |
| No authority to declare success | a worker writes `metadata.result`; the acceptance verdict is the leader re-running the check |

---

## Part II — the swarm mechanism (many workers)

### 2.1 Components [implemented]

```mermaid
flowchart TB
  U["Human user<br/>requirements, go/no-go on build and flash"]
  L["Leader session<br/>contract, dispatch, review, verification"]
  subgraph Store["Team directory (files, no server)"]
    T["tasks/&lt;taskListId&gt;/&lt;id&gt;.json<br/>status, owner, blocks, blockedBy, metadata.result"]
    M["mailboxes/{team,taskListId}/inboxes/&lt;member&gt;.json<br/>DM, broadcast, urgent steer, plan req"]
    C["config.json<br/>members, roles, status, style, hooks policy"]
  end
  RPC["RPC channel per child<br/>spawn, steer, kill, set_session_name"]
  subgraph W["Child pi processes (cheap model)"]
    W1["teammate A<br/>board owner"]
    W2["teammate B<br/>board owner"]
    W3["plan-mode teammate<br/>read-only until approved"]
  end
  G["SDK git tree / worktrees<br/>one writer per board"]
  B["Board under test<br/>build, flash, serial"]
  E["log/&lt;date&gt;-&lt;topic&gt;/<br/>commands, raw output, README.txt"]

  U -->|goal| L
  L -->|delegate, assign, deps| T
  L -->|DM, broadcast, urgent| M
  L -->|spawn, steer, kill, approve| RPC
  RPC --> W1
  RPC --> W2
  RPC --> W3
  W1 -->|claim, status, result| T
  W2 --> T
  W3 --> T
  W -->|read/write| G
  G -->|build + flash, serialised, human-approved| B
  B -->|measured output| E
  W -->|report + evidence path| E
  E -->|leader re-runs the check| L
  L -->|verdict, commit| G
  L -->|status, blockers| U
```

Key invariants: the leader is the only writer of task ownership and of the
verdict; the task store is the single source of truth for state; a teammate's
prose report is never accepted as proof — the leader re-runs the command and
reads `log/`.

### 2.2 Task store and state machine [implemented]

One JSON file per task under `tasks/<taskListId>/`, plus `.highwatermark` for the
next ID. Fields: `id`, `subject`, `description`, `owner`, `status`, `blocks`,
`blockedBy`, `metadata.result`, `revision`.

```mermaid
stateDiagram-v2
  [*] --> pending: task_add / delegate
  pending --> blocked: blockedBy non-empty
  blocked --> pending: deps completed
  pending --> in_progress: owner claims (assigned or auto-claim)
  in_progress --> completed: metadata.result written
  completed --> in_progress: hook reopen, capped by hookMaxReopensPerTask
  in_progress --> pending: abort, or crash unassign
  completed --> [*]: leader accepted and landed
  note right of completed
    "completed" means the worker finished,
    not that the work was accepted:
    review is the leader's separate act
  end note
```

Only three statuses exist. Blocking, review and reopen are expressed by
transitions the leader and the hooks perform, not by extra states.

### 2.3 Message protocol [implemented]

| Type | Direction | Purpose |
|---|---|---|
| `task_assignment` | leader → teammate | a task is yours |
| `idle_notification` | teammate → leader | finished, nothing left (carries completed task id and status) |
| `shutdown_request` / `approved` / `rejected` | leader ⇄ teammate | graceful stop; rejected while busy |
| `plan_approval_request` / `approved` / `rejected` | teammate ⇄ leader | plan gate (rejection carries feedback) |
| `peer_dm_sent` | teammate → leader | CC when one worker DMs another |
| `set_session_name` | leader → teammate | keep naming consistent for manual workers |

Two namespaces: `team` (DM, broadcast, lifecycle, plan) and the task-list id
(assignments). An urgent message is not a queue entry — it is applied as a
steering message to the running turn.

### 2.4 Dispatch, fairness and liveness [implemented]

| Property | Mechanism |
|---|---|
| One owner per task | claim is guarded by a file lock (`fs-lock.ts`) and `checkAgentBusy`, so two workers cannot take the same task |
| Dependencies respected | assigned tasks are re-queued while `blockedBy` is non-empty, and auto-claim only takes unblocked tasks |
| Fairness | per-claim randomised delay plus poll jitter; no central scheduler |
| Crash handling | child close ⇒ unassign that agent's tasks, status `offline`, exit code in metadata; the leader reassigns |
| Stall detection | a streaming worker with no event for `PI_TEAMS_STALL_THRESHOLD_MS` (default 300000) is flagged `stalled` |
| Orphans | `member_prune` marks stale workers offline; `/team cleanup|gc` removes directories, worktrees and branches |

### 2.5 Quality gate: leader-side hooks [implemented, off by default]

Hook scripts (`on_idle`, `on_task_completed`, `on_task_failed`) as `.js/.mjs/.sh`
run in the **leader's** cwd with a versioned JSON context
(`PI_TEAMS_HOOK_CONTEXT_JSON`), enabled only when `PI_TEAMS_HOOKS_ENABLED=1`.

| Policy | Failure behaviour |
|---|---|
| `warn` (default) | notify and annotate task metadata |
| `followup` | create a remediation task, owned per `hookFollowupOwner` (`member` default, `lead`, `none`) |
| `reopen` | task back to `pending`, downstream deps re-blocked |
| `reopen_followup` | both, capped by `hookMaxReopensPerTask` (default 3, `0` disables) |

Policy can be read and changed at runtime with `hooks_policy_get` /
`hooks_policy_set`, and team-level values in `config.json` override env defaults.

### 2.6 Governance and observability [implemented]

| Control | Effect |
|---|---|
| delegate mode (`/team delegate on`) | leader restricted to coordination — bash/edit/write blocked, all implementation forced through teammates |
| plan approval | as §1.3; approve/reject with feedback |
| model policy | `model_policy_get`, `model_policy_check`; inheritance is leader model unless overridden |
| UI style | `normal`, `soviet`, `pirate`, custom JSON styles under `_styles/`; only labels change |
| visibility | `/team panel`, `/team list`, `member_status` (activity, stall suspicion, tokens, last message summary) |
| team portability | `/team attach <teamId>` claims an existing team dir from another session, `/team detach` returns |

### 2.7 End-to-end flow [implemented]

```mermaid
sequenceDiagram
  autonumber
  participant U as User
  participant L as Leader
  participant T as Task store
  participant M as Mailbox / RPC
  participant W as Teammate
  participant G as Git tree / board
  participant E as log/ evidence

  U->>L: goal, constraints, approval gates
  L->>L: read skills, write contract (PLAN.md, interfaces)
  L->>T: create tasks, deps, assign owners
  L->>M: delegate (spawn fresh|branch, shared|worktree, model)
  M->>W: task_assignment
  W->>T: claim, status = in_progress
  W->>G: implement
  alt decision needed or blocked
    W->>L: DM (urgent only when time-critical)
    L->>M: steer / broadcast correction
  end
  W->>E: commands, raw output, README.txt
  W->>T: status = completed, metadata.result
  W->>M: idle_notification
  L->>E: re-run the check, read evidence
  alt defect
    L->>T: reopen (policy reopen_followup, capped)
    L->>M: feedback to follow-up owner
  else acceptable
    L->>G: review diff, commit
    L->>U: report + evidence path
  end
```

### 2.8 Division of labour as practised in this SDK [implemented]

- the leader writes the contract, reviews every diff, runs the verification and
  reports; teammates implement;
- sub-agents run on `local/deepseek-flash`, the leader on the strong model;
- one board directory = one owner at a time; boards are the scarce resource;
- the build is a single serialised resource guarded by a lock, never two builds;
- evidence goes to `log/<date>-<topic>/README.txt`, not into code comments;
- no teammate declares success for hardware work.

---

## Part III — Multica (the platform layer)

### 3.1 What runs on this host [implemented, measured]

| Fact | Evidence |
|---|---|
| CLI `multica 0.16.0` (commit `122478446`, go1.27.5, linux/amd64) | `multica --version` |
| Local daemon running, uptime days | `multica daemon status` → `Daemon: running (pid 2987064, uptime 101h)` |
| Daemon detected agent CLIs | `Agents: hermes, pi`; `Workspaces: 1` |
| Self-hosted containers | `docker ps` → `multica-backend-1`, `multica-frontend-1`, `multica-postgres-1` (`pgvector/pgvector:pg17`) |
| Registered runtimes | `multica runtime list` → 3, all `local`, all `online` (hermes 1, pi 2 across two hosts) |
| Agents | `multica agent list` → 2 (`pi`, `pi-HF-D-ST-002276`) |
| Squads | `multica squad list` → none |
| Workflows | `multica workflow list` → `Default`, 7 steps, no project bound |
| Issue statuses | `backlog todo in_progress in_review blocked done cancelled` (`multica issue-status list`) |
| State on disk | `~/.multica/{config.json,daemon.*,profiles/,server/,pi-sessions/}`; PAT `mul_...` mode 0600 |

Object model: `workspace` → `project` → `issue` (sub-issues, `--blocked-by`,
`--stage`, `--parent`) plus `agent`, `runtime`, `squad` (leader + members),
`workflow` / `issue-status`, `autopilot` (schedule or webhook), `inbox`, `chat`,
`doc`, `repo`, `skill`, `attachment`. CLI groups: `agent autopilot chat doc inbox
issue issue-status label project property quick-action repo skill squad view
workflow workspace` and runtime-side `daemon environment mcp runtime`.
`multica mcp` is a stdio MCP bridge that forwards JSON-RPC to the server `/mcp`.

### 3.2 Execution model [implemented per help/counts, run-level details unverified]

```mermaid
flowchart LR
  subgraph Host["Developer / server host"]
    D["daemon<br/>one runtime per detected agent CLI"]
    RT["runtime (local)<br/>provider: pi / hermes"]
    AG["agent<br/>bound to a runtime"]
    WS["isolated workspace dir<br/>per run"]
  end
  SRV["Multica server<br/>issues, projects, workflows, squads"]
  DB[("Postgres + pgvector")]
  WEB["Web frontend"]
  H["Human: assign, comment, approve"]

  H -->|assign / comment| WEB
  WEB --> SRV
  SRV --> DB
  SRV -->|WebSocket wake + 30 s catch-up poll| D
  D --> RT
  RT --> AG
  AG -->|claims work| SRV
  AG --> WS
  WS -->|streams result, usage, transcript| SRV
  SRV -->|run history: issue runs, run-messages, rerun, cancel| WEB
```

A run gets its **own isolated workspace directory**; run history is
first-class (`issue runs`, `issue run-messages`, `issue rerun-task`,
`issue cancel-task`, `issue usage`, `agent tasks`). A `workflow` is an ordered
set of statuses with per-status handoffs; `squad` = one leader agent plus
members; `autopilot` triggers work on a schedule or webhook.

### 3.3 Pi swarm vs Multica [implemented facts, side by side]

| Dimension | Pi swarm | Multica |
|---|---|---|
| Unit of delegation | task in a file store | issue in Postgres |
| Orchestrator | leader session in one `pi` process | server + daemon scheduler |
| Worker | child `pi --mode rpc`, long-lived | agent run in an isolated workspace |
| State | JSON files, no daemon | server-side, multi-workspace |
| Human surface | chat, `log/` evidence | web UI, inbox, comments, attachments |
| Dependencies | `blockedBy` | `--blocked-by`, `--stage`, sub-issues |
| Review gate | leader re-runs the check, hooks `reopen` | workflow status + handoff rules |
| Parallel safety | one owner per task, file lock | claim over server, per-run workspace |
| Multi-machine | no | yes (runtimes register per host) |
| Credentials | none held by workers | PAT in the leader-side CLI profile |
| Fit here | implementation loop, board work | human-facing record, ops inbox |

### 3.4 The verified gap [implemented]

- the teams extension contains no Multica reference — its `WORKFLOW.md`
  configures a `linear` tracker, not Multica;
- `~/.pi/agent/mcp.json` registers one MCP server (`rea`); Multica is not
  bridged into Pi, and a teammate could not use it anyway (`--no-extensions`);
- `docs/`, `skills/`, `tools/`, `AGENTS.md` mention Multica nowhere else;
- the daemon only *detects* the `pi` CLI as a runtime: it knows nothing about Pi
  teams, task lists, mailboxes or RPC.

So the two systems coexist. §3.5 onwards is the proposed bridge.

### 3.5 Bridge topology [proposed]

```mermaid
flowchart LR
  subgraph Pi["Pi swarm on the developer machine (leader of record)"]
    L["Leader session"]
    TS["Task store + mailboxes (files)"]
    TW["Teammates (cheap model)"]
  end
  subgraph Bridge["Proposed bridge (not built)"]
    SY["Sync worker<br/>leader-owned, one-way primary, idempotent"]
    MK["External-id map<br/>teamId/taskListId/taskId/revision"]
    LK["Lease + lock file<br/>single writer per issue"]
  end
  subgraph MC["Multica (record for humans)"]
    SRV["Server: issues, projects, comments, notifications"]
    DB[("Postgres")]
    DAE["Local daemon<br/>runtimes, isolated workspaces"]
    WEB["Web frontend"]
  end
  U["Human reviewer"]

  L -->|read tasks, statuses, results| TS
  TS --> SY
  TW -->|"never holds a PAT"| L
  SY --> MK
  SY --> LK
  SY -->|create/update issue, comment, attach evidence| SRV
  SRV --> DB
  SRV --> WEB
  U -->|assignment, comment, approval| WEB
  WEB -->|human intent, read-only poller| SY
  SRV -->|claim work| DAE
  DAE -.->|"optional: host pi as a runtime<br/>unverified for this repo"| L
```

Mapping table:

| Pi concept | Multica object | Owner | Sync direction |
|---|---|---|---|
| Team (leader + members) | `squad` (`--leader` + members) | leader | Pi → Multica, on team create/close |
| Leader session | squad leader agent | leader | Pi → Multica, as a reference not a run |
| Teammate | `agent` bound to a `runtime` | leader | Pi → Multica, on spawn/shutdown |
| Task list | `project` | leader | Pi → Multica, one project per task list |
| Task | `issue` in that project | leader | Pi → Multica: subject → title, description → body |
| Task status | `issue status` within the project `workflow` | leader | Pi → Multica; human moves read back |
| `blockedBy` / `blocks` | `issue --blocked-by`, `--stage` for ordered barriers | leader | Pi → Multica |
| `metadata.result` | issue comment + attachments | leader | Pi → Multica |
| `log/.../README.txt` evidence | `attachment` + path in the comment | leader | Pi → Multica (binaries only if small) |
| DM to a teammate | issue comment or chat thread | leader | Pi → Multica |
| Urgent steer | `issue cancel-task` + new instruction comment | leader | proposed; hardware work needs a human |
| Plan approval request | handoff to `in_review` + explicit approval | leader | Pi → Multica, approval stays in Pi |
| Idle report | `inbox` notification for the human | leader | Pi → Multica |
| Board ownership | assignee + `board` property, one open issue per board | leader | Pi → Multica; assignment read back |
| Model / thinking | `agent --model`, `--thinking-level` | leader | Pi → Multica, at agent create |
| Hooks reopen cap | workflow handoff + reopen comment | leader | Pi → Multica, documentation only |

```mermaid
flowchart LR
  subgraph Pi["Pi task states"]
    P1["pending"]
    P2["in_progress (claimed)"]
    P3["completed (worker)"]
    P4["reopened by hook"]
  end
  subgraph MC["Multica issue statuses"]
    M1["todo / backlog"]
    M2["in_progress"]
    M3["in_review"]
    M4["blocked"]
    M5["done"]
  end
  P1 -->|delegate, mirror create| M1
  P2 -->|claim| M2
  P3 -->|result + evidence comment| M3
  P4 -->|failed check comment| M3
  M3 -->|leader verified and landed| M5
  M1 -.->|human blocks| M4
  M4 -.->|human unblocks| M1
```

Rules that keep the mapping safe:

- **one leader-of-record**: Pi writes, Multica never writes Pi task state except
  as an instruction the leader applies — no second scheduler;
- only the leader holds credentials; teammates report through the mailbox;
- external ids live in issue metadata KV, so a re-run finds the same object
  instead of creating a duplicate;
- the mirror is additive: closing a completed Pi task closes the issue, but a
  human-closed issue does not delete a Pi task.

### 3.6 Failure, retry, idempotency [proposed]

| Situation | Rule |
|---|---|
| Sync worker dies mid-write | writes are create-or-update keyed on `pi.task.<taskId>` metadata; next pass reconciles |
| Duplicate run of one task revision | key on `(teamId, taskListId, taskId, revision)`; a new revision is a new comment, not a new issue |
| Same title already exists | adopt it by setting metadata, do not fork |
| Human and Pi disagree on status | human intent wins: leader reopens with `reopen_followup` (capped) and comments the divergence |
| Two writers | per-issue lease file plus single-writer leader; the second writer exits |
| Rate limit / 5xx | exponential backoff with a cap; the queue is the task store, nothing is lost |
| Token expired | sync worker stops with a clear log line, touches nothing; the swarm continues |
| Evidence upload fails | comment keeps the repo-relative path, retried next pass; never comment "done" without evidence |
| Teammate killed with work in flight | unassign + reassign, sync the new assignee — never a new issue |

### 3.7 Security boundaries [implemented facts, policy as stated]

- **Credentials**: the PAT (`mul_...`, 0600) or profile login is read only by
  the leader-side sync worker; never in a teammate env, prompt, mailbox message,
  issue body, `log/` or git. `multica mcp --token` and `--custom-env` exist, but
  command-line secrets are visible in `ps`, so prefer file/stdin forms.
- **Teammate scope**: process-local, no network credentials, outputs are files
  and mailbox messages only.
- **Inbox rule** (server-side): an agent task may touch the runtime owner's
  inbox only when that owner is the task's verified upstream human originator.
- **Repository authority**: Multica holds metadata, never source; git stays the
  only source of truth. The bridge never clones or pushes from an issue.
- **Hardware authority**: no autonomous build, flash, EDL entry, fuse or
  destructive action; the leader asks first.
- **No multi-tenant claim**: one local daemon, one workspace, self-hosted
  containers; `private` / `public_to` are not a substitute for review.

### 3.8 Adoption phases [proposed]

| Phase | Content | Status |
|---|---|---|
| 0 | Coexistence: swarm runs, a human operates Multica | implemented (today) |
| 1 | Read-only mirror: one project, one issue per task, results and evidence posted, nothing read back | proposed |
| 2 | Issue sync: the project becomes the human inbox; human issues/comments are pulled into Pi tasks by the leader, status writes stay leader-owned | proposed |
| 3 | Runtime / squad: a `squad` mirrors the team and a Multica runtime may host teammates; exactly one orchestrator, Pi as leader-of-record | proposed |

Gates: phase 2 needs phase 1 to have run on real work with no duplicate issue
and no status divergence; phase 3 needs the isolated-workspace question
measured and no-concurrent-builds enforced by the lease, not by hope.

### 3.9 Limits and unresolved assumptions

- No automatic adapter exists in this repository or the installed extension;
  §3.5–§3.8 is a design.
- Squad/agent/runtime behaviour was read from CLI help and counts, not exercised
  end to end — run-level detail is **unverified**.
- The mailbox is one JSON file per member, not a queue with delivery
  guarantees: "no message" and "lost message" are indistinguishable, so any
  bridge must reconcile from the task store.
- Unmeasured: (1) whether a Multica runtime hosting `pi` can be pointed at this
  SDK checkout and still honour one-board-writer and no-concurrent-builds;
  (2) whether issue metadata is queryable in one round trip or the bridge needs
  a local index; (3) whether comments plus attachments are enough evidence, or
  the `log/` tree must be copied somewhere durable; (4) whether workflow handoff
  rules can express the reopen cap; (5) whether the inbox rule permits the
  phase-3 notification flow.

---

## Appendix — reproduce the observations

```bash
# sub-agent / swarm (read the installed extension)
P=~/.pi/agent/npm/node_modules/@tmustier/pi-agent-teams
sed -n '560,660p' $P/extensions/teams/leader.ts     # spawn args + env
sed -n '350,440p' $P/extensions/teams/worker.ts     # claim / DM / idle loop
sed -n '281,390p' $P/README.md                      # config, storage layout, hooks
cat ~/.pi/agent/teams/<teamId>/config.json          # members, style, hooks policy
/team list; /team task list; /team id               # live state

# Multica
multica --version; multica daemon status
multica agent list; multica runtime list; multica squad list
multica workflow list; multica workflow get default; multica issue-status list
docker ps --format '{{.Names}}\t{{.Image}}'
```
