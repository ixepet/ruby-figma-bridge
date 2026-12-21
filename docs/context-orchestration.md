# Context Orchestration Scaffolding (v0.15.0)

The second capability gap this toolkit targets (after vision): **weak LLMs — especially domestic
ones — lose coherence on long, multi-step tasks**: they forget the goal, skip workflow steps,
blow the context window, and stall after errors. Research across the Python/agent ecosystem shows
the fix is never "make the model try harder" — it is moving orchestration **outside the model**.

## Ecosystem patterns surveyed

| Source | Pattern | Core idea |
|---|---|---|
| GitHub Spec Kit | Persistent artifact files (spec.md / plan.md / tasks.md) + per-phase commands | The workflow is the file; the model never needs to "remember" it |
| LangGraph | Explicit graph state machine + checkpoints | The tool owns the control flow; the model executes nodes |
| OpenHands condenser | Event log kept whole; rule/LLM folding of old events into goal-progress-todo summaries | History compresses, facts don't get lost |
| Aider repo-map | Parse → rank (PageRank) → fit a token budget | Context is ranked into a budget, not dumped in |
| MemGPT / Letta | In-context core memory + external archival, paging via tools | Context is RAM, disk is outside |
| Anthropic context engineering | Compaction, structured note-taking (NOTES.md / to-do), sub-agent distillation (1-2k return), tool-result clearing | External memory beats model discipline |

No design-to-code competitor applies any of these (screenshot-to-code is single-shot; Onlook is an
editor; FigmaToCode ships only an agent guide) — the vertical is open, the patterns are proven.

## What shipped in v0.15.0

1. **`session.json`** (`session_state.rb`): goal / six-phase machine
   (`brief → implement → diff → fix → verify → archive`) / rounds / open_regions / last_diff /
   journal_memory at `.ruby-figma-bridge/session.json`. All mutators auto-save. Corruption →
   timestamped backup + BLOCKED guidance, never silent reset.
2. **`state` command**: restores "where am I, what's next" with `next_action` mapped to exact
   command strings; `--distill=true` returns three lines (goal / status / next step) — the
   sub-agent-style payload a strong orchestrator hands a weak worker.
3. **`run` command**: one round = diff (with regions) → attribution → recipe draft → phase
   advance. The model decides; the tool sequences. Writes still require `--confirm=true`.
4. **Journal compaction**: rounds beyond 20 fold into `journal_memory` (progress lines + deduped
   todos) with pure Ruby rules — no LLM needed because our data is already structured.
5. **`fetch --budget=N`**: importance-ranked, three-stage-degrading design output that fits a token
   budget (Aider-style, domain rules instead of PageRank); `folded` id list enables reverse fetch of
   exactly what was collapsed. Placeholder runs merge so folding never eats the budget it saves.
   v0.16.4: the deep-collapse probe switched to exponential batch scan + in-batch binary search —
   byte-identical output with O(log n) full-tree re-renders (3000-node tree: 552 ms → 217 ms).

## Known boundaries (documented, deliberate)

- ~~Recipe drafts emit `add_node`/`remove_node` as annotated placeholders~~ **Resolved in v0.15.1**:
  `remove_node` is a first-class op (with a PAGE guard); `add_node` became `flag_manual` by design —
  pixels cannot infer what node to create, so the op validates, previews, and compiles to a NOTE
  pointing at the `figma-write` code channel. Drafts now pass `Recipe.validate_schema` end to end.
- targets stay `TODO:bbox(…)` — naming is addressing, the model fills it.
- Token estimation is heuristic (≈4 chars/token ASCII, ≈1.5 CJK), not BPE-exact; it gates budget
  decisions, not billing.
- Budget compliance is on the tree payload; JSON keeps the complete machine-readable `folded`
  array (reported honestly in `estimated_tokens`) — strict budgeting should use `tree`/`yaml`.

## Next candidates

- ~~`versions_saved` auto-hook in figma-version~~ ✅ done in v0.15.1
- ~~Extending Recipe ops so every draft op dry-runs directly~~ ✅ done in v0.15.1 (remove_node + flag_manual)
- ~~Multi-file sessions (one session.json per node) with a top-level index~~ ✅ done in v0.16.0
- Baseline-from-git-history for batch diff (Argos idea, local variant)

---

# 中文版

本工具包针对的第二块能力短板（视觉之后）：**弱模型（尤其国内模型）在长任务上失去连贯性**——
忘目标、跳步骤、塞爆上下文、出错后卡死。对 Python/agent 生态的调研结论一致：解法从来不是
"让模型更努力"，而是把编排**搬到模型外面**。

## 生态模式调研

| 来源 | 模式 | 核心思想 |
|---|---|---|
| GitHub Spec Kit | 持久化工件（spec/plan/tasks.md）+ 每阶段一条命令 | 流程即文件，模型不需要"记得"流程 |
| LangGraph | 显式图状态机 + checkpoint | 控制流归工具，模型只执行节点 |
| OpenHands condenser | 事件日志全保留，旧事件规则/LLM 折叠为目标-进展-待办 | 历史可压缩，事实不丢 |
| Aider repo-map | 解析→PageRank 排序→装进 token 预算 | 上下文是排序装预算，不是塞 |
| MemGPT / Letta | in-context 核心记忆 + 外部归档，工具分页 | 上下文是 RAM，磁盘在外面 |
| Anthropic 上下文工程 | compaction、结构化笔记、子代理蒸馏（回传 1-2k）、工具结果清理 | 外部记忆胜过模型自觉 |

设计-to-code 垂直领域没有任何竞品使用这些模式（screenshot-to-code 单发、Onlook 是编辑器、
FigmaToCode 只有 agent guide）——领域空白，而模式已被验证。

## v0.15.0 已落地

1. **`session.json`**（`session_state.rb`）：目标 / 六阶段机（`brief → implement → diff → fix →
   verify → archive`）/ rounds / open_regions / last_diff / journal_memory，落在
   `.ruby-figma-bridge/session.json`；变更器自动落盘；损坏→带时间戳备份 + BLOCKED 引导，绝不静默清空
2. **`state` 命令**：一条命令恢复"我在哪、下一步干什么"，`next_action` 直接映射具体命令串；
   `--distill=true` 三行（目标/现状/下一步）——强编排者递给弱执行者的标准载荷
3. **`run` 命令**：一轮 = diff（带区域归因）→ recipe 草案 → 阶段推进；模型决策、工具排程；
   写操作仍须 `--confirm=true`
4. **journal 压缩**：rounds 超 20 条折叠进 `journal_memory`（progress 行 + 去重 todos），
   纯 Ruby 规则——我们的数据本来就是结构化的，不需要 LLM
5. **`fetch --budget=N`**：重要性排序 + 三级降级的设计树预算输出（Aider 思路的领域规则版）；
   `folded` id 清单支持精确反向展开；连续占位合并保证"折叠不会把省下的预算吃回去"；
   v0.16.4 深度折叠探测改为指数批探测 + 批内二分（输出逐字节一致，整树重渲染 O(log n)，
   3000 节点：552ms → 217ms）

## 已知边界（有意为之，已文档化）

- ~~recipe 草案中 `add_node/remove_node` 是带 notes 的占位 op（尚未进 `Recipe::SUPPORTED_OPS`）~~
  ✅ v0.15.1 已解决：`remove_node` 成为一等 op（带 PAGE 防护）；`add_node` 改为 `flag_manual`——
  像素推不出创建内容，该 op 校验通过、预览可见、编译留 NOTE 指向 figma-write 代码通道；
  草案整体通过 `Recipe.validate_schema`
- target 仍为 `TODO:bbox(…)`——命名即地址，由模型补
- token 估算为启发式（ASCII≈4 字符/token、CJK≈1.5），用于预算判定而非精确计费
- 预算作用于树体；json 保留完整机器可读 `folded` 数组（`estimated_tokens` 如实上报）——
  严格装预算用 `tree`/`yaml`

## 下一步候选

- ~~figma-version 的 `versions_saved` 自动钩子~~ ✅ v0.15.1 已完成
- ~~扩充 Recipe ops 让草案全部可直接 dry_run~~ ✅ v0.15.1 已完成（remove_node + flag_manual）
- ~~多文件会话（每节点一个 session.json）+ 顶层索引~~ ✅ v0.16.0 已完成
- 批量 diff 的 git 历史基线流（Argos 思路本地变体）
