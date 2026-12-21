# SOP — ruby-figma-bridge Standard Workflow

> This file is `skills/ruby-figma-bridge/references/sop.md`, distributed together with the Skill.
> For the full version, see the project's `docs/sop.md`.

## Design Reproduction Loop

```
brief → implement → screenshot → diff → fix → verify → version
```

### Step 1: brief (pre-work gate)

```bash
ruby-figma-bridge brief "<url>?node-id=1-2" --out_dir=brief-out
```

Outputs:
- `brief-out/design.png` — design screenshot
- `brief-out/brief.json` — structured brief (without large base64)
- `brief-out/asset-urls.txt` — asset download addresses
- Fidelity checklist — fidelity acceptance points

**Before starting work**: sample and measure the reference images + output the element mapping table (Iron Rule 6).

### Step 2: Implement

Implement per the FIDELITY_CHECKLIST in the brief, using the project's existing components/tokens. Freelancing is forbidden.

### Steps 3-5: Screenshot + diff + fix

```bash
ruby-figma-bridge figma-screenshot "<url>" --out=design.png
# Capture render.png via browser/Playwright
ruby-figma-bridge diff --design=design.png --render=render.png --out=diff.png --json
# Read mismatch_pct and the heatmap, fix, then re-run
```

### Step 6: Archive

```bash
ruby-figma-bridge version "<url>" --title="v1" --description="首轮还原"
```

## Design-Editing Loop (Human-AI Collaboration Safety Model)

```
snapshot → manual user edits → sync → confirm → write → screenshot → version
```

### End of round: snapshot

```bash
ruby-figma-bridge snapshot "<url>?node-id=1-2"
# Saved to docs/snapshots/<nodeId>/<timestamp>/
```

### Start of round: sync

```bash
ruby-figma-bridge sync "<url>?node-id=1-2" --deep=true --out=sync.md
# Outputs the "human changes report": added/removed/modified/rebuilt
```

**Safety protocol (mandatory)**:
- When a "apply to all related pages" type request is detected, a report must be produced first and the user must decide
- Before spreading, always ask "create a new frame (default) or overwrite the original image"
- No write operations without confirmation
- User manual modifications are never overwritten

### Write operations

```bash
ruby-figma-bridge write "<url>" --code_file=fix.js --with_kit=1 --confirm=true
# --confirm=true is the mandatory confirmation gate
```

## Layer Organization Cleanup Round

```
lint to identify issues → change organization only → pixel diff proves zero regression → lint re-check 0 warn → archive
```

```bash
ruby-figma-bridge lint "<url>" --out=lint.md          # identify issues
# ... adjust layer organization only, do not change visuals ...
ruby-figma-bridge diff --design=before.png --render=after.png  # proof of zero regression
ruby-figma-bridge lint "<url>" --strict=true          # re-check: 0 warn
ruby-figma-bridge version "<url>" --title="lint-clean"
```

## Exit Codes

| Code | Meaning |
|---|---|
| 0 | Success |
| 1 | Argument/config/environment error |
| 2 | Blocking findings present (lint error, diff over threshold, sync needs confirmation) |
| 3 | MCP connection/protocol error |

---

# 中文版

# SOP — ruby-figma-bridge 标准工作流

> 本文件是 `skills/ruby-figma-bridge/references/sop.md`，随 Skill 一起分发。
> 完整版见项目 `docs/sop.md`。

## 设计还原闭环

```
brief → 实现 → screenshot → diff → 修复 → verify → version
```

### Step 1: brief（动工前门禁）

```bash
ruby-figma-bridge brief "<url>?node-id=1-2" --out_dir=brief-out
```

产出：
- `brief-out/design.png` — 设计截图
- `brief-out/brief.json` — 结构化 brief（不含大 base64）
- `brief-out/asset-urls.txt` — 资产下载地址
- Fidelity checklist — 还原度验收点

**动工前必须**：采样实测参考图 + 输出要素对照表（铁律 6）。

### Step 2: 实现

按 brief 中的 FIDELITY_CHECKLIST 用项目现有组件/tokens 实现。禁止自由发挥。

### Step 3-5: 截图 + diff + 修复

```bash
ruby-figma-bridge figma-screenshot "<url>" --out=design.png
# 浏览器/Playwright 截 render.png
ruby-figma-bridge diff --design=design.png --render=render.png --out=diff.png --json
# 读 mismatch_pct 和热力图，修复后重跑
```

### Step 6: 存档

```bash
ruby-figma-bridge version "<url>" --title="v1" --description="首轮还原"
```

## 改图闭环（人机协作安全模型）

```
snapshot → 用户手动修改 → sync → 确认 → write → screenshot → version
```

### 轮末：snapshot

```bash
ruby-figma-bridge snapshot "<url>?node-id=1-2"
# 存到 docs/snapshots/<nodeId>/<timestamp>/
```

### 轮初：sync

```bash
ruby-figma-bridge sync "<url>?node-id=1-2" --deep=true --out=sync.md
# 输出«人类修改报告»：added/removed/modified/rebuilt
```

**安全协议（强制）**：
- 检测到«应用到所有相关页面»类请求时，强制先出报告请用户判断
- 铺展前必须询问«新建 frame（默认）还是覆盖原图»
- 未经确认禁止写操作
- 用户手动修改永不覆盖

### 写操作

```bash
ruby-figma-bridge write "<url>" --code_file=fix.js --with_kit=1 --confirm=true
# --confirm=true 是必需的确认门禁
```

## 图层组织规范清理轮

```
lint 定问题 → 只改组织 → 像素 diff 证明零回归 → lint 复检 0 warn → 存档
```

```bash
ruby-figma-bridge lint "<url>" --out=lint.md          # 定问题
# ... 只调整图层组织，不改视觉 ...
ruby-figma-bridge diff --design=before.png --render=after.png  # 零回归证明
ruby-figma-bridge lint "<url>" --strict=true          # 复检 0 warn
ruby-figma-bridge version "<url>" --title="lint-clean"
```

## 退出码

| 码 | 含义 |
|---|---|
| 0 | 成功 |
| 1 | 参数/配置/环境错误 |
| 2 | 有阻断 finding（lint error、diff 超阈值、sync 需确认） |
| 3 | MCP 连接/协议错误 |
