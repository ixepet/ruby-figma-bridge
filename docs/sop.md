# ruby-figma-bridge Standard Workflow SOP (v0.5, entirely from hands-on debug/polish logs)

> v0.5 update (see docs/execution-report-还原度与图层组织-2026-12.md): established the project principle "fidelity is the floor, creativity is the ceiling"; added the pre-work gate and the layer-organization conventions.

## 0. Environment Self-Check (10 seconds before every session)
```bash
ruby bin/figma figma-doctor            # local checks: ruby/toml-rb/vips/config/scripts
ruby bin/figma figma-doctor --ping=true  # adds MCP handshake + whoami connectivity
```

## 1. Pre-Work Gate: Reference-Image Sampling + Element Mapping Table (Fidelity Floor)
When editing a design or creating from a reference image, **do not touch the canvas until this gate passes** (lesson from v2: a dark reference image was misread as light, forcing a full-page redo):
1. **Sample colors for real**: use `vips getpoint 参考图.png x y` on key spots (card base / button / text / badge); never pick colors from memory;
2. **Measure sizes**: use `vips crop 参考图.png out.png left top w h` to crop regions, zoom in, and measure spacing and ratios;
3. **Output the element mapping table**: every element in the reference → implementation plan → acceptance criterion; archive it with the polish log;
4. **Declare the fidelity tiers**:
   - L1 exact layer (colors / layout / spacing / fonts / variable bindings): every item must be verified against measured values;
   - L2 semantic layer (asset content): reuse the original assets in the file; substitutions and their rationale must be declared in writing;
   - L3 non-reproduction layer (the reference image's own AI watermarks / typos / incoherent copy): explicitly excluded, never carried into the design;
5. **Theme / style judgments must be backed by measured evidence** (background brightness, dominant hue); never conclude from gut feel.

## 2. Explore a File
```bash
ruby bin/figma figma-pages "<fileUrl>"                          # list pages
ruby bin/figma figma-inspect "<fileUrl>?node-id=1-2"          # node structure tree
ruby bin/figma figma-lint "<fileUrl>?node-id=1-2" --out=lint.md # ★ layer-organization health check (R1-R8; spec in docs/layer-organization.md)
# Offline check of saved metadata: ruby bin/figma figma-lint --file=meta.xml [--strict=true]
# Standard loop for a convention-cleanup round (validated in v5): figma-lint to locate issues → change layer organization only (zone frames / renames / re-clone) →
# pixel-diff the new screenshot against the pre-change baseline (figma-diff; require a 0 mismatched-pixel ratio) → figma-lint re-check to 0 warn → archive a version
```

## 3. One Command to Produce a Dev Brief
```bash
ruby bin/figma figma-brief "<fileUrl>?node-id=1-2" --out_dir=brief-out --with_motion=true
# Outputs: brief-out/brief.json (design_context + sparse re-fetch + tokens + code_connect + interactions)
#       brief-out/design.png (design screenshot — the baseline for pixel acceptance)
#       brief-out/asset-urls.txt (asset curl list; assets must be downloaded locally before being referenced!)
#       terminal prints FIDELITY_CHECKLIST (check off item by item during implementation)
```

## 4. Implement Code Per the Checklist (In Your Project, Not in Figma)

## 5. Pixel Acceptance Loop
```bash
ruby bin/figma figma-screenshot "<url>?node-id=1-2" --out=design.png   # save the design screenshot
# capture the rendered page as render.png via browser/Playwright (one shot per breakpoint)
ruby bin/figma figma-diff --design=design.png --render=render.png --out=diff.png
ruby bin/figma figma-verify "<url>" --node_ids="1-2,5-6" --renders="desktop.png,mobile.png" --out=verify-report.md
# fix per the heatmap → rerun → mismatched-pixel ratio approaches 0
```

## 6. Write Back When the Design Needs Edits (Inject the Battle-Tested JS_KIT)
```bash
ruby bin/figma figma-write "<fileUrl>" --code_file=fix.js --with_kit=1 --description="修复xx"
# JS_KIT (lib/js_kit.rb) built-ins:
#   FB.pickFont/mkText  call listAvailableFontsAsync first; auto-fall back to Alibaba PuHuiTi when a font is missing — never guess a family
#   FB.absOf/fixChildren  convert to relative coordinates before attaching children to a parent frame not at the origin (blood-and-tears lesson)
#   FB.coverText          text inside component instances can't be deleted → same-color cover + overlaid text
#   FB.bindPaint          bind color variables via paint.boundVariables (setBoundVariableForPaint errors in this environment)
#   FB.findPetImages      find 宠物立绘 instance child nodes by name (huaban-* are mostly ripple decorations; use with care)
#   FB.NL                 use String.fromCharCode(10) for multiline text, not "\n"
#   FB.centerText         async text centering; call sites must await (v3: without await, text flew out of the card)
#   FB.shadow             effects must include blendMode:"NORMAL"; omitting it fails the whole validation and try/catch silently swallows it (v4)
#   FB.cloneInto          cross-page clone & mount; a whole-frame clone can serve directly as a modal background page (v4)
#   FB.byName             address child nodes by name — naming is addressing; fix scripts rely entirely on it (v4)
```

## 7. Archive & Leave a Trail
```bash
ruby bin/figma figma-version "<fileUrl>" --title="养宠情况 v2" --description="浅色主题重做"
```

## 8. Session Snapshot & Sync (v0.6, Human-AI Collaboration Safety Model)
**End of round (mandatory after every AI round):**
```bash
ruby bin/figma figma-snapshot "<url>?node-id=..."   # save metadata XML + timestamp + git commit into docs/snapshots/<nodeId>/<ts>/
```
**Start of round (mandatory when the next conversation begins):**
```bash
ruby bin/figma figma-sync "<url>?node-id=..." --deep=true --out=sync.md
# prints a "human edits report": additions / deletions / modifications / rebuilds vs the snapshot (matched by ID; re-clones paired by name)
```
**Safety protocol (force-appended to the end of the sync report; the AI must obey it):**
- When a request like «apply my design changes to all related pages» is detected, **output the report first and let the user decide — writing directly is forbidden**;
- Before spreading, you must ask the user: **create new frames (copies, default, original untouched) or overwrite the original**;
- Any write operation requires explicit user confirmation first; **manual user edits are never overwritten**;
- `--deep=true` deep-thinking switch: the report appends an «intent-analysis hint block» prompting the AI to judge each change's intent one by one and list spread candidates.
**Known limits**: get_metadata does not include fill colors / text content / fonts, so color-related manual edits are invisible to sync (the report flags this; back-fill with get_design_context).

## 9. Orchestration Scaffolding (new in v0.15–v0.16; full rationale in docs/context-orchestration.md)

The outer loop that compensates for weak context-orchestration models — the tool remembers, sequences and routes; the model decides:
```bash
ruby-figma-bridge state --init "<url>?node-id=1-2" --goal="登录卡片"  # per-frame session (index auto-maintained)
ruby-figma-bridge brief "<url>?node-id=1-2" --out_dir=brief-out --session=true
# …implement in the project…
ruby-figma-bridge run --render=render.png      # diff + region attribution + recipe draft + phase advance (rounds/ node-isolated)
ruby-figma-bridge write "<url>" --recipe=<draft> --dry_run=true   # after filling TODO:bbox targets
ruby-figma-bridge write "<url>" --recipe=<draft> --confirm=true
ruby-figma-bridge version "<url>" --title="v1"                    # auto-records into the session
```
- Every round **starts** with `state --distill=true` (goal / status / next step) — the model never carries workflow memory itself;
- Multi-frame files: `state --all` overview; commands with a node URL auto-route to the right session (`--node` to select); `state --migrate` converts a legacy single session;
- Phase machine `brief → implement → diff → fix → verify → archive` is advanced by run automatically (pass→verify, fail→fix); manual override: `state --phase=…`;
- Recipe drafts fully validate: `remove_node` compiles with a PAGE guard; `flag_manual` (missing elements) intentionally emits no JS — route it through the figma-write code channel;
- Rounds beyond 20 fold into `journal_memory` (goal/progress/todos, rule-based, no LLM).

## Layer Organization Conventions (new in v0.5; full text in docs/layer-organization.md; auto-checkable with `figma-lint`)
1. **Zone numeric prefixes**: `00_背景 / 01_顶部 / 02_内容 / 03_底栏 / 04_安全区` — the prefix is both the z-order and the reading order;
2. **Name as address**: slash-hierarchical naming `zone/element/state` (e.g., `按钮/更换底`, `学生卡片/张小明-RENO`); scripts address nodes by name; renaming equals changing an interface;
3. **Frame as unit**: cards and modals each form a frame and can be cloned / moved / replaced as a whole; standard modal page = cloned background frame + mask + modal frame + (toast);
4. **Z-order = append order**: covering elements (mask / cover blocks / toast / floating text) must be explicitly appended last;
5. **Prefer auto-layout over absolute coordinates**: the structural way to reduce coordinate-type bugs (ongoing exploration).

## Iron Rules (verbatim from debug/polish logs; never violate)
1. Each run_typescript call ≤ 5 remote invocations (the 60s budget will blow up); use_figma returns ≤ 64KB (filter large lists before returning).
2. Always call `listAvailableFontsAsync()` first; fall back for any family that does not exist — never guess.
3. Child coordinates: if the parent frame is not at the origin → always use relative coordinates (or correct first with `FB.fixChildren`).
4. Inside component instances: no remove / appendChild; replace text with coverText overlays.
5. Bind variables with `paint.boundVariables = { color: { type: "VARIABLE_ALIAS", id } }`.
6. Visually inspect assets from a screenshot before use; temporary asset URLs must be downloaded locally (asset-urls.txt) — never write them into code.
7. For paid capabilities (generate_image / generate_vector_illustration / weave run), quote the cost and get confirmation before executing; weave requires completing the app.weavy.ai binding first.
8. After any change, always take a screenshot for visual inspection + archive with `figma-version`.
9. Before starting work, always sample the reference image and output the element mapping table; theme / color judgments must have measured evidence (lesson from the v2 theme misread).
10. effects must include `blendMode: "NORMAL"`; wrapping in try/catch is not safety — it silently swallows failures (lesson from the v4 shadow loss).
11. Name as address: keep the slash-hierarchical `zone/element/state` naming; fix scripts address nodes by name; renaming a node equals changing an interface.
12. Normalize subject images to their visible size, bottom-aligned, and keep them clear of text areas (lesson from the v4 pet image covering the pet name).

---

# 中文版

# ruby-figma-bridge 标准工作流 SOP（v0.5，全部来自实战 debug/polish log）

> v0.5 更新（见 docs/execution-report-还原度与图层组织-2026-12.md）：确立「还原度是底线、创意是上限」的项目原则；新增动工前门禁与图层组织规范。

## 0. 环境自检（每次开工前 10 秒）
```bash
ruby bin/figma figma-doctor            # 本地检查：ruby/toml-rb/vips/配置/脚本
ruby bin/figma figma-doctor --ping=true  # 加 MCP 握手 + whoami 连通性
```

## 1. 动工前门禁：参考图采样 + 要素对照表（还原度底线）
设计改图/按参考图创作时，**未通过本门禁禁止动手**（v2 把深色参考图误读成浅色、整页返工的教训）：
1. **色彩实测**：`vips getpoint 参考图.png x y` 采样关键位置（卡底/按钮/文字/徽章），禁止凭印象取色；
2. **尺寸测量**：`vips crop 参考图.png out.png left top w h` 裁切局部放大测量间距与比例；
3. **输出要素对照表**：参考图每个要素 → 实现方案 → 验收标准，随打磨记录归档；
4. **声明还原度分层**：
   - L1 精确层（色彩/布局/间距/字体/变量绑定）：必须逐项核对实测值；
   - L2 语义层（素材内容）：复用文件内原素材，替代关系与依据必须书面声明；
   - L3 不还原层（参考图自身的 AI 水印/错字/不连贯文案）：显式排除，不带进设计；
5. **主题/风格类判断必须有实测证据**（背景明暗、主色倾向），禁止凭观感下结论。

## 2. 探索文件
```bash
ruby bin/figma figma-pages "<fileUrl>"                          # 列页面
ruby bin/figma figma-inspect "<fileUrl>?node-id=1-2"          # 节点结构树
ruby bin/figma figma-lint "<fileUrl>?node-id=1-2" --out=lint.md # ★图层组织体检（R1-R8，规范见 docs/layer-organization.md）
# 离线体检已保存的 metadata：ruby bin/figma figma-lint --file=meta.xml [--strict=true]
# 规范清理轮标准闭环（v5 验证）：先 figma-lint 定问题 → 只改图层组织（分区帧/改名/重 clone）→
# 截图与改动前做像素 diff（figma-diff，要求不一致像素占比 0）→ figma-lint 复检 0 warn → 存档版本
```

## 3. 一条命令出开发 brief
```bash
ruby bin/figma figma-brief "<fileUrl>?node-id=1-2" --out_dir=brief-out --with_motion=true
# 产物：brief-out/brief.json（design_context + sparse补拉 + tokens + code_connect + interactions）
#       brief-out/design.png（设计截图，像素验收的靶子）
#       brief-out/asset-urls.txt（资产 curl 清单，必须下载到本地再引用！）
#       终端打印 FIDELITY_CHECKLIST（实现时逐条对照）
```

## 4. 按 checklist 实现代码（在你的项目里，不是在 Figma 里）

## 5. 像素验收闭环
```bash
ruby bin/figma figma-screenshot "<url>?node-id=1-2" --out=design.png   # 设计图落地
# 浏览器/Playwright 截渲染图 render.png（多断点各一张）
ruby bin/figma figma-diff --design=design.png --render=render.png --out=diff.png
ruby bin/figma figma-verify "<url>" --node_ids="1-2,5-6" --renders="desktop.png,mobile.png" --out=verify-report.md
# 按热力图修复 → 重跑 → 不一致像素占比趋近 0
```

## 6. 需要改图时用写回（注入久经考验的 JS_KIT）
```bash
ruby bin/figma figma-write "<fileUrl>" --code_file=fix.js --with_kit=1 --description="修复xx"
# JS_KIT（lib/js_kit.rb）内置：
#   FB.pickFont/mkText  字体先 listAvailableFontsAsync，找不到自动回退 Alibaba PuHuiTi，绝不猜 family
#   FB.absOf/fixChildren  子节点挂非原点父 frame 前先转相对坐标（血泪教训）
#   FB.coverText          组件实例内文字删不掉 → 同色遮盖+叠字
#   FB.bindPaint          paint.boundVariables 绑定 color 变量（setBoundVariableForPaint 在本环境报错）
#   FB.findPetImages      按名找宠物立绘实例子节点（huaban-* 多为波纹装饰，慎用）
#   FB.NL                 多行文字用 String.fromCharCode(10)，别用 "\n"
#   FB.centerText         async 居中文字，调用处必须 await（v3 未 await 文字飞出卡片）
#   FB.shadow             effects 必须带 blendMode:"NORMAL"，缺它整段校验失败且会被 try/catch 静默吞掉（v4）
#   FB.cloneInto          跨页面克隆挂载；整帧 clone 可直接当弹窗背景页（v4）
#   FB.byName             按名寻址子节点——命名即地址，修复脚本全靠它（v4）
```

## 7. 存档留痕
```bash
ruby bin/figma figma-version "<fileUrl>" --title="养宠情况 v2" --description="浅色主题重做"
```

## 8. 会话快照与同步（v0.6，人机协作安全模型）
**轮末（每轮 AI 操作结束必做）：**
```bash
ruby bin/figma figma-snapshot "<url>?node-id=..."   # 存 metadata XML + 时间戳 + git commit 到 docs/snapshots/<nodeId>/<ts>/
```
**轮初（下一轮对话开始必做）：**
```bash
ruby bin/figma figma-sync "<url>?node-id=..." --deep=true --out=sync.md
# 输出«人类修改报告»：相对快照的新增/删除/修改/重建（按 ID 匹配，重 clone 按名称配对识别）
```
**安全协议（sync 报告末尾强制附带，AI 必须遵守）：**
- 检测到«把我的设计修改应用到所有相关页面»类请求时，**强制先输出报告请用户判断，禁止直接开写**；
- 铺展前必须询问用户：**新建 frame（副本，默认，不覆盖原图）还是覆盖原图**；
- 任何写操作前须获用户明确确认；**用户手动修改永不覆盖**；
- `--deep=true` 深思考开关：报告附加«意图分析提示块»، 提示 AI 逐条判断修改意图并列出铺展候选。
**已知边界**：get_metadata 不含填充色/文字内容/字体，颜色类手动修改 sync 不可见（报告已标注，需 get_design_context 补拉）。

## 9. 编排外挂（v0.15–v0.16 新增；原理全文见 docs/context-orchestration.md）

补偿上下文编排弱模型的外层循环——工具负责记忆、排程、路由，模型只做决策：
```bash
ruby-figma-bridge state --init "<url>?node-id=1-2" --goal="登录卡片"  # 每 frame 独立会话（索引自维护）
ruby-figma-bridge brief "<url>?node-id=1-2" --out_dir=brief-out --session=true
# ……在项目里实现……
ruby-figma-bridge run --render=render.png      # diff + 区域归因 + recipe 草案 + 阶段推进（rounds/ 按节点隔离）
ruby-figma-bridge write "<url>" --recipe=<草案> --dry_run=true   # 先把 TODO:bbox 补成节点名
ruby-figma-bridge write "<url>" --recipe=<草案> --confirm=true
ruby-figma-bridge version "<url>" --title="v1"                    # 自动入档会话
```
- 每轮**开头**先 `state --distill=true`（目标/现状/下一步）——工作流记忆不放在模型里；
- 多 frame 文件：`state --all` 总览；带节点 URL 的命令自动路由到正确会话（`--node` 手动选择）；旧单会话用 `state --migrate` 迁移；
- 阶段机 `brief → implement → diff → fix → verify → archive` 由 run 自动推进（pass→verify，fail→fix），手动覆盖用 `state --phase=…`；
- recipe 草案整体可校验：`remove_node` 编译带 PAGE 防护；`flag_manual`（元素缺失）有意不产 JS——转 figma-write 代码通道；
- rounds 超 20 条自动折叠进 `journal_memory`（目标/进展/待办，纯规则无 LLM）。

## 图层组织规范（v0.5 新增，全文见 docs/layer-organization.md，可用 `figma-lint` 自动检查）
1. **分区数字前缀**：`00_背景 / 01_顶部 / 02_内容 / 03_底栏 / 04_安全区`，前缀即 z 序与阅读顺序；
2. **命名即地址**：`区/元素/状态` 斜杠分级命名（如 `按钮/更换底`、`学生卡片/张小明-RENO`），脚本按名寻址，改名等于改接口；
3. **帧即单元**：卡片、弹窗各自成 frame，可整体克隆/移动/替换；弹窗页标准结构 = 背景克隆帧 + 遮罩 + 弹窗帧 +（toast）；
4. **z 序即 append 顺序**：遮盖类元素（遮罩/遮盖块/toast/浮层文字）必须显式最后挂载；
5. **能用 auto-layout 就不用绝对坐标**：减少坐标类 bug 的结构性手段（持续探索中）。

## 铁律（debug/polish log 原文，不可违反）
1. 每次 run_typescript ≤5 个远程调用（60s budget 会炸）；use_figma 返回 ≤64KB（大列表先过滤再 return）。
2. 字体永远先 `listAvailableFontsAsync()`，不存在的 family 一律回退，不要猜。
3. 子节点坐标：父 frame 非原点 → 一律相对坐标（或先 `FB.fixChildren` 校正）。
4. 组件实例内部：不可 remove/appendChild，文字用 coverText 遮盖。
5. 变量绑定用 `paint.boundVariables = { color: { type: "VARIABLE_ALIAS", id } }`。
6. 素材先截图目检再用；资产临时 URL 必须下载到本地（asset-urls.txt），禁止写进代码。
7. 涉及付费能力（generate_image/generate_vector_illustration/weave run）先报价确认再执行；weave 先完成 app.weavy.ai 绑定。
8. 改动后必截图目检 + `figma-version` 存档。
9. 动工前必采样参考图并输出要素对照表；主题/色彩类判断必须有实测证据（v2 主题误读教训）。
10. effects 必须带 `blendMode: "NORMAL"`；包 try/catch 不等于安全——会静默失败（v4 阴影丢失教训）。
11. 命名即地址：保持「区/元素/状态」斜杠分级命名，修复脚本按名寻址；重命名节点等于修改接口。
12. 主体图片按可见大小归一化、底部对齐，且须避让文字区（v4 宠物图盖住宠物名教训）。
