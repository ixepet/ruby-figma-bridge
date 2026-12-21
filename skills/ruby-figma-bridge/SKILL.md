---
name: ruby-figma-bridge
description: Use when the user provides a Figma URL, asks for design-to-code, pixel fidelity verification, layer organization lint, or write-back edits via ruby-figma-bridge CLI.
requires: "ruby-figma-bridge >= 0.9, < 1.0"
---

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
brief → 实现 → screenshot → diff --json → [status 路由] → version
```

1. `ruby-figma-bridge brief <url> --out_dir=brief-out` — 生成 brief
2. 按 brief 实现
3. `ruby-figma-bridge diff --design=a.png --render=b.png --json`
4. 读 `status`：`DONE` → 存档；`NEEDS_FIX` → 读 `top_regions` 生成 recipe 修复
5. `ruby-figma-bridge version <url> --title="v1"`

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
| 像素对比 | `ruby-figma-bridge diff --design=a --render=b --json` | `status`, `top_regions` | NEEDS_FIX 时生成 recipe |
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
