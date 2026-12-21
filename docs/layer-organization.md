# Layer Organization Conventions

> Status: v0.5 first edition, abstracted from hands-on practice on the "养宠情况 (Pet Status)" pages v1–v4; still under active exploration.
> Why this is a standalone direction: layer organization decides whether fidelity can be "held" — naming determines whether scripts can address nodes, layering determines whether changes can be localized, and z-order determines whether rendering is correct. Every v4 fix script located nodes by layer name; nearly all coordinate-type bugs in v1–v3 came from unclear organization.

## 1. Zone Prefix

Split the top level into functional zones ordered by numeric prefixes; the prefix is both the z-order and the reading order. The source files (`305:2`, `824:186`) already use this convention, so we adopt it directly:

```
00_背景/...        page background image, texture (bottom layer)
01_顶部/...        status bar, navigation bar
02_内容/...        main content area (lists, card groups)
03_固定底栏/...    bottom action bar
04_安全区/...      system elements such as Home Indicator
```

- Benefits: the structure tree is readable at a glance; cloning or replacing a whole zone never damages other zones; acceptance review compares screenshots zone by zone.
- Our v4 list page has been rebuilt accordingly: `00_背景/山海纹理(深色)`, `01_顶部/白色导航栏`, `status/*`, `nav/*`, `学生卡片/*`.

## 2. Name as Address

Slash-hierarchical naming `zone/element/state`; scripts address nodes by name. All v4 fix scripts depend on this convention:

```js
// Example: how the v4 pet-image normalization fix script addresses nodes
for (const card of frame.children) {
  if (card.name !== "学生卡片/王小刚-焱虎") continue;
  for (const c of card.children) {
    if (c.name === "宠物立绘") { c.resize(153, 153); c.x = 105; c.y = 28; }
  }
}
```

- Naming format: `学生卡片/<学生>-<宠物>`, `按钮/<动作>底`, `按钮/<动作>文字`, `宠物立绘`, `萌宠币数量`, `等级菱形徽章`;
- **Renaming is changing an interface**: renaming a node breaks existing scripts; a rename must be accompanied by updates to the scripts and the docs;
- JS_KIT provides `FB.byName(parent, name)` / `FB.byNameAll(parent, frag)` wrappers for addressing;
- Counter-example: v1–v2 had many default names (`Rectangle 19537`, `Group 35867`, `image 1`) that could not be addressed, forcing scripts to guess by coordinates — exactly why early fixes were slow and error-prone.

## 3. Frame as Unit

Cards, modals, and nav bars are each their own frame; inner elements are mounted with relative coordinates:

- Clone / move / replace at "frame" granularity as a whole unit; never scatter individual nodes;
- Child coordinates are relative to the parent frame (take extra care when the parent frame is not at the origin — Iron Rule 3);
- Card frames are fully reusable: the 4 cards on the list page share one structure and differ only in data — they can later be extracted into components; after instantiation, drive the content with variable / text overrides.

## 4. Modal Page Pattern

The four-layer structure validated in v4 (used by both the add-coins modal `823:285` and the confirm modal `823:186`):

```
背景/养宠情况列表页   ← whole-frame clone of the list page (listFrame.clone()); the background stays in sync with the list page automatically
遮罩/50%             ← full-screen 50% translucent black, explicitly covering the background
弹窗卡片              ← white card frame, internally zoned as 00_标题/01_输入/02_快捷档/03_按钮
toast/...            ← floating layer, appended last, topmost z-order
```

- Benefits: a background change only requires editing the list page; re-cloning the modal page syncs it; the z-order of the mask and toast can never go wrong;
- For whole-frame clones use `FB.cloneInto`, or `clone()+appendChild+set relative coordinates`.

## 5. Z-Order = Append Order

In Figma the order of the children array is the render order; nodes appended later sit on top:

- Covering elements (mask, coverText cover blocks, toast, floating text) must be **explicitly appended last**;
- Text nodes should be appended after their background image (in v4 the pet name was appended after the pet portrait — double insurance against being covered);
- How to check: in the `get_metadata` structure tree, top to bottom is the z-order; during acceptance, cross-check occlusion relationships against the screenshots.

## 6. Component Instance Boundary

- Inside an instance you cannot remove / appendChild; replace text with `FB.coverText` (same-color cover + overlaid text);
- Content that needs structural modification must not be stuffed inside an instance — create a separate frame outside the instance; the instance only owns the "immutable part";
- When to extract a component: only once the structure is stable, it is reused in multiple places, and the content is parameterizable (e.g., student cards). Extracting too early turns "changing the structure" into the high-cost operation of "changing instances".

## 7. Auto-Layout First (ongoing exploration)

- If a layout can be expressed with auto-layout (hug / fill / pack), do not hand-place absolute coordinates — this structurally eliminates "coordinate drift" bugs;
- Both v3 and v4 listed "convert card-internal layouts to fixed auto-layout" as a candidate but did not implement it: existing nodes use absolute positioning, and the migration cost vs. benefit is still being evaluated;
- Next-phase exploration: build new card-type frames directly with auto-layout, and compare the edit cost and fidelity stability of the "absolute-positioning version" vs. the "auto-layout version".

## 8. Acceptance Checks (merged into FIDELITY_CHECKLIST)

1. Do the top-level zones carry numeric prefixes, and do the prefixes match the z-order;
2. Are the key nodes addressable by name (no default names like `Rectangle xxx` / `Group xxx` left on critical paths);
3. Do cards / modals each form their own frame, with children on relative coordinates;
4. Are the mask / toast / cover blocks at the top of the structure tree;
5. Is the modal-page background a whole-frame clone of the list page (not hand-redrawn, to avoid drift).

## 8.1 Auto Layout & Frame Management Rules (new in v0.11.0, aligned with official best practices)

### Auto Layout Usage Principles (official docs)
- **Prefer auto layout for layout containers**: containers with structured child relationships (stacking / side-by-side / alignment / spacing) should use auto layout rather than absolute positioning
- **R9 rule**: when a frame has 3+ same-type children aligned in a row, lint suggests using auto layout (info level)
- **Critical API order**: call `resize()` first, then set `primaryAxisSizingMode/counterAxisSizingMode` (resize silently resets them to FIXED)
- **FILL/HUG precondition**: a child's `layoutSizingHorizontal/Vertical = FILL/HUG` only takes effect when the parent is an auto-layout node
- **Absolute positioning**: inside an auto-layout, a child must first set `layoutPositioning = "ABSOLUTE"` before x/y can be freely assigned

### Frame vs Group vs Section (official docs)
| Feature | Group | Frame | Section |
|---|---|---|---|
| Auto Layout | ❌ | ✅ | ❌ |
| Fill / stroke / effects | ❌ | ✅ | ❌ |
| Clipping | ❌ | ✅ | ❌ |
| Prototype interactions | ❌ | ✅ | ❌ |
| Nesting | ✅ | ✅ | ❌ (top level only) |
| Typical use | Ad-hoc grouping & transforms | UI containers / screens / components | File organization / flow mapping |

- **R10 rule**: when a group's name implies container duties (card / container / list, etc.) and it has 2+ children, lint suggests switching to a frame (info level)

### Naming Rules (official docs)
- Use PascalCase for components (e.g., `CardContainer`, `CTA_Button`)
- Use clear, semantic layer names; avoid default names (`Frame1268`, `Group5`)
- Pair with annotations and dev resources to document behavior that is hard to convey visually

Naming-recognition note (v0.7): lint rules recognize both Chinese and English names — mask: 遮罩 / mask / dim / overlay, toast, background: 背景 / bg / background, modal: 弹窗 / modal; the zone prefix `NN_` has no language requirement. Other custom names are not guaranteed to be recognized by R4 / R5 / R6; reusing the aliases above is recommended.

## 9. Standard Loop for a Convention-Cleanup Round (validated in v5)

1. Run `figma-lint` for a health report and lock the warn / error list;
2. Change only the layer organization (create zone frames for grouping, rename default names, re-clone modal backgrounds) — **never touch visual parameters**; when a zone frame acts as a pure grouping container it must have `clipsContent=false` plus no fill, otherwise shadows get clipped;
3. Screenshot before and after the change and run a pixel diff (`figma-diff`); require the mismatched-pixel ratio to be 0 (v5 measured byte-identical MD5);
4. `figma-lint` re-check, target 0 error / 0 warn (info items may be intentionally kept per design intent, with a note);
5. Archive with `figma-version`; append the process to the polish log.

---

# 中文版

# 图层组织规范（Layer Organization Conventions）

> 状态：v0.5 首版，来自「养宠情况」v1-v4 实战抽象，持续探索中。
> 为什么是独立方向：图层组织决定还原度能否被"守住"——命名决定脚本能否寻址，分层决定改动能否局部化，z 序决定渲染是否正确。v4 的所有修复脚本都是按图层名字定位节点的；v1-v3 的坐标类 bug 则几乎都源于组织不清晰。

## 1. 分区数字前缀（Zone Prefix）

顶层按功能分区、数字前缀排序，前缀即 z 序与阅读顺序。原稿文件（`305:2`、`824:186`）已采用此约定，我们直接沿用：

```
00_背景/...        页面底图、纹理（最底层）
01_顶部/...        状态栏、导航栏
02_内容/...        主内容区（列表、卡片组）
03_固定底栏/...    底部操作栏
04_安全区/...      Home Indicator 等系统元素
```

- 好处：结构树一眼可读；克隆整区、替换整区时不会误伤别的区；验收时按区逐个截图对比。
- 我们的 v4 列表页已按此重建：`00_背景/山海纹理(深色)`、`01_顶部/白色导航栏`、`status/*`、`nav/*`、`学生卡片/*`。

## 2. 命名即地址（Name as Address）

斜杠分级命名 `区/元素/状态`，脚本按名寻址。v4 修复脚本全部依赖此约定：

```js
// 示例：v4 宠物图归一化修复脚本的寻址方式
for (const card of frame.children) {
  if (card.name !== "学生卡片/王小刚-焱虎") continue;
  for (const c of card.children) {
    if (c.name === "宠物立绘") { c.resize(153, 153); c.x = 105; c.y = 28; }
  }
}
```

- 命名格式：`学生卡片/<学生>-<宠物>`、`按钮/<动作>底`、`按钮/<动作>文字`、`宠物立绘`、`萌宠币数量`、`等级菱形徽章`；
- **改名等于改接口**：重命名节点会让存量脚本失效，重命名必须同步更新脚本与文档；
- JS_KIT 提供 `FB.byName(parent, name)` / `FB.byNameAll(parent, frag)` 封装寻址；
- 反例：v1-v2 大量默认名（`Rectangle 19537`、`Group 35867`、`image 1`）无法寻址，只能按坐标猜——这正是早期修复又慢又易错的原因。

## 3. 帧即单元（Frame as Unit）

卡片、弹窗、导航栏各自成 frame，内部元素相对坐标挂载：

- 整体克隆/移动/替换以「帧」为粒度，不散落单节点；
- 子节点坐标相对于父帧（父帧非原点时尤须注意，铁律 3）；
- 卡片帧可整体复用：列表页 4 张卡结构一致，仅数据不同——后续可进一步抽成组件（component），实例化后用变量/文本覆盖驱动内容。

## 4. 弹窗页标准结构（Modal Page Pattern）

v4 验证有效的四层结构（加币弹窗 `823:285`、确认弹窗 `823:186` 均采用）：

```
背景/养宠情况列表页   ← 整帧 clone 列表页（listFrame.clone()），背景自动与列表页同步
遮罩/50%             ← 全屏半透明黑，显式覆盖背景
弹窗卡片              ← 白卡 frame，内部按 00_标题/01_输入/02_快捷档/03_按钮 分区
toast/...            ← 浮层，最后挂载，z 序最高
```

- 好处：背景改动只需改列表页，弹窗页重 clone 即可同步；遮罩与 toast 的 z 序不会出错；
- 整帧 clone 用 `FB.cloneInto` 或 `clone()+appendChild+设相对坐标`。

## 5. z 序即 append 顺序（Z-Order = Append Order）

Figma 中 children 数组顺序即渲染顺序，后挂载的在上层：

- 遮盖类元素（遮罩、coverText 遮盖块、toast、浮层文字）必须**显式最后挂载**；
- 文字类节点应晚于其背景图挂载（v4 宠物名在宠物立绘之后 append，双保险不被盖住）；
- 检查方法：`get_metadata` 结构树自上而下即 z 序，验收时对照截图确认遮盖关系。

## 6. 组件实例边界（Component Instance Boundary）

- 实例内部不可 remove/appendChild，文字替换用 `FB.coverText`（同色遮盖+叠字）；
- 需要结构化修改的内容，不要塞进实例内部——在实例外另起 frame 实现，实例只负责「不可变部分」；
- 抽组件的时机：结构稳定、多处复用、内容可参数化（如学生卡片）再抽，过早抽组件会把「改结构」变成「改实例」的高成本操作。

## 7. Auto-Layout 优先（持续探索）

- 能用 auto-layout（hug/fill/pack）表达的布局，不用绝对坐标手摆——从结构上消除「坐标漂移」类 bug；
- v3/v4 均把「卡片内布局改为 auto-layout 固化」列为候选但未实施，原因：存量节点为绝对定位，迁移成本与收益待评估；
- 下一阶段探索：新建卡类帧直接采用 auto-layout，对比「绝对定位版」与「auto-layout 版」的修改成本与还原度稳定性。

## 8. 验收检查项（并入 FIDELITY_CHECKLIST）

1. 顶层分区是否带数字前缀、前缀与 z 序一致；
2. 关键节点是否可按名寻址（无默认名 `Rectangle xxx`/`Group xxx` 残留在关键路径上）；
3. 卡片/弹窗是否各自成帧、子节点是否相对坐标；
4. 遮罩/toast/遮盖块是否位于结构树最上层；
5. 弹窗页背景是否为列表页的整帧 clone（而非手工重绘，避免漂移）。

## 8.1 Auto Layout 与 Frame 管理规范（v0.11.0 新增，对齐官方最佳实践）

### Auto Layout 使用原则（官方文档）
- **布局容器优先使用 auto layout**：有结构化子节点关系（堆叠/并排/对齐/间距）的容器应使用 auto layout，而非绝对定位
- **R9 规则**：frame 有 3+ 同类型子节点且对齐排列时，lint 会提示建议使用 auto layout（info 级别）
- **关键 API 顺序**：先 `resize()` 再设 `primaryAxisSizingMode/counterAxisSizingMode`（resize 会静默重置为 FIXED）
- **FILL/HUG 前提**：子节点的 `layoutSizingHorizontal/Vertical = FILL/HUG` 仅在父节点是 auto-layout 时有效
- **绝对定位**：auto-layout 内子节点需先设 `layoutPositioning = "ABSOLUTE"` 才能自由设置 x/y

### Frame vs Group vs Section（官方文档）
| 特性 | Group | Frame | Section |
|---|---|---|---|
| Auto Layout | ❌ | ✅ | ❌ |
| 填充/描边/效果 | ❌ | ✅ | ❌ |
| 裁剪 | ❌ | ✅ | ❌ |
| 原型交互 | ❌ | ✅ | ❌ |
| 嵌套 | ✅ | ✅ | ❌（仅顶层） |
| 适用场景 | 临时分组变换 | UI 容器/屏幕/组件 | 文件组织/流程梳理 |

- **R10 规则**：group 节点名字暗示容器职责（card/container/list 等）且有 2+ 子节点时，lint 会提示建议改用 frame（info 级别）

### 命名规范（官方文档）
- 组件使用 PascalCase（如 `CardContainer`、`CTA_Button`）
- 图层使用清晰语义化命名，避免默认名（`Frame1268`、`Group5`）
- 可配合 annotations 和 dev resources 说明难以视觉传达的行为

命名识别说明（v0.7）：lint 规则同时识别中英文命名——遮罩/mask/dim/overlay、toast、背景/bg/background、弹窗/modal；分区前缀 `NN_` 无语言要求。其余自定义命名不保证被 R4/R5/R6 识别，建议沿用上述别名。

## 9. 规范清理轮标准闭环（v5 验证有效）

1. `figma-lint` 出体检报告，锁定 warn/error 清单；
2. 只改图层组织（建分区帧归组、默认名改名、弹窗背景重 clone），**不动视觉参数**；分区帧作纯分组容器时必须 `clipsContent=false`＋无填充，否则阴影会被裁切；
3. 改动前后截图做像素 diff（`figma-diff`），要求不一致像素占比为 0（v5 实测 MD5 字节级一致）；
4. `figma-lint` 复检目标 0 error / 0 warn（info 可按设计意图有意保留并注明）；
5. `figma-version` 存档，过程追加 polish log。
