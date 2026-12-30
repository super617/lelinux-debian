# 专家顾问机制（AI Advisor）

本文件记录本 SDK 会话中用过的「专家顾问」协作方式：由宿主环境已配置好的高性能模型充当独立的第二视角，按需被主 agent 调用，只给审核意见、不执行任何操作。与 `docs/agent-swarm.md` 的分工是：那里讲 teammate / swarm / Multica 的执行机制，这里只讲**顾问这一层**。

> 说明：专家模型的端点、模型标识、鉴权等**实现细节见本机（宿主环境）配置，本文不硬编码**；文中只描述机制、流程与规则。

标签约定与 `docs/agent-swarm.md` 一致：

- **[configured]** — 宿主环境已预配置、会话中可直接使用；
- **[measured-session]** — 本会话实测过的行为，原始输出归档在 `log/<date>-<topic>/advisor-*.md`；
- **[unverified]** — 只有约定或推断，尚未独立复现。

---

## 1. 顾问是什么

Pi Agent 已配置一个**高性能模型**作为专家顾问。它和 teammate 不同：不是执行者，不领任务、不碰文件、不碰板子，只针对主 agent 提交的审核材料给简短意见。

- 调用方式由**宿主环境配置的专家模型调用入口**完成（实现细节见本机配置，不在文档硬编码）[configured]；
- 直接发起一次对话式调用即可，**无需额外启动服务或占用端口** [configured]；
- 一次调用 = 一段 system 约束 + 一段结构化 user 提问，返回一段简短审核文本 [measured-session]。

---

## 2. 触发时机：先问用户，再调用专家

顾问不是主 agent 随手用的工具，而是**需要用户点头的外部核验**：

1. 主 agent 判断当前任务属于「值得外部核验」的场景（见 §3）；
2. 主 agent 先问用户：是否要让专家顾问核验这一步？
3. **用户同意后**，主 agent 提炼事实、发起专家模型调用；
4. 主 agent 把专家意见**翻译成验收点 / 审计清单**，再转给子 agent 执行（见 §5）。

未经用户同意，不擅自调用顾问模型。纯执行类工作（搜索、看代码、编译、跑测试）也不需要走这一步。

### 2.1 First genuine need: choose from actually available models

This section defines selection behaviour; the selection UI, persistence,
availability tracking and call wiring are `[proposed]` unless a host
implementation exists.

- Trigger only on the first genuinely advisor-worthy task. Do not ask at
  session start, and never block ordinary tasks (file search, reading code,
  builds, tests, flashing) on advisor availability or user refusal.
- At that first need, inspect the models actually registered and whose
  authentication is resolvable in the host instead of assuming one.
  Documented Pi discovery interfaces are `/model` (`docs/models.md`),
  `pi --list-models [search]` (`docs/cli.md`), RPC `get_available_models`
  (`docs/rpc-commands.md`) and `ctx.modelRegistry.getAvailable()` in extensions
  (`docs/extensions.md`).
  On this host `pi --version` reported 1.12.0 and `timeout 15s pi --list-models`
  exited 0, printing header `provider/model/context/max-out/thinking/images` and
  79 rows (credentials not disclosed). The list is a snapshot; it does not prove
  endpoint reachability or inference. Keep four layers separate: registered,
  authentication resolvable, endpoint reachable, and real inference working.
  `/model` and SDK `getAvailable` lists reflect authentication resolution only,
  and a placeholder/dummy key can satisfy registration without proving the
  service is online.
- Show the short list of actual `provider/model` identifiers and let the user
  choose. Never hardcode model IDs, endpoints or credentials in this document.
  If no model is usable, say so and continue without an advisor.
- Keep these advisor-level rules as `[proposed]`: a **default** may be remembered
  for the session; cross-session persistence requires explicit user approval (no
  configuration key is assumed here). A **one-time override** applies to the
  next call only and leaves the default unchanged. Ordinary Pi model
  configuration can select or override a Pi model, but that is not an implemented
  advisor-specific default or one-time override. Never change user configuration
  without explicit authorization. A **temporarily unavailable** model (missing
  credentials, absent from the list, call error, timeout, authentication-
  resolvable but endpoint unreachable, or inference failing) is skipped or
  marked unavailable for the session, with alternatives offered; it is not
  permanently blacklisted.
- Consent and sensitive-data boundary remain mandatory on every external call:
  the user approves the call, the selected model and the factual summary to be
  sent. Never send keys, tokens, `auth.json` content or environment variables;
  send only minimized facts, and prefer a local model or skip when the content
  is sensitive.

---

## 3. 何时用 / 何时不用

| 用 | 不用 |
|---|---|
| 方案/计划审核（动手前找漏洞） | 搜索文件、查代码 |
| 多根因定位，需要外部视角 | 编译、跑测试、刷机 |
| 内核 API/引用语义确认（如 dma-buf、EXPBUF） | 看板子、读 dmesg、操作设备 |
| 架构取舍（两条路线二选一） | 需要实时精确输出的大日志分析 |

一句话：**顾问只做「第二双眼睛」**，凡是要看文件、碰代码、碰板子的活，都不找它。

---

## 4. 省 token 写法

硬规则（把 token 花在判断上，不花在复述背景上）：

- **system** 限定为“≤400 字中文、直击根因与最小修复、不复述背景”；模板固定，不逐次改写。
- **user** 只给四段：
  1. 目标/架构（一两句 + 关键模块/数据流）；
  2. 已验证事实（**必须带数字/错误码/引用计数变化**，并注明来源命令或 `log/` 路径）；
  3. 当前方向；
  4. 3 个具体问题（编号，不要开放式“你怎么看”）。
- **不回灌大日志**：不要贴整段 dmesg 或 `log/` 文件，只摘关键行或给路径 + 数字。
- 问题控制在 3 个以内；一次只问一个主题，别再追加“顺便看看…”。
- 调用设合理超时与输出上限，只取最终审核正文，不保留整包响应。

反例：把 200 行 dmesg + 整份驱动贴进去 → 顾问只会复述现象。正例：给“refcount 从 2 掉到 0，errno `-EINVAL`，发生在 streamoff 之后”这类可核对的事实。

---

## 5. 角色边界与「意见 → 验收点」转译

顾问**只提审核意见、不改代码**；主 agent 负责把意见翻译成**验收点 / 审计清单**再转给子 agent。这样顾问的意见可落地、可验证，而不是一句“怎么看”。

本会话实测的转译链（dma-buf / fd 所有权） [measured-session]：

| 顾问指出的点 | 主 agent 转成的验收点 | 实施结论 |
|---|---|---|
| dma_buf 与 fd 的所有权归属 | 明确谁持 fd、谁持 buffile 引用 | — |
| 需要独立 ref | 申请与释放两侧引用计数成对 | — |
| `EXPBUF` 成功后由 fd 接管 | 成功后释放路径不得再重复 put | — |
| 停流时的排空顺序 | 先停流排空再释放 buffer | — |
| dma-buf ref 不防 buffer 复用 | 单独检查复用/生命周期校验 | 实施侧据此定位 `tap_expbuf` 引用计数下溢 |

要点：顾问给的是**问题清单**，主 agent 必须把它变成子 agent 可执行的「查什么、改什么、怎么证明」。

---

## 6. 与 swarm 的关系

- 顾问**不是 teammate**：不占 teammate 名额、不写文件、不操作设备、不领任务。
- 由**主 agent 在回合内直接调用**（经用户同意后），同一回合可按主题多次调用。
- 顾问结果归档到 `log/<date>-<topic>/advisor-*.md`，供验收时引用 [measured-session]。
- 它不替代 reviewer / teammate；最终裁决与功能验证仍归主 agent。

---

## 7. 局限与注意事项

- **看不到文件/板子**：顾问只能凭 prompt 判断，prompt 缺事实它就只能猜。主 agent 必须先提炼事实，**不能把猜测当事实**喂进去；不确定处明确写“不确定”。
- **共享宿主模型服务**：与 teammate 及其他调用共用同一套模型服务，注意**延迟与 token**：一次只问一个主题、控制 prompt 长度、设合理超时，避免并发轰炸。
- **意见非结论**：顾问意见需由主 agent 转成验收点并用实测（编译/上板/日志数字）验证，不能直接当“已验证”。
- 调用入口随宿主环境配置变化，换机器/换会话先确认专家模型仍可用；不在文档里硬编码任何端点或凭据。
- Model listing was measured on host Pi 1.12.0 (`timeout 15s pi --list-models`,
  exit 0, 79 rows), while temporary-unavailability tracking and selection
  persistence are not exercised (`[unverified]`): no endpoint or inference test
  was made, and the listing is only a point-in-time snapshot. The
  selection/default/one-shot workflow in §2.1 remains `[proposed]` except for the
  documented Pi discovery interfaces. Discovery does not prove endpoint
  reachability or working inference; re-check on a real call instead of assuming
  a model works.

---

## 8. 可复制模板

### 8.1 `advisor()` 调用骨架

具体端点、模型标识、凭证均由宿主环境配置提供，**不写死在脚本与文档里**；模板只固定 system 句与 user 组织方式：

Runtime note: the placeholder below has no model field and does not pass a
model. Implementing §2.1 requires extending the template or host call wrapper
to accept the runtime-selected model; do not hardcode a model ID.

```bash
# 用法：advisor "<user_prompt>"
# 实际调用动作由宿主环境已配置的专家模型入口完成（实现细节见本机配置）。
advisor() {
  local user="${1:?need prompt}"
  local sys='你是资深 Linux 内核与嵌入式驱动的审核顾问。只输出审核意见：<=400 字中文，直击根因与最小修复方向，不复述背景，不写客套话。'
  local req
  req=$(python3 - "$sys" "$user" <<'PY'
import json, sys
sys_prompt, user_prompt = sys.argv[1], sys.argv[2]
print(json.dumps({
    "temperature": 0.2,
    "max_tokens": 1200,
    "messages": [
        {"role": "system", "content": sys_prompt},
        {"role": "user", "content": user_prompt},
    ],
}, ensure_ascii=False))
PY
)
  # 把 "$req" 交给宿主已配置的专家模型调用入口，并只打印返回正文。
  # （调用入口由本机配置决定，不在本文硬编码。）
  call_host_expert_model "$req"
}
```

> `call_host_expert_model` 是占位示意：表示“走宿主环境配置好的专家调用入口”，不是本文定义的函数。

### 8.2 最小 review prompt 模板

```text
【目标/架构】<一两句：模块名 + 数据流>
【已验证事实】
- <事实1，带数字/错误码/引用计数，注明来源命令或 log 路径>
- <事实2 ...>
【当前方向】<准备怎么改/哪个假设>
【请回答】
1. <具体问题1>
2. <具体问题2>
3. <具体问题3>
```

### 8.3 调用示例

```bash
# 用户同意后：
advisor "$(cat <<'EOF'
【目标/架构】MIPI 侧视频编码/video buffer 经 dma-buf 导出给用户态。
【已验证事实】
- streamoff 后 refcount 由 2 变 0，随后 EXPBUF 返回 -EINVAL（来源：log/<date>-<topic>/）。
- 驱动内 tap_expbuf 在成功路径上也走了一次 put。
【当前方向】怀疑 EXPBUF 成功后 fd 接管与 err 路径重复释放，先核对引用计数成对。
【请回答】
1. EXPBUF 成功后 fd 是否接管引用？失败路径谁负责 put？
2. 停流排空顺序是否会与 EXPBUF 竞态？
3. dma-buf ref 是否足以防 buffer 复用？还缺哪层校验？
EOF
)"
```

---

## 附录 — 归档与复现

```bash
# 归档的顾问记录
ls log/*/advisor-*.md 2>/dev/null

# 调用入口、端点、模型标识、凭证：见本机（宿主环境）配置，不在本文硬编码
```

---

## 9. Runnable advisor extension: explicit load and usage

Status: the implementation in `tools/advisor/` (`index.ts`, `advisor-core.mjs`) is
**not installed as a default Pi package** and is not auto-discovered from
`.pi/extensions/` or the global extension directory. It changes no settings or
global configuration. Load it explicitly for one Pi invocation:

```bash
pi -e ./tools/advisor/index.ts
```

Verified unit tests (35/35 passed; rerun from the SDK root):

```bash
node --test tools/advisor/advisor-core.test.mjs
```

### Commands

```text
/advisor help
/advisor list                           (alias: models)
/advisor set <provider/model>           (alias: default; session default only)
/advisor clear                          (alias: reset; clears default and unavailable marks)
/advisor ask <prompt>
/advisor ask --model <provider/model> <prompt>   (one-time override; default unchanged)
/advisor enable-tool | disable-tool     (allow/deny model-initiated advisor_ask)
```

`/advisor ask --model=<provider/model>` and `/advisor --yes` are rejected.
`--yes` cannot bypass consent. `/advisor list` shows registered models whose
credentials resolve in the current scope; it does not prove endpoint
reachability or working inference. On first use, run `/advisor list`, then
`/advisor set <provider/model>`, or run `/advisor ask` and pick a model when
prompted (the choice becomes the session default after confirmation).

### Consent and state

`/advisor ask` requires an interactive TUI or RPC session: it opens an editable
prompt, then asks explicit confirmation showing the destination model, system
prompt and exact prompt to send. Nothing is sent if any step is cancelled or if
no interactive UI is available. The `advisor_ask` tool is `defaultActive: false`;
`enable-tool` only exposes it for the session, and every call still requires
per-call confirmation plus a session default or per-call override.

The session default is stored in the current Pi session branch (`advisor-default`
entries) and restored on branch navigation/resume; call metadata is appended
best-effort (`advisor-call`). No state persists across different sessions or
outside the same session branch, and no config file is written. Unavailable-model marks live in memory only; a failed model is
marked unavailable for the session, with no automatic retry or fallback.

### Limits and limitations

Prompts are trimmed and limited to 8000 characters and 16384 UTF-8 bytes; empty
prompts are rejected; the default call timeout is 90 s. Error messages use
generic categories (`provider error`, `request timed out`, `empty provider
result`) and do not expose raw provider errors. Secret-pattern screening is
best-effort and cannot detect arbitrary credentials or URLs: review the exact
payload shown in the editor and confirmation prompt before sending. Real-model
inference and full TUI end-to-end flows have not been tested; isolated RPC
`/advisor` validation and the 35 unit tests passed.
