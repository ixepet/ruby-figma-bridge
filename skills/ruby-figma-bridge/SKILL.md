---
name: ruby-figma-bridge
description: Use when the user provides a Figma URL, asks for design-to-code, pixel fidelity verification, layer organization lint, or write-back edits via ruby-figma-bridge CLI.
requires: "ruby-figma-bridge >= 0.9, < 1.0"
---

# ruby-figma-bridge Skill (v2 — Recipe-Based)

> v2 changes (Phase 12): state-machine routing + recipe compiler + explicit prohibition list.
> Weak models route by the status field and must not plan freely.

## State-Machine Routing (Core)

All commands with `--json` return a unified format:

```json
{
  "status": "DONE | NEEDS_FIX | NEEDS_CONFIRM | BLOCKED",
  "code": "STABLE_CODE",
  "message": "human-facing description",
  "next_action": "suggested next command",
  "evidence": ["evidence file path"]
}
```

**Routing rules (follow strictly, do not plan freely):**

| status | Behavior |
|---|---|
| `DONE` | Read the result, proceed to the next stage |
| `NEEDS_FIX` | Execute the fix per `next_action`, or generate a recipe from `top_regions` |
| `NEEDS_CONFIRM` | **Stop, ask the user for confirmation**, continue only after confirmation is received |
| `BLOCKED` | **Stop, troubleshoot the issue per `message`**, do not retry |

## Recipe Mode (Recommended Way to Perform Write Operations)

The model **never hand-writes Figma JS**; it only fills in declarative recipes:

```json
{
  "schema_version": "1",
  "ops": [
    {"op": "set_text", "target": "按钮/更换底", "value": "更换"},
    {"op": "set_fill", "target": "卡片/背景", "hex": "#F5F1E8"},
    {"op": "move", "target": "学生卡片/张小明", "dx": 0, "dy": 12}
  ]
}
```

Supported ops: `set_text`, `set_fill`, `move`, `resize`, `cover_text`, `clear_text`, `clear_fill`.

```bash
# Step 1: dry_run preview (does not write to Figma)
ruby-figma-bridge write "<url>" --recipe=fix.json --dry_run=true

# Step 2: write after user confirmation
ruby-figma-bridge write "<url>" --recipe=fix.json --confirm=true
```

TOML format is also supported (syntactic sugar for humans writing by hand; models output JSON by default):

```toml
schema_version = "1"

[[ops]]
op = "set_text"
target = "按钮/更换底"
value = "更换"
```

## When to use

- The user pastes a Figma URL and asks to reproduce the design, generate code, edit the design, run a health check, or perform acceptance
- Pixel-level comparison between the design mockup and the rendered image is needed (diff)
- Layer-organization health check is needed (lint R1-R8)
- Session snapshot / differential sync is needed (snapshot/sync)
- Writing back to Figma is needed (write; recipe mode recommended)

## When NOT to use

- Only static images are needed, with no Figma file operations involved
- Paid generation capabilities (generate_image/weave) where the user has not confirmed the price quote

## Prerequisites

```bash
ruby-figma-bridge doctor --json
# Read {ok, checks:[{name,status,detail,hint}]}
# Items with status="fail" must be fixed first
```

## Workflow (State-Machine Driven)

### Design reproduction loop

```
state --init → brief --session=true → implement → run → [status routing] → write --recipe → version
```

1. `ruby-figma-bridge state --init <url> --goal="..."` — open (or auto-route into) a per-frame session
2. `ruby-figma-bridge brief <url> --out_dir=brief-out --session=true` — generate the brief (records into session)
3. Implement according to the brief
4. `ruby-figma-bridge run --render=render.png` — one round: diff + region attribution + recipe draft + phase advance (`--refresh=true` re-pulls the design screenshot via MCP first)
5. Read `status`: `DONE` → archive; `NEEDS_FIX` → fill `TODO:bbox` targets in the draft, `write --recipe=… --dry_run=true`, then `--confirm=true`
6. `ruby-figma-bridge version <url> --title="v1"` (auto-records into session)
7. Lost track? `ruby-figma-bridge state --distill=true` answers goal / status / next step; `state --all` lists all frames

### Design-editing loop (recipe mode)

```
snapshot → sync --json → [status routing] → write --recipe --dry_run → confirm → write --recipe --confirm → version
```

## Command index

| Intent | Command | Read (JSON fields) | Next |
|---|---|---|---|
| Environment self-check | `ruby-figma-bridge doctor --json` | `ok`, `checks[].status` | Fix failing items per hint |
| Generate brief | `ruby-figma-bridge brief <url> --out_dir=DIR` | `brief_v2.layout_skeleton` | Implement per the skeleton |
| Layer organization lint | `ruby-figma-bridge lint <url> --json` | `status`, `issues` | Fix organization on NEEDS_FIX |
| Pixel diff | `ruby-figma-bridge diff --design=a --render=b --json` | `status`, `top_regions` (per-region kind/likely_cause/suggested_recipe/details), `driver`/`fallback_used` | Fix per region text (offset dx/dy, color from→to, missing/extra) — no image reading needed; generate recipe on NEEDS_FIX |
| Batch diff | `ruby-figma-bridge diff --actual=DIR --expected=DIR --report=r.html` | `--json_report` counts | Exit 2 on failures; `--update_baseline=true` to accept |
| REST direct read | `ruby-figma-bridge fetch <url> --what=nodes --output_format=tree` | design data (needs `FIGMA_API_KEY` PAT) | Use when MCP is unavailable or to save remote quota |
| Session state | `ruby-figma-bridge state --json` / `state --all` / `state --distill=true` | `phase`, `next_action`, `journal_memory`; v0.16: per-node sessions + index | Run the exact next_action; multi-frame files: `--all` overview, `--node`/URL auto-routes |
| One-round pipeline | `ruby-figma-bridge run --render=render.png` | `status`, `top_regions`, `recipe_draft` | Fill TODO targets in the draft, then `write --recipe=… --dry_run=true`; phase auto-advances |
| Recipe preview | `ruby-figma-bridge write <url> --recipe=f.json --dry_run=true` | `status`, `ops_preview` | Remove dry_run after confirmation |
| Recipe write | `ruby-figma-bridge write <url> --recipe=f.json --confirm=true` | `status` | Screenshot + version |
| End-of-round snapshot | `ruby-figma-bridge snapshot <url>` | — | Wait for user modifications |
| Start-of-round sync | `ruby-figma-bridge sync <url> --json` | `status`, `modified` | Ask the user on NEEDS_CONFIRM |
| Archive | `ruby-figma-bridge version <url> --title="..."` | — | Next round |
| Skill export | `ruby-figma-bridge skill export --to=PATH` | File manifest | Use in the Agent |

## Iron rules (nine iron rules)

1. **User manual modifications have the highest priority; AI never overwrites them**
2. **Produce a report before spreading; ask "create a new frame or overwrite the original image", default to new frame**
3. **Every write operation requires explicit user confirmation** (`--confirm=true`)
4. **Paid capabilities (generate_image/weave): quote and confirm first**
5. **Temporary asset URLs must be downloaded locally; writing them into code is forbidden**
6. **Before starting work, reference images must be sampled and measured, and an element mapping table must be output**
7. **After changes, always take a screenshot for visual inspection and archive**
8. **Wrapping in try/catch does not mean safe; it may fail silently**
9. **Naming is addressing; renaming equals changing the interface**

## Explicit Prohibitions (CI-checkable)

- **Do not call raw MCP tools directly** — always go through the ruby-figma-bridge CLI
- **Do not freely write Figma JS** — use recipe mode (the `--code_file` escape hatch is retained for complex scenarios)
- **Do not overwrite user manual modifications** — when sync detects changes, it must report first
- **Paid capabilities require confirmation first** — generate_image/weave require user confirmation of the quote

## References

- `references/sop.md` — Detailed standard workflow description
- `references/fidelity-checklist.md` — Fidelity acceptance checklist
- `references/layer-organization.md` — Layer organization specification
- `references/troubleshooting.md` — Common issue troubleshooting

## Version Alignment

```
requires: ruby-figma-bridge >= 0.9, < 1.0
```

---

# 中文版

# ruby-figma-bridge Skill (v2 — 配方化)

> v2 变更（Phase 12）：状态机路由 + recipe 编译器 + 明确禁止清单。
> 弱模型按 status 字段路由，不自由规划。

## 状态机路由（核心）

所有命令 `--json` 返回统一格式：

```json
{
  "status": "DONE | NEEDS_FIX | NEEDS_CONFIRM | BLOCKED",
  "code": "STABLE_CODE",
  "message": "面向人的描述",
  "next_action": "建议的下一条命令",
  "evidence": ["证据文件路径"]
}
```

**路由规则（严格遵循，不自由规划）：**

| status | 行为 |
|---|---|
| `DONE` | 读取结果，进入下一环节 |
| `NEEDS_FIX` | 按 `next_action` 执行修复，或按 `top_regions` 生成 recipe |
| `NEEDS_CONFIRM` | **停止，询问用户确认**，得到确认后才继续 |
| `BLOCKED` | **停止，按 `message` 排查问题**，不要重试 |

## Recipe 模式（推荐的写操作方式）

模型**不手写 Figma JS**，只填声明式 recipe：

```json
{
  "schema_version": "1",
  "ops": [
    {"op": "set_text", "target": "按钮/更换底", "value": "更换"},
    {"op": "set_fill", "target": "卡片/背景", "hex": "#F5F1E8"},
    {"op": "move", "target": "学生卡片/张小明", "dx": 0, "dy": 12}
  ]
}
```

支持的 op：`set_text`、`set_fill`、`move`、`resize`、`cover_text`、`clear_text`、`clear_fill`。

```bash
# Step 1: dry_run 预览（不写 Figma）
ruby-figma-bridge write "<url>" --recipe=fix.json --dry_run=true

# Step 2: 确认后写入
ruby-figma-bridge write "<url>" --recipe=fix.json --confirm=true
```

TOML 格式同样支持（人手写糖，模型默认输出 JSON）：

```toml
schema_version = "1"

[[ops]]
op = "set_text"
target = "按钮/更换底"
value = "更换"
```

## When to use

- 用户贴出 Figma 链接，要求还原设计、生成代码、改图、体检或验收
- 需要像素级对比设计稿与渲染图（diff）
- 需要图层组织体检（lint R1-R8）
- 需要会话快照/差异同步（snapshot/sync）
- 需要写回 Figma（write，推荐 recipe 模式）

## When NOT to use

- 只要静态图片，不涉及 Figma 文件操作
- 付费生成能力（generate_image/weave）但用户未确认报价

## Prerequisites

```bash
ruby-figma-bridge doctor --json
# 读取 {ok, checks:[{name,status,detail,hint}]}
# status="fail" 的项必须先修复
```

## Workflow（状态机驱动）

### 设计还原闭环

```
state --init → brief --session=true → 实现 → run → [status 路由] → write --recipe → version
```

1. `ruby-figma-bridge state --init <url> --goal="..."` — 开会话（每 frame 独立；多 frame 自动路由）
2. `ruby-figma-bridge brief <url> --out_dir=brief-out --session=true` — 生成 brief（自动入档）
3. 按 brief 实现
4. `ruby-figma-bridge run --render=render.png` — 一轮：diff + 区域归因 + recipe 草案 + 阶段推进（`--refresh=true` 先经 MCP 重拉设计截图）
5. 读 `status`：`DONE` → 存档；`NEEDS_FIX` → 草案补 `TODO:bbox` 节点名 → `write --recipe=… --dry_run=true` → `--confirm=true`
6. `ruby-figma-bridge version <url> --title="v1"`（自动入档 versions_saved）
7. 迷失方向时：`state --distill=true` 三行（目标/现状/下一步）；`state --all` 总览所有 frame

### 改图闭环（recipe 模式）

```
snapshot → sync --json → [status 路由] → write --recipe --dry_run → 确认 → write --recipe --confirm → version
```

## Command index

| Intent | Command | Read（JSON 字段） | Next |
|---|---|---|---|
| 环境自检 | `ruby-figma-bridge doctor --json` | `ok`, `checks[].status` | fail 项按 hint 修复 |
| 生成 brief | `ruby-figma-bridge brief <url> --out_dir=DIR` | `brief_v2.layout_skeleton` | 按骨架实现 |
| 图层体检 | `ruby-figma-bridge lint <url> --json` | `status`, `issues` | NEEDS_FIX 时修组织 |
| 像素对比 | `ruby-figma-bridge diff --design=a --render=b --json` | `status`, `top_regions`（逐区域 kind/likely_cause/suggested_recipe/details）, `driver`/`fallback_used` | 按区域文字修复（offset dx/dy、color from→to、missing/extra），无需读图；NEEDS_FIX 时生成 recipe |
| 批量比对 | `ruby-figma-bridge diff --actual=DIR --expected=DIR --report=r.html` | `--json_report` 汇总 | 有 failed 退出码 2；`--update_baseline=true` 接受新基线 |
| REST 直读 | `ruby-figma-bridge fetch <url> --what=nodes --output_format=tree` | 设计数据（需 `FIGMA_API_KEY` PAT） | MCP 不可用或想省远端额度时优先 |
| 会话状态 | `ruby-figma-bridge state --json` / `state --all` / `state --distill=true` | `phase`、`next_action`、`journal_memory`；v0.16 起每节点独立会话 + 索引 | 直接执行 next_action；多 frame 文件用 `--all` 总览，`--node`/带 URL 命令自动路由 |
| 一轮流水线 | `ruby-figma-bridge run --render=render.png` | `status`、`top_regions`、`recipe_draft` | 草案补全 TODO target 后 `write --recipe=… --dry_run=true`；阶段自动推进 |
| Recipe 预览 | `ruby-figma-bridge write <url> --recipe=f.json --dry_run=true` | `status`, `ops_preview` | 确认后去掉 dry_run |
| Recipe 写入 | `ruby-figma-bridge write <url> --recipe=f.json --confirm=true` | `status` | 截图 + version |
| 轮末快照 | `ruby-figma-bridge snapshot <url>` | — | 等待用户修改 |
| 轮初同步 | `ruby-figma-bridge sync <url> --json` | `status`, `modified` | NEEDS_CONFIRM 时询问用户 |
| 存档 | `ruby-figma-bridge version <url> --title="..."` | — | 下一轮 |
| Skill 导出 | `ruby-figma-bridge skill export --to=PATH` | 文件清单 | 在 Agent 中使用 |

## Iron rules（九条铁律）

1. **用户手动修改最高优先级，AI 永不覆盖**
2. **铺展前先出报告，问「新建 frame 还是覆盖原图」，默认新建**
3. **任何写操作前必须用户明确确认**（`--confirm=true`）
4. **付费能力（generate_image/weave）先报价确认**
5. **资产临时 URL 必须下载到本地，禁止写进代码**
6. **动工前参考图必须采样实测 + 输出要素对照表**
7. **改动后必截图目检 + 存档**
8. **包 try/catch 不等于安全，可能静默失败**
9. **命名即地址，重命名等于改接口**

## 明确禁止（CI 可检查）

- **不直接调原始 MCP 工具** — 必须通过 ruby-figma-bridge CLI
- **不自由写 Figma JS** — 使用 recipe 模式（复杂场景保留 `--code_file` 逃生通道）
- **不覆盖用户手改** — sync 检测到修改时必须先报告
- **付费先确认** — generate_image/weave 需用户确认报价

## References

- `references/sop.md` — 标准工作流详细说明
- `references/fidelity-checklist.md` — 还原度验收清单
- `references/layer-organization.md` — 图层组织规范
- `references/troubleshooting.md` — 常见问题排查

## 版本对齐

```
requires: ruby-figma-bridge >= 0.9, < 1.0
```
