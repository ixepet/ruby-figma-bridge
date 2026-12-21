# Layer Organization Specification

> This file is `skills/ruby-figma-bridge/references/layer-organization.md`.
> For the full version, see the project's `docs/layer-organization.md`; for executable rules, see `lib/figma_bridge/layer_lint.rb`.

## Core Principle

**Naming is addressing; renaming equals changing the interface.** Layer naming is not decoration — it is the programmatically addressable interface.

## Section Prefixes (R1/R2)

Top-level child frames must carry numeric prefixes, and the prefixes must match the z-order (bottom to top):

```
00_背景/...
01_顶部/导航
02_内容/卡片组
03_底栏/...
```

- Prefix format: `NN_name`, where NN is a two-digit number
- Sibling frame prefixes must increase; no out-of-order sequence (R2)
- Duplicate prefixes at the same level are not allowed (R2 warn)

## Addressability (R3)

Default names must not remain on key paths:

- Forbidden: `Rectangle 123`, `Group 456`, `Frame 789`
- Default names inside the background section are downgraded to info (allowed)
- Default names in the content section raise a warning (warn)

## Overlay Specification (R4/R5/R6)

### Modal page background (R4)

A modal page must contain a background clone frame (a full-frame clone of the list page, not a hand-redrawn copy):

```
弹窗-确认更换
├── 背景/养宠情况列表页    ← full-frame clone
├── 遮罩/50%
├── 弹窗卡片
└── toast/...
```

### Overlay z-order (R5)

After a mask (mask/overlay/dim), no background frame may appear again — otherwise the mask is ineffective:

```
✅ Correct: 背景 → 内容 → 遮罩 → 弹窗 → toast
❌ Wrong: 背景 → 遮罩 → 背景 (the mask ends up covered)
```

### Toast on Top (R6)

The toast must sit at the top of the structure tree (the last one or two child nodes).

## Naming Recognition

lint recognizes both Chinese and English naming:

| Purpose | Chinese | English |
|---|---|---|
| Mask | 遮罩、遮盖、浮层 | mask, dim, overlay |
| Toast | toast | toast |
| Background | 背景 | bg, background |
| Modal | 弹窗 | modal |

The section prefix `NN_` has no language requirement.

## Other Rules

- **R7**: No text attached directly under the root node (info)
- **R8**: Empty frame detection (info)
- **Hidden nodes**: nodes with `hidden="true"` and their subtrees skip checks

## Check Commands

```bash
ruby-figma-bridge lint "<url>" --out=lint.md       # check via MCP
ruby-figma-bridge lint --file=meta.xml             # offline check
ruby-figma-bridge lint --file=meta.xml --strict=true  # CI gate (warn→error)
```

---

# 中文版

# 图层组织规范

> 本文件是 `skills/ruby-figma-bridge/references/layer-organization.md`。
> 完整版见项目 `docs/layer-organization.md`，可执行规则见 `lib/figma_bridge/layer_lint.rb`。

## 核心原则

**命名即地址，重命名等于改接口。** 图层命名不是装饰，是程序可寻址的接口。

## 分区前缀（R1/R2）

顶层子帧必须带数字前缀，前缀与 z 序（从下到上）一致：

```
00_背景/...
01_顶部/导航
02_内容/卡片组
03_底栏/...
```

- 前缀格式：`NN_名称`，NN 为两位数字
- 同级子帧前缀必须递增，不得乱序（R2）
- 同前缀不得重复（R2 warn）

## 可寻址性（R3）

关键路径上不得残留默认名：

- 禁止：`Rectangle 123`、`Group 456`、`Frame 789`
- 背景区内的默认名降级为 info（允许）
- 内容区的默认名告警（warn）

## 浮层规范（R4/R5/R6）

### 弹窗页背景（R4）

弹窗页必须包含背景克隆帧（列表页的整帧 clone，而非手工重绘）：

```
弹窗-确认更换
├── 背景/养宠情况列表页    ← 整帧 clone
├── 遮罩/50%
├── 弹窗卡片
└── toast/...
```

### 浮层 z 序（R5）

遮罩（mask/overlay/dim）之后不得再出现背景帧——否则遮罩无效：

```
✅ 正确：背景 → 内容 → 遮罩 → 弹窗 → toast
❌ 错误：背景 → 遮罩 → 背景（遮罩被覆盖）
```

### Toast 置顶（R6）

toast 必须位于结构树最上层（最后一到两个子节点）。

## 命名识别

lint 同时识别中英文命名：

| 用途 | 中文 | 英文 |
|---|---|---|
| 遮罩 | 遮罩、遮盖、浮层 | mask, dim, overlay |
| Toast | toast | toast |
| 背景 | 背景 | bg, background |
| 弹窗 | 弹窗 | modal |

分区前缀 `NN_` 无语言要求。

## 其他规则

- **R7**：根节点下不得直接挂文本（info）
- **R8**：空帧检测（info）
- **隐藏节点**：`hidden="true"` 的节点及其子树跳过检查

## 检查命令

```bash
ruby-figma-bridge lint "<url>" --out=lint.md       # 连 MCP 检查
ruby-figma-bridge lint --file=meta.xml             # 离线检查
ruby-figma-bridge lint --file=meta.xml --strict=true  # CI 门禁（warn→error）
```
