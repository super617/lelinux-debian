# Agent 机制总结：子 agent、蜂群、Multica（中文版）

本文把三套机制讲清楚:单个子 agent 怎么被拉起和驱动、多个子 agent 怎么被组织成一支队伍、
以及独立的 Multica 平台和这两者是什么关系。每条结论都带状态标记:

- **[已实测]** —— 从已安装的代码里读出来,或用括号里给出的命令在本机复现过;
- **[方案]** —— 只是设计,没实现,没测量;
- **[未验证]** —— 只从 `--help` 或计数得知,没跑通端到端。

范围:只讲协作机制。板子事实、编译、烧录仍归 `AGENTS.md` 和 `skills/`。
这不是云服务:蜂群是同一台开发机上的本地进程,Multica 侧也是本地自托管栈。

目录: [一、子 agent 机制](#一子-agent-机制单个-worker) ·
[二、蜂群机制](#二蜂群机制多-worker) ·
[三、Multica](#三multica平台层) ·
[四、桥接设计](#四桥接设计方案)

---

## 一、子 agent 机制(单个 worker)

### 1.1 子 agent 到底是什么 [已实测]

一个 teammate 不是线程、也不是一次工具调用:它是一个**独立的 `pi` 进程**,
以 RPC 模式启动,一个 teammate 一个进程,跨任务长期存活。

| 事实 | 证据 |
|---|---|
| 以 `pi --mode rpc` 启动,stdin 收 JSONL 请求,stdout 吐事件,stderr 按成员单独收集 | `extensions/teams/teammate-rpc.ts` 的 `start()` → `spawn("pi", ["--mode","rpc",...])` |
| 不是一次性调用:进程常驻,从共享任务店领活,没活就空转 | `extensions/teams/worker.ts` 的主循环 |
| 会话文件放在团队目录,不混进用户的会话列表根 | `--session-dir <teamsRoot>/<teamId>/sessions`,会话名 `pi agent teams - teammate <name>` |
| 子进程里只加载 teams 扩展 | `--no-extensions -e <teams 扩展入口>` |
| 工具面被收到 leader 当前激活的内置工具集 | `--tools read,bash,edit,write,grep,find,ls`(取交集),所以 teammate 里**没有任何 MCP 或其它扩展工具** |
| 团队目录结构 | `<teamsRoot>/<teamId>/{config.json,tasks/<taskListId>/,mailboxes/,sessions/,worktrees/}`,默认根 `~/.pi/agent/teams` |

### 1.2 spawn 的确切命令面 [已实测]

```
pi --mode rpc \
   [--session <leader 会话文件>]                   # 仅 branch 上下文模式
   --session-dir <teamsRoot>/<teamId>/sessions \
   --tools read,grep,find,ls,bash,edit,write      # leader 激活工具 ∩ 内置工具
   [--provider <p>] [--model <m>]                 # 仅在显式覆盖模型时
   --thinking <off|minimal|low|medium|high|xhigh> \
   --no-extensions -e <teams 扩展入口> \
   --append-system-prompt "You are teammate '<name>'. You collaborate with the team leader. Prefer working from the shared task list."

env: PI_TEAMS_WORKER=1
     PI_TEAMS_TEAM_ID=<teamId>
     PI_TEAMS_TASK_LIST_ID=<taskListId>
     PI_TEAMS_AGENT_NAME=<name>
     PI_TEAMS_LEAD_NAME=team-lead
     PI_TEAMS_STYLE=<normal|soviet|pirate|custom>
     PI_TEAMS_AUTO_CLAIM=1|0
     PI_TEAMS_PLAN_REQUIRED=1                  # 仅 plan 模式
cwd: leader 的 cwd(shared)| <teamsRoot>/<teamId>/worktrees/<name>(worktree)
```

子进程启动后 leader 只等约 120 ms 就认为它 `idle`;随后通过 RPC 给会话改名,
同时往邮箱塞一条 `set_session_name`,这样手工起的 worker 也能有同样的名字。

```mermaid
sequenceDiagram
  autonumber
  participant L as Leader pi 进程
  participant R as RPC 客户端(父进程)
  participant C as 子 pi(--mode rpc)
  participant FS as 团队目录(文件)

  L->>L: 解析 model/thinking/tools,按需建 worktree
  L->>R: start(cwd, env PI_TEAMS_WORKER 等, args)
  R->>C: spawn pi --mode rpc ... --no-extensions -e teams
  C->>C: session_start
  C->>FS: upsert 成员 status=online(config.json)
  C->>FS: 若是 plan 模式,工具收到 read/grep/find/ls
  C->>FS: idle_notification(暂时没活)
  C->>FS: 轮询循环,每 350-550 ms
  L->>R: setSessionName("pi agent teams - teammate NAME")
  R->>C: RPC set_session_name
  L->>FS: 邮箱 set_session_name(给手工 worker 用)
```

### 1.3 三个互相独立的 spawn 选择 [已实测]

| 选择 | 取值 | 效果 |
|---|---|---|
| 上下文 | `fresh`(默认) | 子进程从空对话开始 |
| | `branch` | 给子进程 `--session <leader 会话文件>`,等于克隆 leader 的上下文 |
| 工作区 | `shared`(默认) | 子进程 cwd = leader cwd,同一个 git 工作树 |
| | `worktree` | 每个 agent 一个 git worktree 分支在 `<teamDir>/worktrees/<name>`,会话结束/`/team cleanup` 自动清理 |
| 治理 | 普通 | 第一轮就有完整工具集 |
| | `plan` | `PI_TEAMS_PLAN_REQUIRED=1`:工具砍到 `read,grep,find,ls`(没有 `bash`/`edit`/`write`),直到 leader 发 `plan_approved` |

模型和思考档位按 teammate 逐层决定:默认继承 leader 模型,可用
`<provider>/<modelId>` 覆盖,spawn 前用 `model_policy_check` 校验。本项目的做法是
teammate 一律跑便宜本地模型(`local/deepseek-flash`),leader 用强模型。

```mermaid
flowchart LR
  S["member_spawn / delegate"] --> CTX{"contextMode"}
  CTX -->|fresh| F1["空对话"]
  CTX -->|branch| F2["--session leader-session.jsonl<br/>克隆 leader 上下文"]
  F1 --> WS{"workspaceMode"}
  F2 --> WS
  WS -->|shared| W1["cwd = leader cwd<br/>同一工作树,一块板同时只有一个写者"]
  WS -->|worktree| W2["每个 teammate 一个<br/>git worktree + 分支,自动清理"]
  W1 --> PL{"planRequired"}
  W2 --> PL
  PL -->|否| G1["完整工具集"]
  PL -->|是| G2["只有 read,grep,find,ls<br/>plan_approval_request -> plan_approve"]
  G1 --> M["模型:继承 leader<br/>或 provider/modelId 覆盖<br/>+ 思考档位"]
  G2 --> M
```

### 1.4 worker 主循环 [已实测]

子进程在 `worker.ts` 里跑一个无头循环。每轮在"不在流式输出、且手上没任务"时,按这个
优先级推进:

1. **已分配任务** —— `task_assignment` 消息带进来一个任务 ID;worker 重新从磁盘读任务,
   `blockedBy` 非空就跳过(重新入队),`pending` → `in_progress`,自己给自己发提示词;
2. **待投递 DM** —— 合并成一条用户消息投递;
3. **auto-claim** —— `claimNextAvailableTask` 抢第一个"没主人、没被阻塞"的任务
   (带随机延迟,防止某个快手把任务全吃光;`PI_TEAMS_AUTO_CLAIM=0` 时不做)。

然后睡 `350 + rand(0..200)` ms 再轮询。抖动是故意的:否则多个 worker 会同时往同一个
任务文件上撞。干完没活时,worker 发 `idle_notification`。

```mermaid
stateDiagram-v2
  [*] --> 启动: 子 pi --mode rpc
  启动 --> 空闲: session_start、成员上线、idle_notification
  空闲 --> 干活: 分配任务 / DM / auto-claim
  干活 --> 等审批: plan 模式,agent_end 但未获批
  等审批 --> 干活: plan_approved(工具恢复)
  等审批 --> 等审批: plan_rejected(带反馈,重写方案)
  干活 --> 空闲: 任务完成 + idle_notification
  干活 --> 空闲: 被 abort(任务重置为 pending,保留 owner)
  空闲 --> 请求关闭: shutdown_request
  干活 --> 请求关闭: shutdown_request
  请求关闭 --> 空闲: 任务在飞时拒绝关闭
  请求关闭 --> [*]: 批准,解绑任务,成员离线
  干活 --> [*]: SIGTERM/SIGKILL,由 leader 解绑任务
```

几个实操上要紧的点:

- **忙着的 worker 会拒绝关闭**(`shutdown_rejected`),只有 `member_kill` 是无条件的;
- plan 模式下 `agent_end` 会发 `plan_approval_request`(带最后一段助手文本)并
  **保持任务不结束** —— 不完成、不发空闲通知;
- urgent DM 以 **steer** 方式投递,打断当前这一轮;普通 DM 排队等空闲;
- abort 会把任务重置为 `pending` 但**保留 owner**,这样不会立刻被 auto-claim 抢回去;
- 崩溃/退出会触发 leader 侧 `unassignTasksForAgent` 并置
  `member status=offline`,退出码写进元数据。

### 1.5 子 agent 做不到什么 [已实测]

| 限制 | 原因 |
|---|---|
| 没有 MCP、没有 teams 之外的扩展工具 | `--no-extensions -e <teams>`:teammate 调不到 MCP 桥(Multica、`rea`)或自定义扩展工具 |
| 没有 leader 专有动作 | `delegate`、`task_*`、`member_*`、`hooks_policy_*`、`model_policy_*`、`team_done` 都是 `teams` 工具的 leader 侧动作 |
| 拿不到凭据 | 没有强约束,但 spawn 面不传任何 PAT,第五节也把密钥挡在子进程环境之外 |
| 无权宣布成功 | worker 只能写 `metadata.result`;验收结论由 leader 重跑检查得出 |

---

## 二、蜂群机制(多 worker)

### 2.1 组件 [已实测]

```mermaid
flowchart TB
  U["人类用户<br/>需求、编译与烧录的放行"]
  L["Leader 会话<br/>契约、派活、评审、验证"]
  subgraph Store["团队目录(纯文件,无服务端)"]
    T["tasks/&lt;taskListId&gt;/&lt;id&gt;.json<br/>status、owner、blocks、blockedBy、metadata.result"]
    M["mailboxes/{team,taskListId}/inboxes/&lt;member&gt;.json<br/>DM、广播、urgent steer、plan 请求"]
    C["config.json<br/>成员、角色、状态、style、hooks 策略"]
  end
  RPC["每个子进程一条 RPC<br/>spawn、steer、kill、set_session_name"]
  subgraph W["子 pi 进程(便宜模型)"]
    W1["teammate A<br/>板级 owner"]
    W2["teammate B<br/>板级 owner"]
    W3["plan 模式 teammate<br/>批准前只读"]
  end
  G["SDK git 树 / worktree<br/>一块板一个写者"]
  B["被测板子<br/>编译、烧录、串口"]
  E["log/&lt;date&gt;-&lt;topic&gt;/<br/>命令、原始输出、README.txt"]

  U -->|目标| L
  L -->|delegate、assign、deps| T
  L -->|DM、广播、urgent| M
  L -->|spawn、steer、kill、approve| RPC
  RPC --> W1
  RPC --> W2
  RPC --> W3
  W1 -->|claim、status、result| T
  W2 --> T
  W3 --> T
  W -->|读写| G
  G -->|编译 + 烧录,串行化,人工放行| B
  B -->|实测输出| E
  W -->|报告 + 证据路径| E
  E -->|leader 重跑检查| L
  L -->|结论、提交| G
  L -->|状态、阻塞| U
```

关键不变量:leader 是任务归属和最终结论的唯一写者;任务店是状态的唯一真相源;
teammate 的文字报告**不能当证据** —— leader 要重跑命令、去读 `log/`。

### 2.2 任务店与状态机 [已实测]

`tasks/<taskListId>/` 下一个任务一个 JSON,另有 `.highwatermark` 记下一个 ID。
字段:`id`、`subject`、`description`、`owner`、`status`、`blocks`、`blockedBy`、
`metadata.result`、`revision`。

```mermaid
stateDiagram-v2
  [*] --> pending: task_add / delegate
  pending --> blocked: blockedBy 非空
  blocked --> pending: 依赖完成
  pending --> in_progress: owner 领取(分配或 auto-claim)
  in_progress --> completed: 写入 metadata.result
  completed --> in_progress: hook 重新打开,受 hookMaxReopensPerTask 上限约束
  in_progress --> pending: abort,或崩溃解绑
  completed --> [*]: leader 验收并落地
  note right of completed
    "completed" 只表示 worker 干完了,
    不代表活被接受:
    评审是 leader 另外的动作
  end note
```

只有三种状态。阻塞、评审、重开都由 leader 和 hooks 执行的迁移来表达,不额外造状态。

### 2.3 消息协议 [已实测]

| 类型 | 方向 | 用途 |
|---|---|---|
| `task_assignment` | leader → teammate | 这个任务归你 |
| `idle_notification` | teammate → leader | 干完了、没活了(带完成任务 ID 与结果状态) |
| `shutdown_request` / `approved` / `rejected` | leader ⇄ teammate | 优雅停止;忙时拒绝 |
| `plan_approval_request` / `approved` / `rejected` | teammate ⇄ leader | 方案门禁(拒绝可带反馈) |
| `peer_dm_sent` | teammate → leader | 一个 worker 给另一个发 DM 时抄送 |
| `set_session_name` | leader → teammate | 让手工 worker 的命名也一致 |

两个命名空间:`team`(DM、广播、生命周期、plan)和任务列表 ID(任务分配)。
urgent 消息不是队列条目 —— 它作为 steering 消息直接作用到正在跑的那一轮。

### 2.4 派活、公平性与存活 [已实测]

| 性质 | 机制 |
|---|---|
| 一个任务一个主人 | 领取由文件锁(`fs-lock.ts`)+ `checkAgentBusy` 保护,两个 worker 抢不到同一个 |
| 尊重依赖 | 被分配任务在 `blockedBy` 非空时重新入队;auto-claim 只取未被阻塞的 |
| 公平 | 每次领取随机延迟 + 轮询抖动;没有中心调度器 |
| 崩溃处理 | 子进程退出 ⇒ 解绑该 agent 的任务、置 `offline`、退出码进元数据;leader 重新分配 |
| 卡死判定 | 正在流式输出但 `PI_TEAMS_STALL_THRESHOLD_MS`(默认 300000,5 分钟)内无事件,标记 `stalled` |
| 僵尸成员 | `member_prune` 置离线;`/team cleanup|gc` 清目录、worktree、分支 |

### 2.5 质量门:leader 侧 hooks [已实测,默认关闭]

钩子脚本(`on_idle`、`on_task_completed`、`on_task_failed`,支持 `.js/.mjs/.sh`)
在 **leader 的** cwd 执行,拿到带版本的 JSON 上下文
(`PI_TEAMS_HOOK_CONTEXT_JSON`),只有 `PI_TEAMS_HOOKS_ENABLED=1` 时才启用。

| 策略 | 失败行为 |
|---|---|
| `warn`(默认) | 通知 + 在任务元数据上标注 |
| `followup` | 建一个补救任务,owner 按 `hookFollowupOwner`(`member` 默认 / `lead` / `none`) |
| `reopen` | 任务退回 `pending`,下游依赖重新阻塞 |
| `reopen_followup` | 两者都做,受 `hookMaxReopensPerTask` 上限约束(默认 3,`0` 关闭自动重开) |

策略可用 `hooks_policy_get` / `hooks_policy_set` 运行时读写;`config.json` 里的团队级
设置覆盖环境变量默认值。

### 2.6 治理与可观测性 [已实测]

| 控制 | 效果 |
|---|---|
| delegate 模式(`/team delegate on`) | leader 被限制为只能协调 —— bash/edit/write 被挡,实现必须全走 teammate |
| 方案审批 | 同 1.3;批准/拒绝可带反馈 |
| 模型策略 | `model_policy_get`、`model_policy_check`;默认继承 leader 模型 |
| UI 风格 | `normal`、`soviet`、`pirate`,或 `_styles/` 下的自定义 JSON;只改称呼 |
| 可见性 | `/team panel`、`/team list`、`member_status`(活动、stall 迹象、token、最后一句摘要) |
| 团队可携带 | `/team attach <teamId>` 从别的会话接管已有团队目录,`/team detach` 返回 |

### 2.7 端到端流程 [已实测]

```mermaid
sequenceDiagram
  autonumber
  participant U as 用户
  participant L as Leader
  participant T as 任务店
  participant M as 邮箱 / RPC
  participant W as Teammate
  participant G as Git 树 / 板子
  participant E as log/ 证据

  U->>L: 目标、约束、放行门
  L->>L: 读 skill,写契约(PLAN.md、接口)
  L->>T: 建任务、连依赖、指派 owner
  L->>M: delegate(起进程: fresh|branch,shared|worktree,模型)
  M->>W: task_assignment
  W->>T: 领取,status = in_progress
  W->>G: 实现
  alt 需要决策或被卡住
    W->>L: DM(只有时间敏感才 urgent)
    L->>M: steer / 广播纠正
  end
  W->>E: 命令、原始输出、README.txt
  W->>T: status = completed,metadata.result
  W->>M: idle_notification
  L->>E: 重跑检查、读证据
  alt 有缺陷
    L->>T: 重开(策略 reopen_followup,有上限)
    L->>M: 反馈给 follow-up owner
  else 可接受
    L->>G: 审 diff、提交
    L->>U: 报告 + 证据路径
  end
```

### 2.8 本仓库实践的分工 [已实测]

- leader 写契约、审每个 diff、自己跑验证并汇报;teammate 只负责实现;
- 子 agent 跑 `local/deepseek-flash`,leader 用强模型;
- 一个板级目录同时只有一个 owner;板子是稀缺资源;
- 编译是单实例串行资源,由锁保护,绝不并发编;
- 证据进 `log/<date>-<topic>/README.txt`,不写进代码注释;
- 硬件相关的活,teammate 无权宣布成功。

---

## 三、Multica(平台层)

### 3.1 本机现状 [已实测]

| 事实 | 证据 |
|---|---|
| CLI `multica 0.16.0`(commit `122478446`,go1.27.5,linux/amd64) | `multica --version` |
| 本地 daemon 在跑,已连续运行多日 | `multica daemon status` → `Daemon: running (pid 2987064, uptime 101h)` |
| daemon 识别到的 agent CLI | `Agents: hermes, pi`;`Workspaces: 1` |
| 自托管容器 | `docker ps` → `multica-backend-1`、`multica-frontend-1`、`multica-postgres-1`(`pgvector/pgvector:pg17`) |
| 已注册 runtime | `multica runtime list` → 3 个,全是 `local`、全 `online`(hermes 1 个,pi 跨两台主机 2 个) |
| agents | `multica agent list` → 2 个(`pi`、`pi-HF-D-ST-002276`) |
| squads | `multica squad list` → 无 |
| workflows | `multica workflow list` → `Default`,7 步,未绑定项目 |
| issue 状态 | `backlog todo in_progress in_review blocked done cancelled`(`multica issue-status list`) |
| 落盘状态 | `~/.multica/{config.json,daemon.*,profiles/,server/,pi-sessions/}`;PAT `mul_...` 权限 0600 |

对象模型:`workspace` → `project` → `issue`(支持子 issue、`--blocked-by`、`--stage`、
`--parent`),外加 `agent`、`runtime`、`squad`(leader + 成员)、`workflow` /
`issue-status`、`autopilot`(定时或 webhook)、`inbox`、`chat`、`doc`、`repo`、
`skill`、`attachment`。CLI 分组:`agent autopilot chat doc inbox issue issue-status
label project property quick-action repo skill squad view workflow workspace`,
运行时侧还有 `daemon environment mcp runtime`。`multica mcp` 是一个本地 stdio MCP
桥,把 JSON-RPC 转发到服务端 `/mcp`。

### 3.2 执行模型 [已实测(按 help/计数),运行级细节未验证]

```mermaid
flowchart LR
  subgraph Host["开发机 / 服务器主机"]
    D["daemon<br/>每个识别到的 agent CLI 注册一个 runtime"]
    RT["runtime(local)<br/>provider: pi / hermes"]
    AG["agent<br/>绑定到某个 runtime"]
    WS["每次运行一个隔离工作目录"]
  end
  SRV["Multica 服务端<br/>issue、project、workflow、squad"]
  DB[("Postgres + pgvector")]
  WEB["Web 前端"]
  H["人:指派、评论、审批"]

  H -->|指派 / 评论| WEB
  WEB --> SRV
  SRV --> DB
  SRV -->|WebSocket 唤醒 + 30 s 兜底轮询| D
  D --> RT
  RT --> AG
  AG -->|认领工作| SRV
  AG --> WS
  WS -->|回传结果、用量、会话记录| SRV
  SRV -->|运行历史: issue runs、run-messages、rerun、cancel| WEB
```

一次 run 会拿到**自己独立的空工作目录**;运行历史是一等公民(`issue runs`、
`issue run-messages`、`issue rerun-task`、`issue cancel-task`、`issue usage`、
`agent tasks`)。`workflow` 是有序状态集合 + 每个状态的 handoff;`squad` = 一个
leader agent 加若干成员;`autopilot` 用定时或 webhook 触发工作。

### 3.3 Pi 蜂群 vs Multica 对照 [事实已实测]

| 维度 | Pi 蜂群 | Multica |
|---|---|---|
| 派活单位 | 文件任务店里的 task | Postgres 里的 issue |
| 调度者 | 一个 `pi` 进程里的 leader 会话 | 服务端 + daemon 调度 |
| 执行者 | 常驻子 `pi --mode rpc` | 隔离工作目录里的一次 agent run |
| 状态存储 | JSON 文件,无服务端 | 服务端,多工作区 |
| 人的界面 | 对话 + `log/` 证据 | Web UI、inbox、评论、附件 |
| 依赖 | `blockedBy` | `--blocked-by`、`--stage`、子 issue |
| 评审门 | leader 重跑检查 + hooks `reopen` | workflow 状态 + handoff 规则 |
| 并发安全 | 一任务一 owner + 文件锁 | 服务端认领 + 每次运行独立工作区 |
| 跨机器 | 无 | 有(runtime 按主机注册) |
| 凭据 | worker 不持任何凭据 | PAT 在 leader 侧 CLI profile 里 |
| 在本仓库的角色 | 实现闭环、板级作业 | 面向人的记录、运维收件箱 |

### 3.4 已验证的缺口 [已实测]

- teams 扩展里没有任何 Multica 引用 —— 它的 `WORKFLOW.md` 配的是 `linear` 跟踪器;
- `~/.pi/agent/mcp.json` 只注册了一个 MCP 服务(`rea`);Multica 没桥进 Pi,
  而且 teammate 也用不了(`--no-extensions`);
- 本仓库的 `docs/`、`skills/`、`tools/`、`AGENTS.md` 除此之外没提到 Multica;
- daemon 只是把 `pi` CLI **识别**成一个 runtime:它不知道 Pi 的 team、任务列表、
  邮箱、RPC 这些概念。

也就是说,今天两套系统是共存的,下面第四节是设计。

### 3.5 安全边界 [事实已实测,策略为约定]

- **凭据**:PAT(`mul_...`,0600)或 profile 登录态只由 leader 侧同步器读取;绝不进
  teammate 环境、提示词、邮箱消息、issue 正文、评论、`log/` 或 git。
  `multica mcp --token` 和 `--custom-env` 是存在的,但命令行上的密钥在 `ps` 里可见,
  真要用请走文件/stdin 形式。
- **teammate 范围**:进程内本地执行,不持网络凭据,产出只有工作区文件 + 邮箱消息。
- **收件箱规则**(服务端):只有任务的运行时属主正是任务的上游人类发起者时,
  agent 任务才能读写该属主的 inbox。
- **仓库权威**:Multica 只存元数据,不存源码;git 永远是唯一真相源,
  桥接不从 issue 克隆或推送。
- **硬件权威**:不自动编译、烧录、进 EDL、熔丝或任何破坏性动作;leader 先问人。
- **不宣称多租户**:一个本地 daemon、一个工作区、自托管容器;
  `private` / `public_to` 不能替代评审。

### 3.6 分阶段引入 [方案]

| 阶段 | 内容 | 状态 |
|---|---|---|
| 0 | 共存:蜂群照跑,Multica 只有人在用 | 已实现(即今天) |
| 1 | 只读镜像:一个项目、一任务一 issue,回贴结果与证据,从不回读 | 方案 |
| 2 | issue 同步:该项目成为人的收件箱,人建的 issue/评论由 leader 拉成 Pi 任务,状态写仍归 leader | 方案 |
| 3 | runtime / squad:用 `squad` 镜像团队,Multica runtime 可以承载 teammate;只允许一个调度者,建议 Pi leader 为记录方 | 方案 |

门槛:阶段 2 要求阶段 1 已在真实工作中跑过、没出现重复 issue 和状态分叉;
阶段 3 要求"隔离工作区"问题已测量,且"不并发编译"由租约保证而不是靠自觉。

### 3.7 局限与未解假设

- 本仓库和已安装扩展里都**没有自动适配器**;第四节是设计。
- squad/agent/runtime 的行为是从 CLI help 和计数读来的,没端到端跑过
  —— 运行级细节**未验证**。
- 邮箱是每个成员一个 JSON 文件,不是有投递保证的队列:
  "没有消息"和"消息丢了"不可区分,任何桥接都必须从任务店对账。
- 未测量:(1) 用 Multica runtime 承载 `pi` 并指到本 SDK checkout 时,能否仍守住
  "一块板一个写者""不并发编译";(2) issue 元数据能否一次往返查到,还是桥接需要
  本地索引;(3) 评论 + 附件是否足以作为评审证据,还是 `log/` 树要另存一份;
  (4) workflow handoff 规则能否表达 reopen 上限;(5) 收件箱规则是否允许阶段 3 的
  通知流。

---

## 四、桥接设计 [方案]

### 4.1 拓扑

```mermaid
flowchart LR
  subgraph Pi["开发机上的 Pi 蜂群(记录方)"]
    L["Leader 会话"]
    TS["任务店 + 邮箱(文件)"]
    TW["Teammates(便宜模型)"]
  end
  subgraph Bridge["拟建桥接(尚未实现)"]
    SY["同步器<br/>leader 侧拥有、单向为主、幂等"]
    MK["外部 ID 映射<br/>teamId/taskListId/taskId/revision"]
    LK["租约 + 锁文件<br/>一个 issue 一个写者"]
  end
  subgraph MC["Multica(面向人的记录)"]
    SRV["服务端:issue、project、评论、通知"]
    DB[("Postgres")]
    DAE["本地 daemon<br/>runtime、隔离工作区"]
    WEB["Web 前端"]
  end
  U["人类评审者"]

  L -->|读取任务、状态、结果| TS
  TS --> SY
  TW -->|"永不持有 PAT"| L
  SY --> MK
  SY --> LK
  SY -->|建/更新 issue、评论、挂证据| SRV
  SRV --> DB
  SRV --> WEB
  U -->|指派、评论、审批| WEB
  WEB -->|人的意图,只读轮询| SY
  SRV -->|认领工作| DAE
  DAE -.->|"可选:把 pi 作为 runtime 承载<br/>对本仓库未验证"| L
```

映射表:

| Pi 概念 | Multica 对象 | 谁写 | 同步方向 |
|---|---|---|---|
| Team(leader + 成员) | `squad`(`--leader` + 成员) | leader | Pi → Multica,仅在团队建立/关闭时 |
| Leader 会话 | squad 的 leader agent | leader | Pi → Multica,作为引用而非一次 run |
| Teammate | 绑定 `runtime` 的 `agent` | leader | Pi → Multica,spawn/shutdown 时 |
| 任务列表 | `project` | leader | Pi → Multica,一个任务列表一个项目 |
| 任务 | 该项目下的 `issue` | leader | Pi → Multica:subject → 标题,description → 正文 |
| 任务状态 | 项目 `workflow` 里的 `issue status` | leader | Pi → Multica;人手动改的回读 |
| `blockedBy` / `blocks` | `issue --blocked-by`,有序屏障用 `--stage` | leader | Pi → Multica |
| `metadata.result` | issue 评论 + 附件 | leader | Pi → Multica |
| `log/.../README.txt` 证据 | `attachment` + 评论里写路径 | leader | Pi → Multica(只传小文件) |
| 给 teammate 的 DM | issue 评论或 chat 线程 | leader | Pi → Multica |
| urgent steer | `issue cancel-task` + 新的指令评论 | leader | 方案;硬件作业需人工 |
| 方案审批请求 | handoff 到 `in_review` + 显式批准 | leader | Pi → Multica,批准动作留在 Pi |
| 空闲报告 | 给人的 `inbox` 通知 | leader | Pi → Multica |
| 板级归属 | 指派者 + `board` 属性,一块板只允许一个未关闭 issue | leader | Pi → Multica;指派回读 |
| 模型 / 思考档 | `agent --model`、`--thinking-level` | leader | Pi → Multica,仅建 agent 时 |
| hooks 重开上限 | workflow handoff + 重开评论 | leader | Pi → Multica,仅作文档说明 |

```mermaid
flowchart LR
  subgraph Pi["Pi 任务状态"]
    P1["pending"]
    P2["in_progress(已领取)"]
    P3["completed(worker 完成)"]
    P4["被 hook 重开"]
  end
  subgraph MC["Multica issue 状态"]
    M1["todo / backlog"]
    M2["in_progress"]
    M3["in_review"]
    M4["blocked"]
    M5["done"]
  end
  P1 -->|派活,镜像创建| M1
  P2 -->|领取| M2
  P3 -->|结果 + 证据评论| M3
  P4 -->|失败检查评论| M3
  M3 -->|leader 验证并落地| M5
  M1 -.->|人手动阻塞| M4
  M4 -.->|人手动解除| M1
```

保证映射安全的规则:

- **单一记录方**:Pi 写,Multica 除了"作为指令交给 leader 执行"之外绝不写 Pi 任务状态
  —— 不允许两个调度器;
- 只有 leader 持凭据;teammate 通过邮箱汇报;
- 外部 ID 存在 issue 元数据 KV 里,重跑时能找到同一个对象而不是重复创建;
- 镜像只增不减:完成并关闭 Pi 任务会关 issue,但人关 issue 不会删 Pi 任务。

### 4.2 失败、重试、幂等

| 情形 | 规则 |
|---|---|
| 同步器写到一半崩了 | 写操作是"按 `pi.task.<taskId>` 元数据创建或更新";下一轮对账 |
| 同一任务版本重复运行 | 以 `(teamId, taskListId, taskId, revision)` 为键;新版本是新评论,不是新 issue |
| 同名 issue 已存在 | 通过写元数据"认领"它,不 fork |
| 人与 Pi 状态冲突 | 人以人为准:leader 用 `reopen_followup`(有上限)重开并评论分歧 |
| 两个写者 | 每个 issue 一个租约文件 + 单一 writer;第二个写者直接退出 |
| 限流 / 5xx | 有上限的指数退避;队列就是任务店,不丢状态 |
| token 过期 | 同步器留一行清晰日志后停止,不动任何东西;蜂群照跑 |
| 证据上传失败 | 评论里保留仓库相对路径,下轮重试;没有证据引用绝不评论"完成" |
| teammate 带任务被杀 | 解绑 + 重新分配,同步新指派者,而不是新开 issue |

---

## 附:如何复现这些观察

```bash
# 子 agent / 蜂群(直接读已安装的扩展)
P=~/.pi/agent/npm/node_modules/@tmustier/pi-agent-teams
sed -n '560,660p' $P/extensions/teams/leader.ts     # spawn 参数 + 环境变量
sed -n '350,440p' $P/extensions/teams/worker.ts     # 领取 / DM / 空闲循环
sed -n '281,390p' $P/README.md                      # 配置、存储布局、hooks
cat ~/.pi/agent/teams/<teamId>/config.json          # 成员、style、hooks 策略
/team list; /team task list; /team id               # 实时状态

# Multica
multica --version; multica daemon status
multica agent list; multica runtime list; multica squad list
multica workflow list; multica workflow get default; multica issue-status list
docker ps --format '{{.Names}}\t{{.Image}}'
```

> 说明:本文件是**阅读用的中文总结**,不固化进 `skills/`,也不提交 git。
> 英文正本在 `docs/agent-swarm.md`(那份会随仓库走)。
