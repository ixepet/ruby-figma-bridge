# CHANGELOG

## v0.12.2 — SKILL front matter 修复与 README 完善

- **SKILL.md**：修复 YAML front matter 解析错误（description 折为单行、`requires` 值加引号），
  此前 GitHub 页面报 `could not find expected ':'`，Agent 加载 Skill 会失败
- **README**：顶部新增 Gem Version / CI / License 徽章；删除本地绝对路径；gem 已发布，更新安装说明
- **CHANGELOG**：清理历史条目中的本地绝对路径
- **release.yml**：新增「版本已发布则跳过推送」幂等守卫，GitHub Release 已存在时改为编辑

## v0.12.1 — 许可证改为 BSD-3-Clause，发布流程对齐 powertom 规范

### 变更
- **LICENSE**：MIT → BSD-3-Clause
- **gemspec**：license 字段更新，metadata 对齐 powertom 风格
- **Rakefile**：引入 `bundler/gem_tasks`（提供 `rake release`）
- **release.yml**：OIDC trusted publishing + Sigstore attestation + 自动创建 GitHub Release
- **仓库清理**：移除本地配置与内部开发文档；README / CHANGELOG / docs 清理内部会话工具相关引用
- **测试修复**：配置相关测试回退到 `config/mcp.example.toml`，示例配置补齐 `skills` 映射；修复 `scripts/figma-gen-icon.rb` 语法错误

## v0.12.0 — 项目更名：figma-bridge → ruby-figma-bridge

> 全面改名（用户确认）：gem 名、CLI 命令、模块名、目录名、环境变量、配置目录全部更换。

### 变更清单
- **Gem 名**：`figma-bridge` → `ruby-figma-bridge`
- **CLI 命令**：`figma-bridge` → `ruby-figma-bridge`（`bin/figma-bridge` → `bin/ruby-figma-bridge`）
- **兼容 shim**：`bin/figma` → `bin/ruby-figma`
- **模块名**：`FigmaBridge` → `RubyFigmaBridge`
- **目录名**：`lib/figma_bridge/` → `lib/ruby_figma_bridge/`，`lib/figma_bridge.rb` → `lib/ruby_figma_bridge.rb`
- **Gemspec**：`figma-bridge.gemspec` → `ruby-figma-bridge.gemspec`
- **Skills 目录**：`skills/figma-bridge/` → `skills/ruby-figma-bridge/`
- **环境变量**：`FIGMA_BRIDGE_CLI` → `RUBY_FIGMA_BRIDGE_CLI`，`FIGMA_BRIDGE_CONFIG` → `RUBY_FIGMA_BRIDGE_CONFIG`
- **配置目录**：`.figma-bridge/` → `.ruby-figma-bridge/`，`~/.config/figma-bridge/` → `~/.config/ruby-figma-bridge/`
- **client_info.name**：配置文件中从 `figma-bridge` 改为 `ruby-figma-bridge`

### 保持不变（避免误伤）
- 脚本文件名（`figma-doctor.rb`、`figma-brief.rb` 等）不变
- `FIGMA_OAUTH_TOKEN`、`FIGMA_MCP_URL` 等 Figma 相关环境变量不变
- `figma.com`、`mcp.figma.com` 等 URL 不变
- `use_figma`、`get_figjam` 等 Figma MCP 工具名不变

### 注意事项
- 项目根目录名需手动重命名（会话工作目录无法自改）
- 已有配置文件中的 `client_info.name` 可手动更新，不影响功能
- 旧的 `FIGMA_BRIDGE_CONFIG` 环境变量需改为 `RUBY_FIGMA_BRIDGE_CONFIG`

## v0.11.0 — Figma 官方最佳实践对齐（图层/自动布局/Frame 管理调研优化）

> 调研来源：Figma 官方 Plugin API 文档、figma/mcp-server-guide（figma-use SKILL.md + gotchas.md + plugin-api-patterns.md）、OpenAI plugins figma skill、「Structure your Figma file for better code」官方开发者文档。

### JS_KIT 新增（对齐官方 plugin-api-patterns）
- **`createAutoLayout(direction, name)`**：官方推荐的布局容器创建方式（替代 createFrame）
- **`configAutoLayout(frame, opts)`**：安全配置 auto-layout 属性，内置「先 resize 再设 sizing modes」正确顺序
- **`absPos(node, x, y)`**：auto-layout 内绝对定位（layoutPositioning: "ABSOLUTE"）
- **`setSizing(node, horizontal, vertical)`**：安全设置 FILL/HUG（检查父节点是否为 auto-layout）
- **`collectIds(created, mutated)`**：返回受影响节点 ID（官方模式：调用间无状态持久化）
- **`isType/isFrame/hasLayout`**：节点类型检查（官方 gotchas：访问属性前检查类型）
- **`switchPage(pageName)`**：安全页面切换（官方：每次调用只切一次页面）
- **`placeAt(node, x, y)`**：处理 create*() 默认 (0,0) 堆叠问题

### Recipe 编译器新增 auto-layout ops
- **`set_auto_layout`**：direction/item_spacing/padding/primary_sizing/counter_sizing
- **`set_padding`**：top/right/bottom/left
- **`set_item_spacing`**：spacing
- **修复**：编译产物中 `figma.notify` 改为 `console.warn + throw`（官方：MCP 上下文中 figma.notify 不存在）
- **schema 更新**：recipe-v1.json 新增 3 个 op 及配套字段

### Layer Lint 新增 R9/R10 规则
- **R9 (auto-layout 建议, info)**：frame 有 3+ 同类型子节点且对齐排列时，建议使用 auto layout（官方最佳实践）
- **R10 (group vs frame, info)**：group 节点名字暗示容器职责（card/container/list 等）且有 2+ 子节点时，建议改用 frame

### Heuristics 新增官方 pitfalls（9 条）
- `resize_before_sizing_modes`：resize 会静默重置 sizing modes 为 FIXED
- `create_at_origin_stacking`：create*() 默认放在 (0,0)
- `page_switch_once_per_call`：每次 use_figma 只切一次页面
- `fill_hug_requires_auto_layout_parent`：FILL/HUG 要求父节点是 auto-layout
- `append_before_sizing`：先 appendChild 再设 FILL/HUG
- `notify_not_in_mcp`：figma.notify 在 MCP 上下文中不存在
- `node_type_check`：访问属性前检查节点类型
- `return_node_ids`：必须返回受影响的节点 ID
- `layout_positioning_absolute`：auto-layout 内绝对定位需 layoutPositioning
- `stretch_requires_fixed_axis`：STRETCH 要求对应轴为 FIXED

### Brief v2 增强
- 从 metadata XML 属性中提取 auto-layout 信息（layoutMode/itemSpacing/padding/sizing modes）

### 测试
- RSpec：**183 examples 全绿**（10 个 spec 文件，新增 v011_optimizations_spec.rb 24 examples）
- minitest：**103 runs 全绿**

## v0.10.0 — Phase 7-12 + 第三篇 + 第四篇 + 附篇（剩余全部阶段完成）

### Phase 10：状态机 JSON（地基）
- **新增 `lib/figma_bridge/status.rb`**：`{status, code, message, next_action, evidence}` 统一输出
  - status 四态：DONE / NEEDS_FIX / NEEDS_CONFIRM / BLOCKED
- **新增 `lib/figma_bridge/error_codes.rb`**：错误码注册表（只增不删），含 default_next_action
- **新增 `docs/error-codes.md`**：错误码文档

### Phase 7：brief v2（压缩输出）
- **新增 `lib/figma_bridge/brief_v2.rb`**：布局骨架 + tokens 映射 + 待实现清单 + 验收点

### Phase 8：diff 归因
- **新增 `lib/figma_bridge/diff_attribution.rb`**：top_regions + kind + likely_cause + suggested_recipe
  - 内置 7 类归因规则（offset/size/color/text/radius/shadow/z-order）

### Phase 9 + 第三篇 + 附篇：recipe 编译器 + Schema 治理 + TOML 支持
- **新增 `lib/figma_bridge/recipe.rb`**：声明式 recipe 编译器
  - 支持 op：set_text/set_fill/move/resize/cover_text/clear_text/clear_fill
  - Schema 校验（shape 层，错误定位到 `/ops/0/hex` 级字段路径）
  - 编译为 JS_KIT 可执行 JS
  - dry_run 预览（不写 Figma）
  - 按扩展名分发 `.json`/`.toml`（不做内容嗅探）
  - TOML 深层 stringify 键（toml-rb 符号键转字符串）
- **新增 `lib/figma_bridge/schema_validator.rb`**：JSON Schema 校验器（优先 json_schemer，内置简化校验兜底）
- **新增 `schemas/`**：recipe-v1.json（additionalProperties: false）、status-v1.json、run-v1.json
- **`scripts/figma-write.rb` 更新**：支持 `--recipe=FILE`、`--dry_run=true`、`--json`
  - 四层管道：shape → semantic → compile → dry_run
  - dry_run 默认不写 Figma，写入需 --confirm=true

### Phase 11：heuristics 知识库
- **新增 `heuristics/`**：layout.yml、diff_attribution.yml、typography.yml、figma_pitfalls.md
- **新增 `heuristics/recipes/`**：JSON/TOML 示例 + CASES.md（3 个 few-shot 案例）

### Phase 12：Skill 配方化
- **SKILL.md v2**：状态机路由表格 + recipe 模式 + 明确禁止四条（CI 可检查）

### 第四篇：实战评测框架
- **新增 `datasets/`**：README（数据集分级/版本冻结/脱敏要求）+ EXPERIMENT_SOP.md（实验红线）
- **新增 `schemas/run-v1.json`**：运行日志 schema（含 dataset_version、snapshot_hash、failure_layer）
- **`.gitignore`**：datasets/private/ 和 datasets/holdout/ 不入库

### 测试
- RSpec：**159 examples 全绿**（9 个 spec 文件，新增 status_machine_spec.rb 48 examples）
- minitest：**103 runs 全绿**
- gemspec 更新：打包包含 `schemas/*.json` 和 `heuristics/**/*`

## v0.9.0 — Phase 4/5/6：Gemspec + Skill 化 + CI（Gem 化完成）

### Phase 4：Gemspec + 本地构建验证
- **新增 `ruby-figma-bridge.gemspec`**：包含 `bin/`、`lib/`、`scripts/`、`config/mcp.example.toml`、`skills/`、README/CHANGELOG/LICENSE
- **新增 `Rakefile`**：test/spec/build/install 任务
- **新增 `LICENSE`**（MIT）
- **新增 `Gemfile`**
- **验证**：`gem build` 成功，`gem install --local` 后 `ruby-figma-bridge --version` / `list` 正常
- **`required_ruby_version >= 2.6`**（代码在 2.6.10 和 4.0.9 均验证兼容）

### Phase 5：Skill 文件 + skill export
- **新增 `skills/ruby-figma-bridge/SKILL.md`**：When to use / When NOT / Prerequisites / Workflow / Command index / Iron rules（九条）/ References / 版本对齐
- **新增 `skills/ruby-figma-bridge/references/`** 四份文档：sop.md、fidelity-checklist.md、layer-organization.md、troubleshooting.md
- **新增 `lib/figma_bridge/skill_export.rb`**：导出逻辑（已存在无 --force 拒绝、不写 token、输出文件清单）
- **CLI 新增 `skill export` 子命令**：`ruby-figma-bridge skill export --to=PATH [--force]`（CLI 层拦截，不经过脚本分发）
- **新增 `spec/skill_export_spec.rb`**（6 examples）

### Phase 6：CI + 发布 + 文档
- **新增 `.github/workflows/ci.yml`**：Ruby 3.1/3.2/3.3 矩阵测试 + gem 构建验证 + syntax 检查 + token 泄漏扫描
- **新增 `.github/workflows/release.yml`**：tag 推送触发 RubyGems 发布
- **README 新增**：安装说明（RubyGems/源码/免安装）、快速开始、Skill 安装

### 测试
- RSpec：**111 examples 全绿**（8 个 spec 文件）
- minitest：**103 runs 全绿**（10 个测试文件）

## v0.8.2 — Phase 3：RSpec 测试套件（spec/）
- **新增 `spec/` 目录**：7 个 RSpec spec 文件，**105 examples 全绿**
  - `spec_helper.rb` + `.rspec` 配置
  - `args_spec.rb`（8 examples）：参数解析、JSON coerce、裸 flag
  - `figma_url_spec.rb`（14 examples）：design/branch/make/board/slides URL 解析
  - `layer_lint_spec.rb`（30 examples）：R1-R8 规则、strict 模式、英文命名、extract_xml 兜底
  - `session_diff_spec.rb`（11 examples）：增删改/重建配对/浮点容差/协议块
  - `mcp_client_spec.rb`（11 examples）：mock server 端到端、HTTP 401/500/坏 JSON、协议版本 env
  - `pixel_diff_spec.rb`（7 examples）：vips 像素 diff（无 vips 时 skip）
  - `config_spec.rb`（24 examples）：TOML 加载、六级查找优先级、cfg_get 兼容
- **新增 `run_specs.sh`**：通过 rbenv Ruby 4.0.9 运行 RSpec（系统 Ruby 2.6.10 无 RSpec）
- **新增 `Gemfile`**：为 Phase 4 gemspec 做准备
- **兼容性验证**：全部既有 minitest 测试在 Ruby 4.0.9 下同样全绿，代码库双版本兼容
- **保留 `test/` minitest 套件**（103 runs）：双测试框架并行，minitest 在 2.6.10 跑、RSpec 在 4.0.9 跑

## v0.8.1 — Phase 2：配置多级查找 + doctor --json
- **新增 `lib/figma_bridge/config.rb`**：多级配置查找（§4.3 契约）
  - 查找顺序：`--config=PATH` → `ENV["RUBY_FIGMA_BRIDGE_CONFIG"]` → `./.ruby-figma-bridge/mcp.toml`（项目级，从 cwd 向上查找）→ `~/.config/figma-bridge/mcp.toml`（用户级）→ `<project>/config/mcp.toml`（旧版兼容）→ gem 自带 `config/mcp.example.toml`（仅提示）
  - `Config.find` 返回 `[path, source_symbol]`，`Config.load_with_source` 返回 `[cfg, path, source]`
  - 未找到时给出含完整查找顺序的友好错误信息
- **新增 `config/mcp.example.toml`**：gem 自带示例配置（不含真实 token）
- **`figma.rb` 接入新查找**：`load_config` 无参时走多级查找；`connect` 命中 example 配置时打印警告；保留 `CONFIG_TOML/CONFIG_JSON` 常量向后兼容
- **`figma-doctor.rb` 重写**（§4.4 契约）：
  - `--json` 输出稳定结构 `{ok, checks:[{name,status,detail,hint}]}`
  - 状态三态：`pass` / `warn`（缺可选依赖给 hint 不失败）/ `fail`（关键问题 exit 1）
  - 新增检查项：rexml、node、playwright（缺失均 warn + 修复命令 hint）
  - 打印当前命中的配置文件路径及来源（哪一级命中）
  - `--ping=true` 增加 planKey 检查
- **`args.rb` 行为变更**：裸 `--flag`（无 `=value`）现在解析为 `true`（此前为 `nil`），支持 `--json` 、`--ping` 等布尔开关的自然写法；`--key=value` 行为不变
- **测试**：新增 `test_config_lookup.rb`（20 runs，覆盖六级查找优先级/加载/错误信息）；`test_args.rb` 新增裸 flag 用例；全量 **103 runs 全绿**（10 个测试文件）

## v0.8.0 — Phase 1：目录重构 + CLI 子命令分发（Gem 化第一步）
- **目录重构**：`lib/*.rb` → `lib/figma_bridge/*.rb`（11 个文件移动），`lib/figma_bridge.rb` 为统一入口
- **新增 `lib/figma_bridge/version.rb`**：`RubyRubyFigmaBridge::VERSION = "0.8.0"`
- **新增 `lib/figma_bridge/cli.rb`**：子命令分发，短名映射（doctor/brief/lint/diff/write/version/snapshot/sync/skill → figma-* 脚本），兼容完整脚本名
- **新增 `bin/ruby-figma-bridge`**：可执行入口，`lib` 加入 load path，支持直接执行 `./bin/ruby-figma-bridge <subcommand>`
- **`bin/ruby-figma` 改为兼容 shim**：打印废弃警告后转发到新 CLI，旧命令名（figma-doctor）自动转换为短名（doctor）
- **修复路径问题**：`figma.rb` 的 `CONFIG_TOML/CONFIG_JSON` 从 `../config/` 改为 `../../config/`（`__dir__` 深度变化）
- **CLI 新增 `list` 命令**：列出核心子命令映射 + 全部可用命令
- **测试更新**：4 个测试文件的 require 路径更新；`test_scripts.rb` 的 lib syntax 检查扩大到 `lib/figma_bridge/*.rb`；全量 **81 runs 全绿**
- **README**：更新目录结构、用法示例，新增「从 bin/figma 迁移到 bin/ruby-figma-bridge」对照表
- **执行文稿**：`docs/execution-plan.md`（Gem 化 + Skill 化完整执行计划，Phase 0-12 + 三篇评审）

## v0.7.0 — 代码审查整改（mcp_client/figma/brief/layer_lint/pixel_diff/session_diff/js_kit/doctor/write）
- **mcp_client.rb**：HTTP 非 2xx 先抛带状态码+body 前 500 字符的 McpError（不再抛 JSON::ParserError 淹没真实错误）；200 但 body 非 JSON 也抛友好 McpError；notify 检查 2xx 否则 warn；PROTOCOL_VERSION 支持 `MCP_PROTOCOL_VERSION` 环境变量覆盖；SSE 单响应假设与连接不复用均写明注释
- **figma.rb**：`whoami` 统一 unwrap（与 raw/call 返回形状一致）；SESSION_TOOLS 增加维护注释；ensure_session! 递归安全注释（poll_video 的 tries/interval 本已可配置，无需改动）
- **brief.rb**：sparse 判定改为显式字段检查（`sparse_response?`，文本命中不再误触发）；metadata 子节点 ID 复用 LayerLint 解析（`metadata_child_ids`，尾部说明文本不再干扰）；sparse 补拉增加进度输出；截图支持 `screenshot_out` 在 lib 层落地 PNG、brief 只存路径/尺寸元数据（figma-brief 脚本同步 simplification）
- **layer_lint.rb**：R2 增加同前缀重复 warn；R4/R5/R6 增加英文命名识别（mask/dim/overlay/bg/background/modal）；extract_xml 增加标签起点兜底与 <?xml?> 声明跳过
- **pixel_diff.rb**：对齐逻辑改为«先 crop 到 min 尺寸再 embed»（embed 画布永远 >= 源图，消除边界报错歧义）；结果增加 `sample_count` 与 `mismatch_pixels`；vipsheader 抽象为 `vipsheader_bin` 供 doctor 复用
- **session_diff.rb**：pair_rebuilt 按 [name,type] 建索引，配对 O(n*m) → O(n+m)
- **js_kit.rb**：hex 支持 3 位色值展开并注明仅支持 #RGB/#RRGGBB；shadow 的 catch 改为 console.warn（不再静默吞错）；bindPaint 注明仅支持 fills[0] SOLID
- **figma-doctor**：新增 vipsheader 检查项（失败附安装命令）
- **figma-write**：新增写操作确认门禁——必须显式 `--confirm=true` 才执行（v0.6 安全模型落到代码层）
- 测试新增 8 个用例（HTTP 401/500/坏 JSON、协议版本 env 覆盖、R2 重复前缀、英文命名、extract_xml 兜底、pixel_diff embed 分支与样本数字段、sparse 判定、metadata_child_ids、JS_KIT hex），全量 **81 runs 全绿**
- 顺手修复 4 处此前混入的阿拉伯字符（mcp_client/session_diff/figma-sync 注释），并建立广谱外语字符扫描习惯

## v0.6.0 — 会话快照与同步（figma-snapshot / figma-sync，人机协作安全模型）
- 新增 `lib/session_diff.rb`：快照差异引擎——按节点 ID 匹配比较 name/type/x/y/w/h/hidden（浮点容差 0.01）；未匹配节点按 (名称,类型) 配对识别«重建/重克隆»（配对后整棵子树一并消费，避免父子重复报告；子树签名多重集比较判定结构是否一致）
- 新增 `scripts/figma-snapshot.rb`：轮末快照，存 metadata XML + snapshot.json（时间戳/git commit/节点统计）到 `docs/snapshots/<nodeId>/<ts>/`，支持离线 `--file` 模式与可选截图
- 新增 `scripts/figma-sync.rb`：轮初对照，输出«人类修改报告»（新增/删除/修改/重建）；`--deep=true` 深思考开关附加«意图分析提示块»；报告末尾**强制附带安全协议**：检测到«应用到所有相关页面»类请求时先出报告请用户判断、铺展前必须询问«新建 frame（默认）还是覆盖原图»、未经确认禁止写操作、用户手动修改永不覆盖
- 新增 `test/test_session_diff.rb`（10 runs 54 assertions）；全量 67 runs 全绿；命令注册至 27 个
- 犬食演示完整闭环：快照 → 模拟手动修改（备注下移 20px）→ sync 精确检出 `y: -425 → -405（Δ+20)` → revert → sync 报告«未检测到任何变化»；演示报告存档 `docs/snapshots/demo-sync-report.md`
- SOP 新增第 8 节「会话快照与同步」

## v0.5.1 — 养宠情况 v5：figma-lint 驱动规范清理轮（0 warn、零视觉回归）
- 用 figma-lint 犬食报告驱动清理：四张学生卡片归入新建 `02_内容/学生卡片列表` 分区帧（纯分组容器 clipsContent=false）、两个弹窗页背景重新整帧 clone 同步并保持 z 序、四处默认名节点改名
- 验收双工具链：v5 截图与 v4 截图 **MD5 字节级完全一致**（零视觉回归）；figma-lint 复检 **0 error / 0 warn**（剩余 17 info 均为设计上可接受），可寻址命名 94.9%→95.9%
- Figma 版本存档 `2435016526314246192`；polish log 追加 v5 章节（含«lint 定问题→改组织→像素 diff 证明零回归»标准闭环与分区帧 clipsContent 坑）

## v0.5.0 — figma-lint：图层组织体检命令（执行报告下一阶段第 1 项落地）
- 新增 `lib/layer_lint.rb`：图层组织体检引擎——REXML 解析 get_metadata 结构树（自动裁尾部说明文本、跳过隐藏节点），R1-R8 规则（分区前缀/前缀 z 序/默认名可寻址性/弹窗背景克隆帧/浮层 z 序 error/toast 置顶/根下文本/空帧），背景装饰区默认名降级 info，弹窗浮层命名豁免 R1，strict 模式 warn→error，markdown 报告（超长名称截断）
- 新增 `scripts/figma-lint.rb`：在线模式（连 MCP）+ 离线 `--file=` 模式；存在 error 时退出码 1（CI 门禁）；注册进 `config/mcp.toml` skills（25 个命令）
- 新增 `test/test_layer_lint.rb`：20 runs 68 assertions，fixture 覆盖每条规则+干净树+strict+隐藏节点+尾部文本裁剪+离线模式；`run_tests.sh` 纳入，全量 57 runs 全绿
- 犬食：对真实页面 `809:2`（389 节点）体检——0 error / 8 warn / 17 info，报告存档 `docs/lint/lint-report-809-2.md`；warn 为真实规范偏差（4 张学生卡片缺 NN_ 分区前缀、原稿遗留默认名 Group 35863/Rectangle 19653/image 1）
- 文档：README 新增 2.6 节与目录结构更新；SOP 第 2 节加入 figma-lint；执行报告第五节标记该项已完成

## v0.4.2 — 执行报告落地：还原度底线 + 图层组织规范（经验抽象→应用）
- 新增 `docs/execution-report-还原度与图层组织-2026-12.md`：v1-v4 代价分析、14 条还原度失败模式库（F1-F14）、还原度分层模型（L1 精确/L2 语义/L3 不还原）、图层组织六模式、效果衡量指标与下一阶段建议（figma-lint / auto-layout 对比实验 / 卡片抽组件）
- 新增 `docs/layer-organization.md`：图层组织规范全文（分区数字前缀、命名即地址、帧即单元、弹窗页标准结构、z 序即 append 顺序、组件实例边界、auto-layout 优先、验收检查项）
- `docs/sop.md` 升级 v0.5：新增第 1 节「动工前门禁：参考图采样+要素对照表」、图层组织规范章节、铁律扩充至 12 条
- `lib/fidelity.rb`：FIDELITY_CHECKLIST 新增 5 条（动工前门禁、还原度分层验收、素材目检、图层组织验收、改动后存档），现共 17 条
- `lib/js_kit.rb`：新增 `FB.byName/byNameAll` 按名寻址；`test_bridge_flow.rb` 新增 3 条回归断言；全量测试 37 runs 全绿

## v0.4.1 — 养宠情况 v4：深色主题重做 + JS_KIT 阴影静默失败修复
- 设计稿按用户确认改回深色主题（贴参考图）：列表页重建（白导航栏+深色山水背景+深色卡+姓氏头像+薄荷绿宠物名+菱形等级徽章+金色币数+青绿按钮），宠物名称/等级/币数对齐参考图（RENO/谛听/焱虎/铠犬），宠物图复用本文件素材（狐灵系 `647:456`、神兽系 `36:352`/`36:312`/`36:257`）；两个弹窗页改为整帧 clone 列表页背景+50% 遮罩+参考图取色白弹窗；加币弹窗收紧底部留白（440→384）；版本 `2435003310706716530`
- **JS_KIT 修复**：`FB.shadow` 补 `blendMode:"NORMAL"`——本环境 effects 校验缺该字段整段抛错，旧代码外包 try/catch 导致阴影静默失败；参数化 (n,a,y,r)；新增 `FB.cloneInto`（跨页面克隆挂载）
- 新坑记录：宠物图按可见大小归一化（内部留白不同）、宠物图避让宠物名、★ 字符基线上移 5px、整帧 clone 当弹窗背景；构建脚本归档 `docs/js/v4-rebuild-list.js` / `v4-rebuild-modals.js`；polish log 追加 v4 章节

## v0.3.4 — 加币弹窗 v3：toast 内嵌弹窗页、弹窗按新参考图精修
- toast「输入值为空」从独立帧改为内嵌在加币弹窗页上方；弹窗重做（大标题/居中信息行/输入框分隔线+币后缀/琥珀快捷档/深绿确认）；更换页标题还原「宠物领养」
- JS_KIT 新增 FB.centerText（async 居中文字，防再踩未 await 的坑）；文档追加 polish-log v3

## v0.4.0 — 流程优化：把实战经验固化进 bridge
- 新增 `lib/js_kit.rb`（JS_KIT）：figma-write `--with_kit=1` 自动注入——字体回退、相对坐标校正、实例文字遮盖、变量绑定、宠物素材查找，全部来自 debug log
- 新增 `lib/brief.rb` + `figma-brief`：一条命令产出 design-to-code brief（sparse 补拉/tokens/code_connect/截图落地/资产清单）
- 新增 `figma-version`（save_file_version 存档）、`figma-doctor`（环境自检，--ping 含 MCP 握手）
- figma-write 支持 `--code_file` 外部 JS
- 新增 `docs/sop.md` 标准工作流 + 8 条铁律；新增 `test/test_bridge_flow.rb`；测试 37 runs 全绿

## v0.3.3 — 按参考图打磨「养宠情况」v2
- 文件 `vHbPOtgfVGZVSShzW8U6pk` 页面 `809:2` 重做为浅色主题（parchment 底绑定变量 + 白卡阴影 + 亮绿按钮），6 帧全部贴近参考图，版本 `2434969436309615582`
- 新增 `docs/polish-log-养宠情况-v2.md`：逐帧对照表、变量绑定三种失败姿势与正确姿势、宠物图三轮筛选、坐标铁律、v3 待办清单

## v0.3.2 — 实测调试详细记录
- 新增 `docs/debug-log-养宠情况-2026-12.md`：分阶段记录素材盘点、7 次失败的完整报错与根因（字体不可加载/64KB 返回上限/60s budget、await 语法、\n 转义、实例内文字不可删改、父子坐标双重偏移、素材误选波纹图）、修复手法与 8 条待修细节清单

## v0.3.1 — 实战：为星萌宠文件新增「养宠情况」设计
- 在目标文件 `vHbPOtgfVGZVSShzW8U6pk` 新建页面「08_养宠情况（新增）」，6 个画稿全部复用文件内原素材（背景/宠物立绘/金币/等级图标/弹窗装饰）与星动力UI token，版本已存档
- 详细过程、nodeId 对照表与踩坑结论见 `docs/practice-养宠情况.md`（字体不可猜、父子坐标偏移、实例内文字遮盖替换、素材需按渲染效果挑选）

## v0.3.0 — 还原度与 TOML 配置化
- 配置从 `config/mcp.json` 迁移到 `config/mcp.toml`（对齐 Codex `config.toml` 的 `[mcp_servers.figma]` 写法），依赖纯 Ruby gem `toml-rb`（`gem install --user-install toml-rb`）
- 新增 `lib/pixel_diff.rb`：用系统 vips CLI 做像素 diff（自动缩放对齐 → float subtract → 掩码统计不一致占比 → 热力图），中间结果用 `.v` 格式防裁剪
- 新增命令 `figma-diff`（单图对比）与 `figma-verify`（多断点/多状态截图 + diff + markdown 验收报告）
- 新增 `lib/fidelity.rb`：FIDELITY_CHECKLIST（蒸馏自 Figma 官方 figma-design-to-code/figma-use skill 与 OpenAI Codex 前端工作流），figma-design-to-code 的 brief 与验收报告共用
- `figma-design-to-code` 升级：调用带 `skillNames="figma-design-to-code"`；检测 sparse 响应后按子节点批量补拉高保真上下文
- 新增 `test/test_config.rb`、`test/test_pixel_diff.rb`；`test_scripts.rb` 增加 ARGS 防 freeze 回归；全部 30+ 用例通过
- 新增 `docs/research-notes.md`（调研过程与结论、踩坑记录）

## v0.2.0 — 能力全开
- 新增 9 个命令：figma-new-file / figma-gen-image / figma-gen-icon / figma-diagram / figma-export-video / figma-weave / figma-shaders / figma-plugins / figma-skill
- `lib/figma.rb` 新增 30+ 方法，覆盖全部 60 个 connector 工具（含 weave_*、shader 库、generative plugin 库、custom skill、export_video 轮询）
- weave 未绑定时输出绑定引导；付费调用（AI credits / Weave credits）脚本内标注并在 run 前报价确认（ack_cost）
- 实战演示文件：https://www.figma.com/design/eiTf4wWE40s1ob75mWv3WW（可删）

## v0.1.0 — 初始版本
- `bin/ruby-figma` 统一 CLI、`lib/`（MCP client / URL 解析 / session / args）、10 个基础命令、mock MCP server 端到端测试
