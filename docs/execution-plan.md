# ruby-figma-bridge：Gem 化 + Skill 化执行文稿

> **一句话目标**：先让 CLI 成为稳定契约，再让 Skill 成为 Agent 的索引和护栏。Gem 厚、Skill 薄、版本对齐。
> **执行原则**：按阶段推进，每阶段有明确产出物和完成标准（DoD），前一阶段未达标不进入下一阶段。

---

## 一、目标与非目标

### 目标

1. 把当前 `bin/figma + lib/` 变成可安装的 Ruby gem，CLI 名 `ruby-figma-bridge`
2. 冻结命令、参数、输出、退出码，供 Agent 稳定调用
3. 提供 `SKILL.md + references`，作为 Agent 的触发索引、工作流路由和安全护栏
4. 提供 `ruby-figma-bridge skill export` 一键安装 Skill 到本地 Agent 目录
5. CI + 测试 + trusted publishing（Sigstore provenance）

### 非目标

- 不把 `vips / node / playwright` 变成 gem 依赖；它们只由 `doctor` 检查
- 不把真实 `mcp.toml` / token 打进 gem
- 不在 Skill 里复制 `JS_KIT`、lint 规则、大段实现
- 不引入 Node / Python 运行时依赖

---

## 二、阶段总览

| 阶段 | 内容 | 产出物 | 完成标准 (DoD) |
| --- | --- | --- | --- |
| Phase 0 | 修复现状问题清单 | 12 项修复提交 | §三 表中每项有对应用例或手工验证记录 |
| Phase 1 | 目录重构 + CLI 子命令分发 | `lib/figma_bridge/*`、`bin/ruby-figma-bridge` | `ruby-figma-bridge <子命令>` 全部可跑，旧 `ruby bin/ruby-figma` 用法有迁移说明 |
| Phase 2 | 配置多级查找 + doctor | `config.rb`、`doctor --json` | `doctor --json` 输出稳定，缺依赖给 hint 不失败 |
| Phase 3 | 补测试 | `spec/*_spec.rb` | RSpec 全绿；pixel_diff 无 vips 时 skip |
| Phase 4 | Gemspec + 本地构建验证 | `.gem` 包 | `gem install --local` 后全链路可用 |
| Phase 5 | Skill 文件 + skill export | `SKILL.md`、references、导出命令 | 能安装到 `.claude/skills` / `.agents/skills`，无 `--force` 不覆盖 |
| Phase 6 | CI + 发布 + 文档 | GitHub Actions、CHANGELOG、README | tag 推送触发发布；README 覆盖安装/config/命令/Skill/安全协议 |

---

## 三、Phase 0：现状问题修复（Gem 化前必须完成）

| # | 位置 | 问题 | 处理要求 |
| --- | --- | --- | --- |
| 1 | `mcp_client.rb` | 非 2xx 直接 `JSON.parse`，可能抛 `JSON::ParserError` | 先检查 `res.code`，非 2xx 抛带状态码 + body 前 500 字符的 `McpError` |
| 2 | `mcp_client.rb` | SSE 只取第一个可解析 JSON 行 | 按空行切事件、合并多行 `data:`；至少注释「当前按单 JSON-RPC 响应」 |
| 3 | `mcp_client.rb` | `notify` 不检查响应 | 非 202/204 时 `warn` |
| 4 | `figma.rb` | `whoami` 未 unwrap，返回形状不一致 | 统一 `McpClient.unwrap` |
| 5 | `brief.rb` | sparse 检测靠 `JSON.generate.include?("sparse")` | 改明确字段判断；metadata 子节点复用 `LayerLint.parse_tree` |
| 6 | `brief.rb` | screenshot base64 进 `brief.json` | 默认落 `design.png`，JSON 只存路径/元数据；加 `--screenshot-base64` 可选 |
| 7 | `layer_lint.rb` | R2 不检测重复前缀；只认中文命名 | 加重复前缀 warn；英文别名或文档声明「英文命名不保证识别」 |
| 8 | `pixel_diff.rb` | resize 后 embed/crop 边界可能报错 | 先按设计尺寸 crop/thumbnail，再 embed；比例不一致写进报告 |
| 9 | `js_kit.rb` | shadow 的 try/catch 静默；hex 只支持 6 位 | catch 里 warn/记录；hex 支持 3 位或注释限制 |
| 10 | 全局 | 无测试 | 补 args/figma_url/layer_lint/session_diff/mcp_client 单测；pixel_diff 有 vips 才跑 |
| 11 | 配置 | 相对 gem 目录读 `config/mcp.toml` | 改多级查找（见 Phase 2） |
| 12 | CLI | `ruby bin/figma figma-doctor` 双重命名 | 统一为 `ruby-figma-bridge doctor` 子命令 |

**本阶段完成标准**：每一项修复都有对应的最小验证（单测或一段可复现的手工命令 + 输出截图/记录），不能只改代码不留证据。

---

## 四、Phase 1–2：目录重构、CLI 契约与配置

### 4.1 目标目录结构

```text
figma-bridge/
├── bin/
│   └── ruby-figma-bridge                 # 可执行入口
├── lib/
│   ├── figma_bridge.rb              # require "figma_bridge"
│   └── figma_bridge/
│       ├── version.rb
│       ├── cli.rb                   # 子命令分发
│       ├── config.rb                # 多级 config 查找
│       ├── args.rb
│       ├── figma_url.rb
│       ├── mcp_client.rb
│       ├── figma.rb
│       ├── brief.rb
│       ├── fidelity.rb
│       ├── layer_lint.rb
│       ├── pixel_diff.rb
│       ├── session_diff.rb
│       ├── js_kit.rb
│       ├── util.rb
│       └── skill_export.rb
├── config/
│   └── mcp.example.toml
├── skills/
│   └── figma-bridge/
│       ├── SKILL.md
│       └── references/
│           ├── sop.md
│           ├── fidelity-checklist.md
│           ├── layer-organization.md
│           └── troubleshooting.md
├── docs/
├── spec/
│   ├── args_spec.rb
│   ├── figma_url_spec.rb
│   ├── layer_lint_spec.rb
│   ├── session_diff_spec.rb
│   ├── mcp_client_spec.rb
│   └── fixtures/
├── ruby-figma-bridge.gemspec
├── Gemfile
├── Rakefile
├── README.md
├── CHANGELOG.md
└── LICENSE
```

代码内 `require_relative` 改为 `require "figma_bridge/..."`；`lib` 作为 require path。

### 4.2 CLI 子命令与退出码（冻结契约）

```text
ruby-figma-bridge doctor [--ping=true] [--json]
ruby-figma-bridge brief <url> --out_dir=DIR [--with_motion=true] [--no-screenshot-base64]
ruby-figma-bridge lint <url> [--out=lint.md] [--json] [--strict=true]
ruby-figma-bridge diff --design=a.png --render=b.png [--out=diff.png] [--threshold=8] [--json]
ruby-figma-bridge write <url> --code_file=fix.js --with_kit=1 --description="..."
ruby-figma-bridge version <url> --title="..." --description="..."
ruby-figma-bridge snapshot <url> --out=snap.xml
ruby-figma-bridge sync --snapshot=snap.xml <url> [--deep=true] [--json]
ruby-figma-bridge skill export --to=PATH [--force]
```

退出码约定：

| 退出码 | 含义 |
| --- | --- |
| 0 | 成功 |
| 1 | 参数/配置/环境错误（doctor 缺失、config 找不到） |
| 2 | 有阻断 finding（lint hard error、diff 超阈值、sync 检测到需确认的改动） |
| 3 | MCP 连接/协议错误 |

**铁律**：`--json` 输出稳定字段，Agent 只读 JSON 决策，不解析 Markdown。命令/参数/退出码一旦进入 Skill，就视为冻结契约，变更必须走 CHANGELOG + Skill 版本同步。

### 4.3 Config 查找顺序

```text
--config=PATH
> ENV["RUBY_FIGMA_BRIDGE_CONFIG"]
> ./.ruby-figma-bridge/mcp.toml
> ~/.config/figma-bridge/mcp.toml
> gem 自带 config/mcp.example.toml（只提示，不自动连）
```

`doctor` 必须打印：当前用的哪个 config、是否存在、缺哪个字段。

### 4.4 doctor 检查项

- Ruby 版本、`toml-rb`、`rexml`
- `vips`、`vipsheader`、`node`、`playwright`（缺失给修复命令，**不直接失败**）
- config 路径与可读性
- MCP 握手、`whoami`、`planKey`（仅 `--ping=true` 才做握手）
- `--json` 输出 `{ok, checks:[{name,status,detail,hint}]}`

---

## 五、Phase 3–4：测试与 Gem 构建

### 5.1 必补测试

| Spec | 覆盖点 |
| --- | --- |
| `args_spec.rb` | `--k=v`、JSON coerce、裸参数 url |
| `figma_url_spec.rb` | design / branch / make / board、`1-2` 与 `1%3A2`、无 node-id |
| `layer_lint_spec.rb` | XML fixture 覆盖 R1–R8、strict 升级、隐藏节点跳过 |
| `session_diff_spec.rb` | added/removed/modified/rebuilt、整帧 clone 按 name+type 配对 |
| `mcp_client_spec.rb` | unwrap、SSE 解析、非 2xx 抛 `McpError`（不真连） |
| `pixel_diff_spec.rb` | 两张小 PNG，vips 不存在时 skip |

### 5.2 Gemspec 要点

```ruby
require_relative "lib/figma_bridge/version"

Gem::Specification.new do |s|
  s.name        = "ruby-figma-bridge"
  s.version     = RubyRubyFigmaBridge::VERSION
  s.summary     = "Figma MCP bridge with design-to-code workflow, fidelity gates and layer lint"
  s.authors     = ["Your Name"]
  s.license     = "MIT"
  s.required_ruby_version = ">= 3.1"
  s.files = Dir["bin/*", "lib/**/*.rb", "config/mcp.example.toml",
                "skills/**/*", "docs/**/*", "README.md", "CHANGELOG.md", "LICENSE"]
  s.bindir = "bin"
  s.executables = ["ruby-figma-bridge"]
  s.require_paths = ["lib"]
  s.add_dependency "toml-rb", "~> 2.2"
  s.add_dependency "rexml", "~> 3.2"
  s.metadata["rubygems_mfa_required"] = "true"
  s.metadata["source_code_uri"] = "https://github.com/ixepet/ruby-figma-bridge"
end
```

注意：

- `vips / vipsheader / node / playwright` **不进依赖**，只由 doctor 检查
- `mcp.toml` 不进 gem，只带 example
- **先查 RubyGems 上 `ruby-figma-bridge` 是否可用**；若被占，用 `figma_bridge` 或 `fbridge`，但可执行名仍尽量 `ruby-figma-bridge` 并在 README 说明

### 5.3 本地构建验证（首次发布前必做）

```bash
bundle exec rspec
bundle exec rubocop        # 可选
gem build ruby-figma-bridge.gemspec
gem install --local ruby-figma-bridge-*.gem
ruby-figma-bridge doctor        # 必须可跑
ruby-figma-bridge brief <url>   # 必须跑通
```

---

## 六、Phase 5：Skill 化

### 6.1 定位

Skill 是 Agent 的**索引 / 路由 / 护栏**，不是实现文档：

- **索引**：何时触发、用哪个命令
- **路由**：命令顺序、读哪个输出、失败怎么走
- **护栏**：安全协议、铁律、付费/覆盖确认

### 6.2 SKILL.md 骨架

```markdown
---
name: ruby-figma-bridge
description: Use when the user provides a Figma URL, asks for design-to-code,
pixel fidelity verification, layer organization lint, or write-back edits
via ruby-figma-bridge CLI.
---

# ruby-figma-bridge Skill

## When to use        # 用户贴 Figma 链接，要求还原/实现/改图/体检/验收
## When NOT to use    # 只要静态图片；付费生成但未确认报价
## Prerequisites      # 先跑 ruby-figma-bridge doctor --json，缺失项按 hint 修复
## Workflow           # brief → 实现 → diff → 修复循环；改图走 snapshot→确认→write→version
## Command index      # Intent | Command | Read | Next 表格
## Iron rules         # 见下方 6.4
## References         # references/sop.md 等四份
```

Skill 正文里**不复制 JS_KIT、不复制 lint 规则细节**，只引用 `references/` 和 CLI 输出。

### 6.3 skill export 行为

```bash
ruby-figma-bridge skill export --to=~/.claude/skills/ruby-figma-bridge
ruby-figma-bridge skill export --to=.agents/skills/ruby-figma-bridge --force
```

- 复制 gem 内 `skills/ruby-figma-bridge/` 到目标
- 已存在且无 `--force` → 退出 1，提示
- **不写任何 token / config**
- 输出安装路径清单

### 6.4 Iron rules（必须写进 Skill 的九条）

1. 用户手动修改最高优先级，AI 永不覆盖
2. 铺展前先出报告，问「新建 frame 还是覆盖原图」，默认新建
3. 任何写操作前必须用户明确确认
4. 付费能力（generate_image/weave）先报价确认
5. 资产临时 URL 必须下载到本地，禁止写进代码
6. 动工前参考图必须采样实测 + 输出要素对照表
7. 改动后必截图目检 + 存档
8. 包 try/catch 不等于安全，可能静默失败
9. 命名即地址，重命名等于改接口

### 6.5 版本对齐

`SKILL.md` 头部或 references 写明：

```text
requires: ruby-figma-bridge >= 0.6, < 1.0
```

`CHANGELOG.md` 同时记录 CLI 与 Skill 变化。Agent 调旧 CLI 遇参数不匹配时，`troubleshooting.md` 写明「先 `ruby-figma-bridge doctor` 看版本」。

---

## 七、Phase 6：CI、发布与文档

- **CI**：`bundle exec rspec` → `bundle exec rubocop`（可选）→ `gem build ruby-figma-bridge.gemspec`
- **发布**：GitHub Actions，push tag `v*` 触发 `rubygems/release-gem`，Sigstore provenance
- **CHANGELOG**：与 gem 版本、Skill 版本一起写
- **README**：写清安装、config、命令、Skill 安装、安全协议；config 路径变化的迁移说明（保留 `--config`，doctor 打印当前路径）

可选加强：CI 里加一条 grep 检查，确认 Skill 中出现的命令都存在于 CLI help，防止 Skill 与 CLI 参数漂移。

---

## 八、验收清单

- [ ] `ruby-figma-bridge doctor --json` 输出稳定，缺 vips/node 给 hint
- [ ] `ruby-figma-bridge brief` 产出 `brief.json`（不含大 base64）、`design.png`、`asset-urls.txt`、checklist
- [ ] `ruby-figma-bridge lint --json` 覆盖 R1–R8，strict 时 warn→error，退出码 2
- [ ] `ruby-figma-bridge diff --json` 输出 `mismatch_pct` / mean / max / threshold / 有效样本
- [ ] `ruby-figma-bridge sync --json` 能识别整帧 clone rebuilt，输出 `PROTOCOL_BLOCK`
- [ ] `ruby-figma-bridge write --with_kit=1` 注入 JS_KIT，改后截图 + version
- [ ] `skill export` 可安装到 `.claude/skills` / `.agents/skills`，无 `--force` 不覆盖
- [ ] `gem build` + 本地安装后 CLI 全链路可用
- [ ] RSpec 全绿；无真实 token/config 进仓库
- [ ] CHANGELOG 同版本记录 CLI 与 Skill 变化

---

## 九、风险与回退

| 风险 | 处理 |
| --- | --- |
| gem 名冲突 | 先查 RubyGems；冲突则换 `figma_bridge`，可执行名仍 `ruby-figma-bridge` 并在 README 说明 |
| config 路径变化破坏旧用法 | 保留 `--config`，doctor 打印当前路径；README 给迁移说明 |
| Skill 与 CLI 参数漂移 | Skill 写 `requires` 版本；CI 加 grep 检查 Skill 中命令是否存在于 CLI help |
| 外部二进制缺失 | doctor 只警告不失败；diff 无 vips 时给明确错误 |
| JS_KIT 静默失败 | catch 里 warn；SOP 铁律保留 |
| 误写 Figma | write 前强制确认；session diff 的 PROTOCOL_BLOCK 保留 |

---

# 第二篇：设计直觉搬迁层（Phase 7 起，在第一篇地基上叠加）

> **一句话原则**：CC/Codex 的「设计直觉」不能整体搬，但可以拆成**先验、测量、归因、模板、编译和门禁**搬到本地；国内模型不是没能力，而是需要从「开放式代理」降级为「受限执行者」。这样 token 省、封号风险隔离、能力下限稳，还能保留强模型作为高级通道。
>
> **清醒认知**：引导能显著提高下限和成功率，但不能完全弥补弱模型在复杂视觉理解、长尾审美和开放式布局上的差距。所以定位应是：把国内模型托到「**可交付、可验收、可回退**」，而不是「复制 GPT/CC 全部直觉」。真正难的创造仍留给强模型或人，弱模型做局部、受限、可验证的活。

## 十、第二篇阶段总览

| 阶段 | 内容 | 产出物 | 完成标准 (DoD) |
| --- | --- | --- | --- |
| Phase 7 | brief 压缩输出：布局骨架 + tokens 映射 | brief v2 | 模型只按骨架实现，不再读整图自由发挥 |
| Phase 8 | diff 归因：top_regions + likely_cause + crop | `diff --json` v2 | 每个 top region 都有 kind / likely_cause / suggested_recipe |
| Phase 9 | 本地 recipe 编译器 | `write --recipe=fix.json --dry_run=true` | 模型只填 recipe；复杂场景保留 `--code_file` 逃生通道 |
| Phase 10 | 状态机 JSON | status / code / next_action / evidence | Skill 按字段路由，不让模型猜下一步 |
| Phase 11 | heuristics/ 知识库 | layout.yml 等 + recipes/ | 归因、recipe 建议、lint 规则从这里读，版本化、可测试、可更新 |
| Phase 12 | Skill 配方化 + 案例库 | SKILL.md v2 + few-shot 案例 | 弱模型按严格配方执行；黄金对照持续积累，未来再考虑小模型蒸馏 |

**前置依赖**：第二篇建立在第一篇之上。落地顺序严格为：先修现有 bug + 测试（第一篇 Phase 0/3）→ brief 压缩 → diff 归因 → recipe 编译器 → 状态机 → heuristics → Gem 化 + 多级 config + doctor → Skill 配方化 + skill export → 案例库/黄金对照。

---

## 十一、四层设计

### 11.1 本地翻译层：把设计稿变成结构化任务

不要让模型直接读整图猜。`brief` 输出压缩后的结构化任务：

- **布局骨架**：auto-layout 方向、间距、padding、子节点尺寸/顺序
- **tokens 映射**：颜色 / 字体 / 圆角 / 阴影变量
- **组件 / Code Connect 映射**
- **待实现清单 + 验收点**

模型只按骨架实现，减少「看整体图自由发挥」。

### 11.2 本地归因层：diff 不只给百分比

`ruby-figma-bridge diff --json` 增加：

```json
{
  "mismatch_pct": 3.2,
  "top_regions": [
    {
      "bbox": [120, 80, 240, 44],
      "crop": "diff-crops/r1.png",
      "kind": "offset|size|color|text|radius|shadow|z-order",
      "likely_cause": "padding-left 少了 8px / line-height 偏大",
      "suggested_recipe": "css.padding_left=12"
    }
  ]
}
```

这相当于把「看一眼知道哪不对」的直觉，变成可执行诊断。

### 11.3 本地编译层：recipe 写回，不让模型手写 JS

`fix.json` 声明式操作：

```json
{"ops":[
  {"op":"set_text","target":"按钮/更换底","value":"更换"},
  {"op":"set_fill","target":"卡片/背景","hex":"#F5F1E8"},
  {"op":"move","target":"学生卡片/张小明-RENO","dx":0,"dy":12},
  {"op":"cover_text","target":"组件实例/旧文案","value":"新文案","bg":"#6db8b4"}
]}
```

Gem 内部用 JS_KIT 编译，编译器负责：自动 `await`、字体回退、相对坐标、`blendMode: "NORMAL"`、组件实例遮盖。**模型只填 recipe，不碰 Figma API 细节**。复杂场景保留 `--code_file` 逃生通道。

### 11.4 状态机与门禁层：替代模型的「节制」

每个命令 JSON 返回：

```json
{
  "status": "BLOCKED|NEEDS_CONFIRM|NEEDS_FIX|DONE",
  "code": "DIFF_COLOR_OFFSET",
  "next_action": "run ruby-figma-bridge write --recipe=fix.json --dry_run=true",
  "evidence": ["diff-crops/r1.png"]
}
```

Skill 写成严格配方：允许哪些命令、读哪些字段、什么条件停、什么条件问用户。**弱模型不需要自由规划**。

---

## 十二、heuristics/：设计直觉知识库

在 gem 里放 `heuristics/`：

```text
heuristics/
├── layout.yml              # auto-layout → flex/grid 常见映射与陷阱
├── diff_attribution.yml    # 偏移/尺寸/色差/字体/阴影/层级 的优先归因
├── typography.yml          # line-height、字重、fallback、基线
├── figma_pitfalls.md       # JS_KIT 铁律的机器可读版本
└── recipes/
    ├── css/
    └── figma/
```

`diff` 归因、recipe 建议、lint 规则都从这里读，**不散落在提示词里**。这样「直觉」变成版本化资产，可测试、可更新。

---

## 十三、国内模型的「引导」怎么做才有效

| 手段 | 做法 |
| --- | --- |
| 强状态机 | 阶段固定：`doctor → brief → 实现 → render → diff → 修复 → verify → version` |
| 结构化输出 | 只要 JSON / recipe，不要自由长篇代码；参数 schema 校验 |
| 小步任务 | 结构 → tokens → 局部修复 → 状态/交互，不一次整页重写 |
| 上下文压缩 | 只给 `top_regions`、节点摘要、组件映射、tokens；不塞整图 base64 |
| 本地强校验 | schema、JS_KIT 编译器、lint、pixel diff、dry-run，模型错在本地被拦 |
| 少样本 / 案例库 | 给 2–3 个同类型修复示例（输入 diff → recipe → 结果），比长规则有效 |
| 模型 profile | DeepSeek 代码强、Qwen 多模态强、Kimi 长上下文；输出粒度 / 是否给 crop / 是否允许自由 JS 可配置 |
| 失败可定位 | `status / code / next_action`，不让模型猜下一步 |

**明确禁止（写进 Skill）**：

- 不直接调原始 MCP 工具
- 不自由写 Figma JS
- 不覆盖用户手改
- 付费先确认

---

## 十四、第二篇验收清单（增补）

- [ ] brief v2 输出布局骨架 / tokens 映射 / 组件映射 / 待实现清单 + 验收点，不含整图 base64
- [ ] `diff --json` 的 `top_regions` 每项含 bbox / crop / kind / likely_cause / suggested_recipe
- [ ] `write --recipe=fix.json --dry_run=true` 可编译并预览，dry-run 不写 Figma
- [ ] 所有命令 JSON 返回 `status / code / next_action / evidence`
- [ ] heuristics/ 规则可单测，修改规则时有对应测试同步更新
- [ ] Skill 配方化：弱模型按 status 字段路由，不自由规划
- [ ] 案例库积累 2–3 个同类型修复示例（输入 diff → recipe → 结果）
- [ ] 「明确禁止」四条写进 Skill 并可在 CI 中检查

---

# 第三篇：JSON Schema 治理（输入侧严格，输出侧克制）

> **一句话结论**：要 schema 化，但分清用途。**输入侧**（recipe / config）严格 schema，直接约束模型生成；**输出侧** schema 用作内部自检、文档、fixtures 和版本兼容，不把完整 schema 塞给模型，也不用 schema 替代业务门禁。先做 recipe + 状态机输出，其余渐进。

## 十五、两种 Schema 必须分清，不要一刀切

| | 输出侧（CLI → 模型/用户） | 输入侧（模型 → CLI） |
| --- | --- | --- |
| 对象 | `brief.json`、`lint/diff/sync/doctor --json`、状态机结果 | `fix.json` recipe、`figma-bridge.toml`、可能的状态输入 |
| schema 用途 | 自检、防漂移、写文档，**不必强制模型运行时理解** | 直接当**约束、校验和 few-shot 来源**，这是模型要生成的东西 |
| 严格程度 | 先 `additionalProperties: true`，观察一段时间再收紧 | 越严越好，`additionalProperties: false` 直接拒 |

## 十六、输入侧：必须有，而且越严越好

**价值**：

- **防幻觉字段**：国内模型容易多写字段、拼错字段，`additionalProperties: false` 直接拒
- **结构化输出 / 约束解码**：模型支持 JSON Schema 模式（OpenAI-compatible、部分国内模型支持 structured output）时，可直接把 schema 作为约束传给它
- **本地校验**：不支持约束解码时，CLI 收到 JSON 先用 `json_schemer` 校验，报清晰错误，再返回 `next_action`
- **版本化**：schema 里带 `schema_version`，新增字段可选，破坏性变更升 major
- **可测试**：fixtures 正反例 + CI，避免 CLI 实现和文档漂移

**recipe schema 大致形态**：

```json
{
  "$schema": "https://figma-bridge.dev/schemas/recipe-v1.json",
  "type": "object",
  "additionalProperties": false,
  "required": ["schema_version", "ops"],
  "properties": {
    "schema_version": {"const": "1"},
    "ops": {
      "type": "array",
      "items": {
        "oneOf": [
          {"$ref": "#/$defs/set_text"},
          {"$ref": "#/$defs/set_fill"},
          {"$ref": "#/$defs/move"},
          {"$ref": "#/$defs/cover_text"}
        ]
      }
    }
  }
}
```

注意：

- `op` 用 `oneOf` 约束；每个 op 只允许必要字段
- `target` 用字符串路径；`hex` 用 `pattern`

## 十七、输出侧：schema 化，但用途是「内部契约 + 文档 + 测试」

**价值**：

- **CLI 自检**：`doctor` 或测试里校验自己的输出是否符合 schema，防止改代码忘了改字段
- **文档**：schema 比手写 Markdown 字段说明更准，模型/人查字段有依据
- **fixtures**：正反例可作为测试和 few-shot
- **版本兼容**：新增字段可选；破坏性变更升 `schema_version`

**但要克制**：

- 不要把完整 schema 塞给模型。国内模型上下文宝贵，完整 schema 可能几千 token；给精简示例 + 字段说明，或只给 `top_regions` 等关键片段
- 不要用 schema 替代业务门禁。schema 只保证形状，不保证「节点存在、颜色合法、属于当前页、不越权」，这些仍需 CLI 语义校验
- 不要强行 strict 输出导致老版本崩。输出侧先 `additionalProperties: true` + 文档声明，观察一段时间再收紧

## 十八、落地顺序（渐进，不要一次性全上）

1. **先做 recipe schema**：`schemas/recipe-v1.json` + `json_schemer` 校验 + 正反 fixtures + CLI 报错带 `field/rule`。这是收益最大的一块
2. **再做状态机输出 schema**：统一 `{status, code, message, next_action, evidence}`，所有命令 `--json` 共用
3. **然后 doctor/brief/lint/diff/sync 输出 schema**：先放 `docs/schemas/`，CI 用 fixtures 校验；不立刻强制模型读
4. **把精简版示例写进 Skill/references**：只给字段和 1–2 个例子，不给完整 schema
5. **加版本策略**：`schema_version` 字段；新增可选字段兼容；破坏性变更升 major，CHANGELOG 写明

## 十九、Ruby 侧怎么落

- 用 **`json_schemer`**（纯 Ruby，轻量）做校验，不引重依赖
- schema 文件放 `schemas/`，gem 打包进去。**注意**：第一篇 gemspec 的 `s.files` 需同步增加 `schemas/**/*` 和 `heuristics/**/*`，否则打包后校验规则和知识库会缺失
- 校验失败统一成模型容易修的格式：

```json
{"error": {"code": "invalid_recipe", "field": "/ops/0/op", "rule": "enum", "message": "..."}}
```

- **测试**：每个 schema 至少 valid/invalid fixture；recipe 覆盖未知字段、缺字段、错误类型、错误枚举

## 二十、第三篇验收清单（增补）

- [ ] `schemas/recipe-v1.json` 存在且被 gem 打包，`additionalProperties: false`
- [ ] CLI 收到非法 recipe 时返回 `{error: {code, field, rule, message}}` 并给 `next_action`
- [ ] recipe fixtures 覆盖未知字段 / 缺字段 / 错误类型 / 错误枚举，CI 全绿
- [ ] 状态机输出 schema 统一 `{status, code, message, next_action, evidence}`，所有命令 `--json` 共用
- [ ] `doctor` 可自检 CLI 自己的输出是否符合输出侧 schema
- [ ] 输出侧 schema 先放 `docs/schemas/` + `additionalProperties: true`，未强制模型读取
- [ ] Skill/references 只含精简字段说明 + 1–2 个例子，不含完整 schema
- [ ] `schema_version` 版本策略写进 CHANGELOG（新增可选字段兼容，破坏性变更升 major）

---

# 第三篇评审：评估与补充

## 二十一、总体评价

这份 review **方向正确，是三篇里最容易直接落地的一份**：「输入侧严格、输出侧克制」的区分抓住了核心矛盾，渐进落地顺序（recipe → 状态机 → 各命令输出）也合理，`json_schemer` 选型轻量合适。但有 **6 处需要修正或补充**，照单实现会踩坑：

| # | 原意见 | 评估 | 修正 / 补充 |
| --- | --- | --- | --- |
| 1 | 「`op` 用 `oneOf` 约束」 | 方向对，但 **`oneOf` 报错可读性很差** | 先校验 `op` 枚举，再按 op 分发到对应子 schema；否则失败时常只报「不匹配任何子 schema」，模型无法定位到 `/ops/0/hex` 这类具体字段 |
| 2 | `$schema: "https://figma-bridge.dev/schemas/recipe-v1.json"` | 示例 URI **必须真实可解析**，或用仓库内 `$id` | 若域名不持有，工具可能尝试远程拉取，且误导读者；建议用相对 `$id` 或真正托管的地址 |
| 3 | 「`hex` 用 `pattern`」 | 必须与 Phase 0 第 9 项对齐 | JS_KIT 十六进制支持位数（3/6/8、是否带 `#`）尚未定稿，`pattern` 必须和编译器实际接受的集合一致，否则「schema 通过、编译失败」 |
| 4 | 「`figma-bridge.toml` 也 schema 化」 | **TOML 不能直接被 JSON Schema 校验** | 需先 TOML → Hash → JSON 化再校验，或给 config 单独写校验器 |
| 5 | 「`doctor` 自检输出」 | 建议放 **CI / 发布前**，不必每次 doctor 都跑 | doctor 已含握手，再叠 schema 自检会拖慢定位环境问题的速度 |
| 6 | 「structured output 直接传 schema」 | provider 支持**子集有限**，需实测 | 部分 OpenAI-compatible 服务对 `$ref` / `oneOf` / 嵌套层级支持有限；需维护一份 provider 兼容子集，或实测通过后再启用约束解码 |

## 二十二、补充：四层校验管道（schema 只是第一层）

评审说得对：「schema 只保证形状」。建议把这句话落成一条显式管道，每层失败都有自己的 error code 与 next_action：

```text
shape（JSON Schema 形状校验）
  → semantic（语义校验：target 存在、属于当前页/会话快照、颜色合法、不越权）
  → compile（JS_KIT 编译）
  → dry_run（渲染后 pixel diff 验收）
```

配套三条规则：

1. **schema 通过不代表可执行**，Skill 路由必须按管道所在层选择 next_action，不能看到 schema_ok 就直接 write
2. **`write` 默认 `dry_run=true`，显式 `--apply` 才写回**，与第一篇「写操作前必须用户确认」铁律一致
3. **`target` 路径解析必须限定在当前 snapshot**，防止 recipe 越权操作其他页面/会话的节点

## 二十三、补充：工程化细节

- **错误码注册表** `docs/error-codes.md`：`code` 稳定给 Agent 程序化分支，`message` 面向人；只增不删旧 code，CI 检查新 code 已登记
- **`schema_version` 不支持**时返回 `unsupported_schema_version` + `next_action`（升级 CLI 或转换 recipe），不要只报一个泛化的 invalid
- **fixtures 脱敏**：不得含真实 token、真实 Figma URL、用户数据；CI 可加扫描
- **json_schemer 能力边界**：支持 draft 4/6/7/2019-09/2020-12 及 OpenAPI 3.0/3.1；建议统一 2020-12，并加「**schema 自身合法性**」测试，避免 schema 写错却静默放行（该库有过此类 issue 先例）
- **输出侧文档同源**：由输出 schema 生成 Markdown 字段说明，docs 与 schema 同源更新，减少手写漂移

## 二十四、评审补充验收清单

- [ ] recipe 校验按 op 分发，错误能定位到具体字段路径（如 `/ops/0/hex`）
- [ ] `$schema` / `$id` 为真实可解析地址或仓库内相对路径
- [ ] `hex` pattern 与 JS_KIT 编译器接受的十六进制集合一致，有对应测试
- [ ] TOML config 经 Hash 转换后再校验，或有独立 config 校验器
- [ ] 四层校验管道各有 error code；`write` 默认 dry_run，`--apply` 才写回
- [ ] `target` 解析限定当前 snapshot
- [ ] 错误码注册表存在，CI 检查新 code 已登记
- [ ] CI 含 schema 自身合法性测试与 fixtures 脱敏检查
- [ ] 输出侧自检在 CI / 发布前执行，不增加 doctor 耗时

---

# 第四篇：实战评测与数据闭环（评审评估与补充）

> **定位**：这一步决定 ruby-figma-bridge 是「看起来合理」还是「真的把国内模型托住了」。不要把测试当「随手跑几次」，要按小规模实验设计，做到**可复现、可对比、可归因**。

## 二十五、总体评价

这份评审 **方向正确，是目前最接近「证明价值」的一份**：最小黄金数据集、统一 run JSON、失败分类法、三组对照实验、成本与安全护栏都抓在点子上。但有 **6 处需要修正或补充**，否则数据会好看但不可信：

| # | 原意见 | 评估 | 修正 / 补充 |
| --- | --- | --- | --- |
| 1 | run JSON 里记 `tokens_in / tokens_out` | **并非所有通道都可精确获取** | 走 API 且响应带 `usage` 才能精确记；走网页版/无法拿 usage 的通道只能记字符数估算。指标表要区分「精确测量」与「估算」，禁止把估算值当精确值做结论 |
| 2 | 核心指标以 `mismatch_pct` 为主 | **像素指标对环境敏感，单独用会噪** | 字体、DPR、滚动条、断点都会放大 mismatch（正是其自己的 RENDER_ENV_DIFF 类）。需同环境基线 + 阈值，并叠加结构化验收（brief 验收点勾选）和人工 verdict 三条口径 |
| 3 | `meta.json` 固定保存 Figma URL、node_id | **与第三篇「fixtures 脱敏」要求冲突** | 数据集分级：`datasets/public/` 只放合成/脱敏样本，`datasets/private/` 放真实 URL 与截图，不进仓库、不进 gem；run JSON 日志同样不记 token/key/cookie |
| 4 | 「留出 1–2 个样本不做调参，最后验收用」 | 做法对，但缺**冻结机制** | holdout 集要版本冻结、禁止反向迭代后再调参；每次扩样本记录 `dataset_version`，run JSON 必须带该字段，否则前后结果不可对比 |
| 5 | 对照第 1 组「裸模型：只给截图/描述，不用 figma-bridge」 | 与第二篇「明确禁止直接调原始 MCP」**存在冲突** | 裸模型组只做离线/受控实验：只读不写、用 mock 或只读 MCP、独立测试文件；实验方案里写明豁免范围和审批人 |
| 6 | 「误写 Figma 次数应为 0」「是否覆盖用户手改应为 0」 | 目标对，但**缺可观测手段** | 每次 run 前后存 `snapshot` hash / session diff，才算证据；实验用副本文件 + 独立低权限 token，与正式 Figma 文件物理隔离 |

## 二十六、补充：让数据「可复现、可对比」的四条工程规则

1. **run JSON 也 schema 化**：复用第三篇方案，`schemas/run-v1.json` 校验每次运行日志，字段缺失/类型错误在入库时就被拦，避免脏数据污染结论
2. **指标定义要写成公式**：例如「修复轮次 = 首次 diff 到 final 通过之间的 write 次数」「人工补改行数 = 人工 diff 行数」，口径不统一就无法横向对比模型
3. **小样本不讲「显著」**：3–5 个样本只能做探索性结论，报告用中位数/区间 + 定性归因，不说统计显著；样本扩到 5–8 再做三组对照
4. **回归门禁量化**：每加一个 recipe op、schema 字段、heuristic 规则，跑一遍回归数据集；设定可接受阈值（如 mismatch 中位数不恶化超过 0.5 个百分点、误写次数恒为 0），超阈值阻断合并

## 二十七、迭代节奏（里程碑化）

| 里程碑 | 内容 | 产出 |
| --- | --- | --- |
| M1（第 1 周） | 只跑 3 个样本，手工观察 | brief/diff 输出压到模型不爆上下文 |
| M2（第 2 周） | 固定 run JSON 格式，开始记指标 | 只改最明显的 1–2 个瓶颈（brief 缺布局骨架、diff 无 top_regions） |
| M3（第 3 周） | 扩到 5–8 样本，做三组对照 | 重复失败写进 heuristics / Skill |
| M4（之后） | 持续回归 | 每次变更跑回归数据集，积累黄金对照与 few-shot，未来再考虑小模型蒸馏 |

**三组对照**（样本相同、任务相同）：裸模型 → 只用 brief/diff → 完整链路（brief + diff 归因 + recipe + 状态机 + Skill 配方）。对比首轮/最终还原度、轮次、token、人工介入、误写次数。若第 3 组不显著优于第 1 组，检查 brief 信息是否不足、diff 归因是否不准、Skill 规则是否太松。

可选横向：模型横向（DeepSeek / Qwen / GLM / Kimi，同 profile 同任务）、profile 横向（safe vs advanced，验证「给自由 JS」是真提升还是只增风险）、强模型上限参考（少量 Claude/Codex 只做校准不做生产，需单独批准并记录成本）。

## 二十八、失败分类法（保留并补归属层）

统一失败 code：`BRIEF_INCOMPLETE`、`MODEL_HALLUCINATION`、`SCHEMA_INVALID`、`DIFF_MISATTRIBUTED`、`RENDER_ENV_DIFF`、`WRITE_BLOCKED`、`CONTEXT_OVERFLOW`、`TOOL_UNSTABLE`。

每条失败记录**归因到哪一层**（CLI / heuristics / Skill / schema / 模型本身）。同类失败重复出现，就补进 `heuristics/` 或 Skill 铁律，**而不是每次靠 prompt 提醒**。失败 code 建议并入第二十三节的错误码注册表，只增不删。

## 二十九、成本与安全护栏（实验红线）

- 每次实验设 **token 上限 / 轮次上限 / 付费调用上限**，超限自动停并记录
- 付费能力（generate_image/weave）默认关闭，单独实验单独批准
- 所有写回强制 `--dry_run=true`，只有明确批准才 `--commit`；实验期间禁止写正式 Figma 文件，用副本/测试文件
- 跑前 `ruby-figma-bridge doctor --json` 存档，环境差异才能解释

## 三十、第四篇验收清单（增补）

- [ ] 黄金数据集覆盖 L1/L2/L3 + 陷阱样本，每样本含 design.png / brief.json / meta.json / expected_notes.md
- [ ] holdout 集版本冻结，run JSON 带 `dataset_version`，前后结果可对比
- [ ] 数据集分级（public 脱敏 / private 不入库），meta.json 真实 URL 不进仓库
- [ ] run JSON 有 `schemas/run-v1.json` 校验，入库前拦截脏数据
- [ ] 指标区分精确测量与估算；mismatch 配合结构化验收与人工 verdict 三条口径
- [ ] 每次 run 前后存 snapshot hash，能证明「误写=0、未覆盖用户手改」
- [ ] 裸模型对照组有书面豁免范围（只读、mock/只读 MCP、测试文件）
- [ ] 回归门禁量化并写入 CI，超阈值阻断合并
- [ ] 实验红线（token/轮次/付费上限、dry_run 强制、doctor 存档）写进实验 SOP
- [ ] 结果报告区分三类任务比例：模型独立完成 / 需一次人工确认 / 必须强模型或人接手

**产品价值的判断口径**（保留评审原意）：如果工具把「必须强模型或人接手」压到 20% 以下，同时 token 降一个量级，初衷就成立。别过早追求「全自动通过」，国内模型在受限任务上能到可交付就不错。

---

# 附篇：recipe 支持 TOML 的评审（评估与补充）

## 三十一、总体评价

这段意见 **克制且正确**：主格式仍是 `recipe.json` + `recipe-v1.json` + `json_schemer`，TOML 只作为「人手写糖」走「转 Hash → 同一份 JSON Schema」的同一校验管道，符合第三篇「输入侧严格」的原则，也不会让格式分裂失控。但有 **5 处需要修正或补充**：

| # | 原意见 | 评估 | 修正 / 补充 |
| --- | --- | --- | --- |
| 1 | 「CI/fixtures 只保证 JSON 主路径」 vs 「前提是 fixtures 双格式都测」 | **两处自相矛盾** | 分层说清楚：JSON 主路径必测；TOML 一旦开放为可选输入，就**必须**双格式 fixtures 全测，否则不开放。不存在「开放但只测一半」的中间态 |
| 2 | 「TOML datetime 转 ISO8601 string」 | recipe 目前没有 datetime 字段，这条更像 config/profiles 的规则 | 先明确字段归属；若引入日期字段，JSON 側用 `format: date-time`，并注意 **format 默认只作注解**，要真校验需显式开启或自写规则 |
| 3 | 「TOML 无 null，字段缺省 = 不清空，清空用显式 op」 | 语义方向对，但缺**跨格式一致性契约** | 统一约定：JSON 里显式 `null` 与缺省是否等价（建议等价或直接禁 null），`clear_text / clear_fill` 是唯一清空通道；增加「同 op 序列的 JSON 与 TOML 编译产物一致」的等价性测试 |
| 4 | 「报错字段路径统一 JSON Pointer，不暴露 TOML 行号作为唯一依据」 | 同意主路径，但行号可留作辅助 | 人手写 TOML 时行号排查很实用：主字段用 JSON Pointer（如 `/ops/0/hex`），附带可选 `source_line` 作 hint，不作为唯一依据即可 |
| 5 | `TomlRB.load_file` 转 Hash 后直接校验 | 需确认**键类型与层级结构** | toml-rb 解析后的 key 类型（字符串/符号）和嵌套结构要与 JSON Schema 期望一致，必要时 deep stringify；格式分发按**扩展名**（`.json` / `.toml`），未知扩展名报错，不做内容嗅探避免歧义 |

## 三十二、补充：配置侧与 profile 侧的一致性要求

评审提出「配置继续 TOML：`mcp.toml`、`profiles/safe.toml`、`profiles/advanced.toml`」，这与第二篇的模型 profile、第三篇的 config 校验是同一件事，建议一并收口：

- `mcp.toml` 含 token，**校验规则可以进仓库，真实配置与 token 不进仓库**（延续第三篇脱敏要求）
- `profiles/*.toml` 建议同样 schema 化、版本化；`advanced`（允许自由 JS）默认需要显式确认，与第二篇「明确禁止」和第四篇实验红线一致
- 文档统一标注：**模型默认输出 JSON，TOML 是人手写糖**；若团队/模型真实偏好 TOML，再评估提升为并列主格式，前提仍是同一份 JSON Schema、明确 null/清空语义、双格式 fixtures

## 三十三、附篇验收清单

- [ ] `write --recipe=fix.toml` 按扩展名分发，转 Hash 后走与 JSON 完全同一份 schema 校验
- [ ] JSON 与 TOML 双格式 fixtures 全测，含「同 op 序列编译产物一致」的等价性测试
- [ ] null/清空语义有跨格式书面契约，`clear_text / clear_fill` 为唯一清空通道
- [ ] 校验错误主字段为 JSON Pointer，`source_line` 仅作可选 hint
- [ ] datetime 规则明确字段归属；`format: date-time` 的校验开关有说明
- [ ] 未知扩展名报错，不做内容嗅探
- [ ] `profiles/safe.toml` / `advanced.toml` schema 化、版本化，advanced 需显式确认
- [ ] 文档标注「模型默认 JSON，TOML 为人手写糖」

---

*本文由原始方案、多轮评审意见及评审评估整理为阶段化执行文稿：第一篇为 Gem/Skill 地基，第二篇为设计直觉搬迁层，第三篇为 JSON Schema 治理，第四篇为实战评测与数据闭环，附篇为 recipe 的 TOML 支持；各篇附评审评估与补充。各篇共享同一套验收与风险管理；阶段划分与 DoD 为执行辅助，可按实际节奏调整。*