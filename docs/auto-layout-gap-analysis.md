# figma-bridge Auto Layout / 编组能力缺口分析 + 竞品调研计划

**日期**：2026-12-22
**触发原因**：评分类色彩规范深磨报告中，Body 手工定位（lint R9 建议 Auto Layout）、第三分区行对齐振荡、counterAxisAlignItems=CENTER 只能走 Connector 直调不能走 recipe 编译，暴露工具在结构性布局操作上的能力短板。

---

## 一、当前已有能力层级

```
recipe schema v1 ops 暴露层
  set_text / set_fill / move / resize
  set_auto_layout / set_padding / set_item_spacing
  cover_text / clear_* / remove_node / flag_*
  (10 ops，无 wrap/create/reparent/reorder/convert)
  ─────────────────────────────────────
js_kit 编译层 (Figma JS 运行时)
  createAutoLayout / configAutoLayout / absPos
  setSizing / fixChildren / placeAt
  cloneInto / centerText / rect / shadow / hex / fonts / pickFont
  configAutoLayout 已支持 direction/itemSpacing/padding/
    primarySizing/counterSizing/primaryAlign/counterAlign
  但 recipe compile 只把 5 个字段传过来，align 两个丢了
  ─────────────────────────────────────
layer_lint 读层
  R9 info: "建议用 auto layout"（只说不做）
  R10 info: "group 该改用 frame"
  brief_v2 能读 layoutMode/itemSpacing 属性名
  ─────────────────────────────────────
Figma API 原生能力（完整）
  frame.layoutMode / .itemSpacing / .paddingTop/Right/Bottom/Left
  .primaryAxisSizingMode / .counterAxisSizingMode
  .primaryAxisAlignItems / .counterAxisAlignItems
  .layoutPositioning (ABSOLUTE)
  .constraints / .minWidth / .maxWidth / .minHeight / .maxHeight
  figma.createAutoLayout(direction)
  figma.createFrame() + appendChild
```

**核心矛盾**：Figma API 原生完整 → js_kit 大半有 → recipe schema v1 只暴露最小子集 → Agent 不能用 recipe 做结构性操作。

---

## 二、Report 里真实场景 + 对应缺口

| 场景 | 用户意图 | 能做 | 做不了 |
|---|---|---|---|
| Body 14 子节点 x=-4.5 手工定位，lint R9 建议 Auto Layout | 转 VERTICAL auto layout 让居中/间距自适应 | set_auto_layout 只给已有 frame 写属性；R9 只报 info | ① convert_to_auto_layout：读子节点坐标→推断方向/间距/padding→设 layoutMode→重算子节点 sizing |
| 第三分区 10 行"色块+标签" 手工对齐 1-3px 不齐 | 每行 wrap 成 HORIZONTAL auto layout 行容器 | 逐节点 move 修齐 | ② wrap_in_frame + reparent：选中子节点→新建 frame 包住→转 auto layout |
| Body 居中 counterAxisAlignItems="CENTER" | 主轴/交叉轴对齐 | recipe set_auto_layout 编译只写 layoutMode/itemSpacing/padding/sizing，**不写 align** | ③ recipe→JS 编译缺 primaryAxisAlignItems / counterAxisAlignItems 映射 |

---

## 三、缺的能力清单（按优先级 + 落地成本）

### P0：recipe→JS 编译层修复（低风险，0.5 天）

`recipe.rb` compile 层 `set_auto_layout` 分支只编译了：
```ruby
target.layoutMode = direction
target.itemSpacing = op.item_spacing            # 有
target.primaryAxisSizingMode = op.primary_sizing # 有
target.counterAxisSizingMode = op.counter_sizing # 有
# 缺：
target.primaryAxisAlignItems = ?               # ← 需要加
target.counterAxisAlignItems = ?               # ← 需要加
```

`recipe-v1.json` schema 也缺 `primary_align / counter_align` 字段。report 8.1 节 `counterAxisAlignItems = "CENTER"` 是 Connector 直调，不是 recipe 编出来的。

js_kit `configAutoLayout(frame, opts)` 已经支持：
```javascript
if (o.primaryAlign) frame.primaryAxisAlignItems = o.primaryAlign;
if (o.counterAlign) frame.counterAxisAlignItems = o.counterAlign;
```
只是 recipe 编译层没把对应字段传进去。

### P1：js_kit 加 3 个高层辅助方法（中等成本，1-2 天）

| 方法 | 做什么 | 代码量 | 依赖 |
|---|---|---|---|
| convertFrameToAutoLayout(frame, opts?) | 读子节点坐标推断 direction/均匀 itemSpacing，设 layoutMode，子节点 sizing 推断 HUG 或 FIXED | ~40 行 | 已有 configAutoLayout |
| wrapInFrame(children, name, layoutMode?) | 新建 frame，appendChild 所有 children，重新计算相对坐标 | ~20 行 | 已有 fixChildren |
| sortChildrenByPosition(frame, axis) | 按 x 或 y 排序 children 数组（auto layout 子节点顺序决定视觉位置） | ~15 行 | 无 |

### P2：recipe schema v2 扩展（高成本，3-5 天）

新增 5 个 op：
```
convert_to_auto_layout → target + direction(可省略) + item_spacing + padding + primary_align + counter_align
wrap_in_frame          → children[] + name + direction(可选)
reparent               → node + new_parent
reorder_children       → target + order(asc_x/asc_y/按 name)
set_sizing             → target + horizontal(FILL/HUG/FIXED) + vertical
set_constraints        → target + min_width + max_width + min_height + max_height
```

改动跨 schema / recipe.rb / brief_v2 / js_kit 四层，需要完整回归。

### P3：figma-measure 集成（长期）

lint R9 只报 info。将来：
- lint R9 检出"3+ 同类型子节点对齐" → figma-measure 量化间距均匀性 → 如果均匀 → 自动生成 convert_to_auto_layout recipe 草稿 → Agent 审核确认 → 执行
- 形成"检测 → 量化 → 生成 recipe → 人审 → 执行"闭环

---

## 五、竞品调研（2026-12-22）

调研对象：UiChemy（Node/Figma plugin）、Locofy.ai（LDM 研究论文）、Figma 官方 MCP server-guide skill、Python 生态、开源 Figma plugins

### 5.1 UiChemy — 检测驱动 + 自动转换 + 人工兜底（最完整的 Auto Layout 产品化方案）

**来源**：https://docs.uichemy.com/design-optimization/auto-layout/convert-your-design

核心思路是"检测 → 自动修复建议列表 → 一键应用 / 逐个人工确认"，8 步 Classic Workflow：
1. 检测阶段 **只做分类不做推断**：frame 有没有 Auto Layout、有没有冗余 wrapper、group 该转 frame、有没有 absolutely positioned 孤立节点、mask 能不能替代、有没有用 rectangle 当容器
2. 自动模式（Beta）：点击 Optimize 批量应用。**关键安全机制**：**先 duplicate 原设计再改副本**——跟我们 report 里"新建预览帧不碰原帧"的做法一致
3. 手动模式：分 6 大类别（Media & Vectors / Layer Cleanup / Shape Cleanup / Frames & Groups / Text & Divider / **Auto Layout**），每类有 High/Medium/Low 优先级 badge，每项有 Reveal in Figma / Check / Ignore / Restore 四按钮
4. Auto Layout 专门一类（Medium 优先级）：列出 `Frames Without Auto Layout` / `Leftover Frames After Auto Layout` / `Negative Auto Layout Gap` 三项检查项
5. **启发式**：没有显式算法描述，但"frame 有 3+ 子节点且均匀分布"的检测逻辑与我们 lint R9 类似

**取其精华**：
- **duplicate-before-edit 原则**：所有结构性操作先 clone 再改，原帧永不触碰 → 我们 recipe 里已有"新建预览帧"的实践，但应升级为 recipe schema 的硬性约定（convert_to_auto_layout 默认在副本帧上执行）
- **Auto Layout 专项 lint 清单**：我们 lint R9 只给 info，可升级为 3 项 R9a/R9b/R9c（对应 UiChemy 的 3 个检查项），加 severity（现在只有 info）
- **人工兜底不是缺陷**：UiChemy 不假装 AI 能 100% 推断，而是 Auto + Manual 并行。我们的 recipe flag_manual 已经支持这个模式，但 lint → recipe 的生成闭环还没打通

### 5.2 Locofy.ai LDM — 数据驱动的"结构推断"，不用规则引擎

**来源**：https://arxiv.org/abs/2507.16208（Large Design Models 论文 2025）

Locofy 的 Design Optimiser 是 LDM pipeline 的前置模块：
1. **Problem**："sub-optimal designs represent a significant portion of real-world design data"——真实设计文件大多数不是 Auto Layout 组织的
2. **解决方案**：用 proprietary ground truth dataset 训练一个"design structure inference model"
3. **核心步骤**：
   - **Group layers**（Figure 5）：视觉/语义相近的节点聚合成组（等价于我们 wrap_in_frame，但用学习到的分组而非硬编码启发式）
   - **Identify relational hierarchies**（父子/兄弟/语义容器）
   - **Apply Auto Layout**（Figure 6）：用推断的层级 + 组内坐标统计推断 layoutMode/itemSpacing/padding
4. **关键启发**：Locofy 用 **学习到的模型** 替代了硬编码规则引擎。对我们这种工具定位，这不现实——但启发是：**我们的启发式检测（lint R9）可以升级为"量化评分 + 置信度阈值"**，置信度高时自动生成 convert_to_auto_layout recipe，置信度低时只给建议

### 5.3 Figma 官方 MCP server-guide (figma-use SKILL.md) — Plugin API 最佳实践全集

**来源**：https://github.com/figma/mcp-server-guide（2.6K stars）

这是 Figma 官方 Agent 工作流的**操作手册**，SKILL.md 里有 48 条 Critical Rules，跟我们 Auto Layout 相关的 5 条：

| Rule | 内容 | 对我们的启示 |
|---|---|---|
| **Rule 12a** | 有结构关系的子节点一定要 `figma.createAutoLayout()` 不要 `createFrame + 绝对坐标` | 直接对照 report 里 Body 手工定位的反例。我们的 js_kit 已经有 `createAutoLayout`，recipe schema 要暴露 |
| **Rule 12b** | `layoutSizing*` vs `*AxisSizingMode` 是两个不同枚举，别 cross | 我们 recipe 的 primary_sizing / counter_sizing 字段映射正确，但 js_kit `configAutoLayout` 的注释应更清晰 |
| **Rule 12c** | `resize()` 会把 sizing modes 重置为 FIXED，所以 resize 必须在 setSizing 之前 | 我们 js_kit 已经遵守了这个顺序——**但 recipe compile 层要显式编码这个顺序，不能让 Agent 自由排列 op** |
| **Rule 34** | 任何操作都要先 `await figma.listAvailableFontsAsync()` + 加载字体 | report 里 CJK fallback 问题的根因之一。js_kit `pickFont` 已有，但 recipe schema 没有 load_font op |
| **Rule 44** | `return` 必须包含所有 created/mutated node IDs | 我们 recipe 编译的 JS 里 `return` 只给了 create 的 frame ID，move/set_fill 的节点没列全——Agent 下一轮对话就丢上下文了 |

**最关键的启发**：Rule 12a 的措辞 "Use auto-layout for containers that hold related children" 是**产品级的强指令**，不是 "建议"。我们 lint R9 应该从 info 升级为 warn，并且给 convert_to_auto_layout recipe 生成的能力。

### 5.4 Python 生态 —— 几乎空白

搜索 "figma python auto layout" 没有找到 Python SDK 里原生的 auto layout 操作封装。现有 figma-python SDK 主要是 REST API wrapper（读 metadata、下载图片），写操作通过 plugin bridge 执行 JS——跟我们现在的架构完全一样。**Python 端没有比我们好的做法**。

### 5.5 Figma API 原生能力汇总（我们可用的全部 primitive）

从官方 Plugin API 文档 + MCP server-guide skill 收集：

| API | 类型 | 我们已接入 |
|---|---|---|
| `figma.createAutoLayout(direction)` | constructor | js_kit 有 |
| `frame.layoutMode = 'HORIZONTAL' / 'VERTICAL' / 'GRID'` | property | recipe set_auto_layout 有 |
| `frame.itemSpacing / .paddingTop/Right/Bottom/Left` | property | recipe 有 |
| `frame.primaryAxisSizingMode / .counterAxisSizingMode` | property | recipe 有 |
| `frame.primaryAxisAlignItems / .counterAxisAlignItems` | property | **recipe 缺，js_kit configAutoLayout 有** ← P0 |
| `frame.layoutWrap = 'WRAP'` | property | 全新（Figma 最近支持 vertical wrap），我们完全没接 |
| `frame.layoutPositioning = 'ABSOLUTE'` | child property | js_kit absPos 有，recipe 缺 |
| `node.layoutSizingHorizontal / .layoutSizingVertical` | child property | js_kit setSizing 有，recipe 缺 |
| `node.constraints / .minWidth / .maxWidth` | property | 我们完全没接 |
| `node.appendChild / insertChild / removeChild` | parent method | recipe 没封装，js_kit 有基础 |
| `node.children = sorted_array` | reorder | 我们完全没接 |

---

## 六、精华汇总 & 落地优先级更新

综合竞品 + Figma 官方最佳实践，按收益/成本重新排序：

| 优先级 | 任务 | 收益 | 成本 | 竞品启发 |
|---|---|---|---|---|
| **P0（本周）** | recipe `set_auto_layout` 编译补 `primary_align / counter_align` | report 8.1 的 `counterAxisAlignItems=CENTER` 不必再走 Connector 直调 | 0.5 天：改 recipe schema + recipe.rb compile 分支 | MCP Rule 12a |
| **P0（本周）** | recipe compile 层显式编码顺序：resize → set sizing → set auto layout attrs | 避免 Agent 自由排列 op 导致 sizing 被重置 | 改 compile 层，op 数组内部强制顺序 | MCP Rule 12c |
| **P1（两周内）** | js_kit 加 `convertFrameToAutoLayout(frame, opts?)` | Body 手工定位 → VERTICAL auto layout 一行搞定 | 1 天：算法（读子节点→推断 direction/itemSpacing→设 layoutMode→子节点 reparent + sizing）+ safeToRetry 验证 | UiChemy Beta / Locofy Group layers step |
| **P1（两周内）** | js_kit 加 `wrapInFrame(children, name, layoutMode?)` | 第三分区"色块+标签"10 行 1-3px 不齐问题→ wrap 成 HORIZONTAL 行容器 | 0.5 天 | UiChemy Frames Without Auto Layout 的修复路径 |
| **P1（两周内）** | js_kit 加 `sortChildrenByPosition(frame, axis)` + `reparent(node, new_parent)` | 结构性重排能力 | 0.5 天 | MCP 有 appendChild/insertChild 但 recipe 没暴露 |
| **P2（v2 schema）** | recipe schema v2 扩展 5 个 op：convert_to_auto_layout / wrap_in_frame / reparent / reorder_children / set_sizing | Agent 写 recipe 时能做结构性修改 | 3 天：schema + 校验 + compile + 回归 | Locofy 推理 pipeline |
| **P2（lint 升级）** | R9 info → warn；R9a（Frames Without Auto Layout）/ R9b（Leftover Frames）/ R9c（Negative Gap） | lint 报告可直接驱动 recipe 自动生成 | 1 天 | UiChemy Auto Layout 检查清单 |
| **P2（新接 API）** | `layoutWrap='WRAP'` 支持；`constraints / minWidth / maxWidth` | 跨断点响应式布局 | 2 天 | Figma 2025 更新文档 |
| **P3（闭环）** | lint R9 检出 → figma-measure 量化间距均匀性 → 置信度高自动生成 recipe | 检测 → 量化 → 生成 → 人审 → 执行 | 5 天 | Locofy Design Optimiser 全流程 |
| **P3（安全强化）** | recipe 新增 `duplicate_first: true` 约定 + 强制原帧不动校验 | 结构性操作永不触碰原帧 | 2 天 | UiChemy duplicate-before-edit |

---

## 附录：原始竞品调研计划（已执行）

**Node 端**：
1. Figma 官方 plugin "Auto Layout"（figma-community/AutoLayout）
2. Framer / Builder.io / Locofy 的 Figma→Code pipeline 里的 layout handling
3. `figma-api` npm 包 + community plugins 里 auto layout 相关
4. Builder.io 的 dev-mode "AI → Auto Layout" feature

**Python 端**：
1. figma-python SDK + Auto Layout 支持
2. `figma-tools` 社区库
3. Any team using Python → Figma plugin bridge for layout

**Figma 原生 / MCP**：
1. 官方 MCP Server 的 `structureFigmaFile` + `createAutoLayout`
2. Figma Variables / Design Tokens 与 Auto Layout 的关系
3. Constraints 在跨 frame 布局中的处理

**调研维度**：
- convert 类功能（手工定位 → auto layout 的自动推断算法）
- wrap / reparent / reorder 的 API 设计
- constraints / min-max 尺寸的处理
- 批量 convert（一 frame 多区域）的安全回退策略
- 生成 diff patch 而非直接写入的"预演"机制
