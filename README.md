# ruby-figma-bridge —— Figma MCP Ruby 桥接工具

[![Gem Version](https://badge.fury.io/rb/ruby-figma-bridge.svg)](https://badge.fury.io/rb/ruby-figma-bridge)
[![CI](https://github.com/ixepet/ruby-figma-bridge/actions/workflows/ci.yml/badge.svg)](https://github.com/ixepet/ruby-figma-bridge/actions/workflows/ci.yml)
[![License: BSD-3-Clause](https://img.shields.io/badge/license-BSD--3--Clause-blue.svg)](LICENSE)

> 目标：参考 Claude Code / Codex 操作 Figma 的逻辑与调用方式，在本地用 Ruby 固化成一套可复用脚本，
> 补齐 Figma MCP 在本地 CLI 化、流程固化与还原度验收上的差距。

## 安装

### 从 RubyGems 安装

```bash
gem install ruby-figma-bridge
ruby-figma-bridge doctor
```

### 从源码安装

```bash
git clone https://github.com/ixepet/ruby-figma-bridge.git
cd ruby-figma-bridge
gem build ruby-figma-bridge.gemspec
gem install --local ./ruby-figma-bridge-*.gem
```

### 从源码直接运行（免安装）

```bash
./bin/ruby-figma-bridge doctor
./bin/ruby-figma-bridge list
```

### 安装 Skill 到 Agent 目录

```bash
ruby-figma-bridge skill export --to=~/.claude/skills/ruby-figma-bridge
# 或
ruby-figma-bridge skill export --to=.agents/skills/ruby-figma-bridge
```

## 快速开始

```bash
# 1. 环境自检
ruby-figma-bridge doctor --json

# 2. 配置（首次运行会提示创建）
#    项目级: ./.ruby-figma-bridge/mcp.toml
#    用户级: ~/.config/figma-bridge/mcp.toml
#    参考: config/mcp.example.toml

# 3. 生成设计 brief
ruby-figma-bridge brief "https://www.figma.com/design/KEY/F?node-id=1-2" --out_dir=brief-out

# 4. 图层体检
ruby-figma-bridge lint "https://www.figma.com/design/KEY/F?node-id=1-2"
```

## 一、竞品怎么操作 Figma（调研结论）

### Claude Code
- **注册 MCP server**（二选一，配置即持久化）
  ```bash
  claude mcp add --transport http figma https://mcp.figma.com/mcp            # 远程（OAuth 浏览器登录）
  claude mcp add --transport http figma-desktop http://127.0.0.1:3845/mcp   # 本地桌面（Dev Mode 里启用 MCP server）
  ```
- **由 Figma 官方 skills 固化流程**：`figma-design-to-code`（调用 `get_design_context` 前必须先加载）、
  `figma-use`（`use_figma` 写操作）、`figma-code-connect`、`figma-create-new-file`。
- **典型 design-to-code 循环**：贴节点链接 → `get_design_context`（参考代码 + 截图 + 资产 URL，默认走 Code Connect）
  + `get_variable_defs`（设计 token）+ `get_code_connect_map`（已映射组件必须复用代码实现）
  → 适配到项目现有组件/tokens → `download_assets` 把资产落到本地项目 → 浏览器里与设计截图视觉对比 → 迭代。
- **硬规则**：自动解析 URL 得 fileKey/nodeId（`node-id=1-2` → `1:2`，branch 链接取 branchKey，`/make/` 链接默认节点 `0:1`）；
  大节点默认只返 metadata，`forceCode` 才返代码；禁止把 Figma 临时资产 URL 写进代码；截图默认不排除。

### Codex
- **注册方式**（`~/.codex/config.toml`，与 Claude 等价）
  ```toml
  [mcp_servers.figma]
  url = "https://mcp.figma.com/mcp"
  bearer_token_env_var = "FIGMA_OAUTH_TOKEN"
  http_headers = { "X-Figma-Region" = "us-east-1" }
  ```
  或 `codex mcp add figma --url https://mcp.figma.com/mcp`，再 `codex mcp login figma` 完成 OAuth。
- 与 Claude Code **共用同一套 Figma MCP 工具和 skills**；另外 Codex↔Figma 有官方双向联动（design-to-code / code-to-design）。
- **Code Connect**：本地写 `.figma.ts` 模板文件，`npx figma connect publish` 发布；agent 侧
  `get_code_connect_suggestions` → **人工确认** → `send_code_connect_mappings` 保存映射。

### 两者的共同操作逻辑（即"他们的方式"）
1. **MCP over HTTP(SSE) 的 JSON-RPC 2.0 调用**，服务注册在配置文件里，一次配置长期使用；
2. **URL 驱动定位**：fileKey + nodeId 精确定位节点（桌面端则跟随当前选中 selection）；
3. **skill 固化调用顺序和校验**（先加载 guidance，再调工具，资产必须落地，实现后要截图对比）；
4. **一次拉齐完整设计上下文**：结构化参考代码 + 截图 + 变量 token + Code Connect 映射 + 资产下载地址 + 交互/动效；
5. **双向闭环**：design→code（上述流程）、code→design（`html_to_figma` / `send_code_to_figma`）、评论走查、版本保存。

## 二、现有操作方式与差距分析

**现状**：Figma MCP 提供 60 个工具，需要逐个手工拼参数调用。

**已有能力（部分已超过竞品的点）**：读写双向 —— `use_figma`（Plugin API 写 Figma）、`html_to_figma`、
`send_code_to_figma`（git/github/上传三种导入）、`generate_figma_design`（网页抓取进 Figma）；
评论读写与 resolve、版本保存 `save_file_version`、分支 `create_branch`、库与 guidelines、
`get_interaction_context` / `get_motion_context`（交互与动效上下文）、weave 工作流、生成式插件与 shader。

**差距（本套件要补的点）**：

| 差距 | 竞品做法 | 本套件对策 |
|---|---|---|
| 每次手动拼工具参数，缺少配置化的 MCP 客户端 | `config.toml` / `.mcp.json` / `claude mcp add` 注册一次 | `config/mcp.toml` + `lib/mcp_client.rb`（标准 MCP Streamable-HTTP 客户端） |
| URL 需手工解析 fileKey/nodeId | 内置解析规则（含 branch/make） | `lib/figma_url.rb`（规则与官方文档一致，含单测） |
| sessionId 需手动贯穿每次调用 | server 侧会话管理 | `FigmaSession` 等价实现：`create_session` 一次，自动注入所有文件类工具（`lib/figma.rb`） |
| 官方返回的临时 URL/截图无法直接落盘 | 本地 CLI 可直接 curl 落盘 | 截图强制 `enableBase64Response` 并解码写本地 PNG；资产脚本把临时 URL 整理成 curl 命令 |
| 调用顺序靠记忆，易漏 token/code-connect/assets | skills 强制流程 | `scripts/*.rb` 每个命令 = 一个 skill 的完整流程（design-to-code 主流程一次拉齐 5 类上下文） |
| 资产难以落到项目目录 | `download_assets` + 本地落盘 | `figma-assets.rb` 收集下载地址生成 curl 批量命令 |

## 三、目录结构

```
figma-bridge/
├── bin/
│   ├── ruby-figma-bridge                # ★ 新 CLI 入口（v0.8+）：ruby-figma-bridge <subcommand> [url] [--key=value ...]
│   └── figma                       # 【已废弃】兼容 shim，转发到 ruby-figma-bridge
├── run_tests.sh                    # minitest 套件（Ruby 2.6.10）
├── run_specs.sh                    # ★ RSpec 套件（rbenv Ruby 4.0.9）
├── Gemfile                         # ★ gem 依赖声明（Phase 4 准备）
├── config/
│   ├── mcp.toml                  # 本地配置（旧版位置，向后兼容；推荐改用 ./.ruby-figma-bridge/mcp.toml）
│   └── mcp.example.toml          # ★ 示例配置（gem 自带，含全部字段说明，不含真实 token）
├── lib/
│   ├── figma_bridge.rb             # 统一入口：require "figma_bridge"
│   └── figma_bridge/
│       ├── version.rb              # gem 版本号
│       ├── cli.rb                  # ★ CLI 子命令分发（短名→脚本映射）
│       ├── config.rb               # ★ 多级配置查找（--config > ENV > ./.ruby-figma-bridge/ > ~/.config/ > 旧版兼容）
│       ├── mcp_client.rb           # MCP Streamable-HTTP 客户端（JSON-RPC + SSE + Mcp-Session-Id + Bearer）
│       ├── figma_url.rb            # 官方 URL 解析规则（fileKey/nodeId/branch/make）
│       ├── args.rb                 # 命令行参数解析（裸参=url，--key=value 覆盖 ARGS，值自动 JSON 解析）
│       ├── util.rb                 # 从 MCP 返回捞 base64 / 收集下载 URL
│       ├── fidelity.rb             # ★还原度规则清单 FIDELITY_CHECKLIST（官方 skill + Codex 工作流 + v1-v4 实战蒸馏）
│       ├── layer_lint.rb           # ★图层组织体检引擎（R1-R8 规则，docs/layer-organization.md 的可执行化）
│       ├── session_diff.rb         # ★会话快照差异引擎（人类修改检测，figma-sync 的核心）
│       ├── pixel_diff.rb           # ★vips CLI 像素 diff（.v 中间格式防裁剪，输出热力图 + 不一致占比）
│       ├── brief.rb                # brief 生成逻辑
│       ├── js_kit.rb               # ★Figma Plugin API JS 工具包（写操作注入）
│       └── figma.rb                # 高层 client：自动 session + 60 个工具方法 + TOML 配置 + 连接错误提示
├── scripts/                        # 每个脚本 = 官方一个 skill / 一个常用工作流（也可直接 ruby scripts/xxx.rb 改 ARGS 跑）
│   ├── figma-pages.rb              # 列顶层页面（get_metadata 不传 nodeId）
│   ├── figma-inspect.rb            # 节点结构树，钻取子节点
│   ├── figma-design-to-code.rb     # ★主流程：skillNames+sparse补拉+design_context+tokens+code_connect+screenshot → brief（含 checklist）
│   ├── figma-tokens.rb             # 导出设计 token（扁平表，可转 tokens.css/json）
│   ├── figma-assets.rb             # 下载节点资产（导出图/原始位图/SVG），生成 curl 落地命令
│   ├── figma-screenshot.rb         # 高清截图（base64→本地 PNG），用于实现后视觉对比
│   ├── figma-comments.rb           # 评论拉取/按节点过滤/标记解决
│   ├── figma-code-connect.rb       # Code Connect：已有映射/建议/保存（对应 figma-code-connect）
│   ├── figma-write.rb              # use_figma 写操作模板（对应 figma-use）
│   ├── figma-sync-code.rb          # 代码→Figma：html_to_figma 自包含 HTML 转图层
│   ├── figma-new-file.rb           # 新建文件（planKey 自动从 whoami 选）
│   ├── figma-gen-image.rb          # ★AI 文生图进文件（消耗 Figma AI credits）
│   ├── figma-gen-icon.rb           # ★AI 文生矢量图标/插画（credits），自动抽 SVG asset
│   ├── figma-diagram.rb            # Mermaid → FigJam 图（可自动新建 board）
│   ├── figma-export-video.rb       # 动画关键帧 → MP4，自动轮询 jobId
│   ├── figma-weave.rb              # ★Weave 全家桶：工具/模型/工作流/报表（付费需 --ack_cost 确认）
│   ├── figma-shaders.rb            # Shader 库管理（fill/effect）
│   ├── figma-plugins.rb            # 生成式插件库管理
│   ├── figma-skill.rb              # 创建个人 Custom Skill（先预览，--yes 确认）
│   ├── figma-diff.rb               # ★像素 diff：设计截图 vs 渲染截图 → 热力图 + 不一致占比
│   ├── figma-verify.rb             # ★还原度验收流水线：多断点截图 + 逐个 diff + markdown 验收报告
│   ├── figma-lint.rb               # ★图层组织体检：R1-R8 规则检查结构树，markdown 报告，error 时退出码 1（CI 门禁）
│   ├── figma-snapshot.rb           # ★轮末快照：metadata + 时间戳 + git commit → docs/snapshots/
│   └── figma-sync.rb               # ★轮初对照：输出«人类修改报告»，--deep 深思考开关，强制安全协议（永不覆盖用户修改）
├── test/                           # minitest：10 个文件，103 runs
│   ├── test_url.rb / test_args.rb / test_mcp_client.rb / test_config.rb / test_config_lookup.rb / test_pixel_diff.rb / test_bridge_flow.rb / test_layer_lint.rb / test_session_diff.rb / test_scripts.rb
├── spec/                           # ★ RSpec：7 个文件，105 examples（Phase 3）
│   ├── spec_helper.rb / args_spec.rb / figma_url_spec.rb / layer_lint_spec.rb / session_diff_spec.rb / mcp_client_spec.rb / pixel_diff_spec.rb / config_spec.rb
├── docs/research-notes.md          # 调研过程、CC/Codex 还原度结论、踩坑记录
├── docs/sop.md                     # ★标准工作流 v0.5（动工前采样门禁 + 图层组织规范 + 12 条铁律）
├── docs/layer-organization.md      # ★图层组织规范（figma-lint 的规则出处）
├── docs/execution-report-*.md      # ★经验抽象与应用执行报告（还原度底线 + 图层组织）
├── docs/lint/                      # figma-lint 犬食报告与元数据存档
├── docs/snapshots/                 # ★会话快照（figma-snapshot 输出）与 sync 演示报告
└── CHANGELOG.md
```

## 四、使用方法

**0. 依赖**：Ruby ≥ 2.6；纯 Ruby gem `toml-rb`（`gem install --user-install toml-rb`，解析 TOML 配置）；
像素 diff 用系统 **vips CLI**（libvips 8.x，如 `/opt/homebrew/bin/vips`，无需 ruby-vips gem）；其余只用标准库。

**1. 选择 server 模式**（改 `config/mcp.toml` 的 `use_remote`）：
- 本地桌面（推荐，免 token）：Figma 桌面端打开文件 → Dev Mode（`Shift+D`）→ 右侧栏启用 **desktop MCP server**（`http://127.0.0.1:3845/mcp`），`use_remote = false`；
- 远程：`use_remote = true`，并 `export FIGMA_OAUTH_TOKEN=...`（等价 Codex 的 `bearer_token_env_var`）；
- 也可直接 `export FIGMA_MCP_URL=https://mcp.figma.com/mcp` 覆盖。

**2. 运行命令**（v0.8+ 推荐新 CLI `bin/ruby-figma-bridge`，短子命令；旧 `bin/ruby-figma` 仍可用但会打印废弃警告）：
```bash
# 新 CLI（v0.8+）
./bin/ruby-figma-bridge list                 # 列出全部命令
./bin/ruby-figma-bridge doctor --ping=true   # 环境自检
./bin/ruby-figma-bridge brief "...?node-id=1-2" --out_dir=brief-out   # ★设计 brief
./bin/ruby-figma-bridge lint "...?node-id=1-2" --out=lint.md          # 图层体检
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --out=diff.png  # 像素 diff
./bin/ruby-figma-bridge write "..." --code_file=fix.js --with_kit=1 --confirm=true  # 写操作（确认门禁）
./bin/ruby-figma-bridge version "..." --title="v2" --description="..."  # 存档
./bin/ruby-figma-bridge snapshot "...?node-id=1-2"                     # 轮末快照
./bin/ruby-figma-bridge sync "...?node-id=1-2" --deep=true             # 轮初差异同步

# 也兼容完整脚本名（向后兼容）
./bin/ruby-figma-bridge figma-doctor --ping=true
./bin/ruby-figma-bridge figma-pages "https://www.figma.com/design/<fileKey>/<name>"

# 旧入口（已废弃，打印警告后转发）
ruby bin/figma figma-doctor --ping=true
```
参数规则：第一个裸参数 = url；`--key=value` 覆盖脚本里的 ARGS 键（`-` 会转成 `_`，值自动识别为数字/布尔/JSON）。

**从 bin/figma 迁移到 bin/ruby-figma-bridge**（v0.8）：
| 旧用法 | 新用法 |
|---|---|
| `ruby bin/figma figma-doctor` | `./bin/ruby-figma-bridge doctor` |
| `ruby bin/figma figma-brief <url>` | `./bin/ruby-figma-bridge brief <url>` |
| `ruby bin/figma figma-lint <url>` | `./bin/ruby-figma-bridge lint <url>` |
| `ruby bin/figma figma-diff --design=a --render=b` | `./bin/ruby-figma-bridge diff --design=a --render=b` |
| `ruby bin/figma figma-write <url> --confirm=true` | `./bin/ruby-figma-bridge write <url> --confirm=true` |
| `ruby bin/figma figma-version <url>` | `./bin/ruby-figma-bridge version <url>` |
| `ruby bin/figma figma-snapshot <url>` | `./bin/ruby-figma-bridge snapshot <url>` |
| `ruby bin/figma figma-sync <url>` | `./bin/ruby-figma-bridge sync <url>` |
| `ruby bin/figma list` | `./bin/ruby-figma-bridge list` |
未映射短名的命令（如 `figma-pages`、`figma-tokens`）仍可通过完整脚本名调用：`./bin/ruby-figma-bridge figma-pages <url>`。

**2.5 设计还原度闭环**（对标 Codex "截图→代码→Playwright 多 viewport 对比→迭代" 的 loop）：
```bash
./bin/ruby-figma-bridge brief "...?node-id=1-2" --out_dir=brief-out   # ★一条命令出开发 brief（design.png/asset-urls.txt/brief.json）
# ...按 brief 里的 FIDELITY_CHECKLIST 用项目组件/tokens 实现...
./bin/ruby-figma-bridge figma-screenshot "...?node-id=1-2" --out=design.png # 设计截图落地
# 本地起服务，浏览器/Playwright 截渲染图 render.png（多断点各一张）
./bin/ruby-figma-bridge diff --design=design.png --render=render.png --out=diff.png   # 单张像素 diff + 热力图
# 或一次性多断点验收，生成 markdown 报告：
./bin/ruby-figma-bridge figma-verify "..." --node_ids="1-2,5-6" --renders="desktop.png,mobile.png" --out=verify-report.md
# 按报告和热力图修复后重跑，直到不一致像素占比趋近 0
./bin/ruby-figma-bridge write "..." --code_file=fix.js --with_kit=1 --description="修复" --confirm=true  # 改图（注入 JS_KIT）；写操作有确认门禁
./bin/ruby-figma-bridge version "..." --title="v2" --description="..."                # 存档
./bin/ruby-figma-bridge doctor --ping=true                                          # 环境自检（含 vips/vipsheader/配置/MCP 握手）
```
**2.6 图层组织体检**（`docs/layer-organization.md` 规范的可执行化，v0.5 新增）：
```bash
./bin/ruby-figma-bridge lint "...?node-id=809-2" --out=lint.md     # 连 MCP 体检结构树（R1-R8）
./bin/ruby-figma-bridge lint --file=meta.xml --out=lint.md         # 离线模式：体检已保存的 metadata XML
./bin/ruby-figma-bridge lint --file=meta.xml --strict=true         # CI 门禁：warn 升级 error，有 error 退出码 1
# 犬食报告见 docs/lint/lint-report-809-2.md
```
**2.7 会话快照与同步**（v0.6，人机协作安全模型，SOP 第 8 节）：
```bash
./bin/ruby-figma-bridge snapshot "...?node-id=809-2"                 # 轮末：存快照到 docs/snapshots/
./bin/ruby-figma-bridge sync "...?node-id=809-2" --deep=true --out=sync.md  # 轮初：输出«人类修改报告»
# 安全协议（报告强制附带）：检测到«应用到所有相关页面»类请求时先出报告请用户判断；
# 铺展前必须询问«新建 frame（默认）还是覆盖原图»；未经确认禁止写操作；用户手动修改永不覆盖
```
标准 SOP 见 `docs/sop.md`（v0.5：动工前采样门禁 + 图层组织规范 + 12 条铁律 + 会话快照同步）；还原度规则清单见 `lib/fidelity.rb`，图层组织规范见 `docs/layer-organization.md`，经验抽象见 `docs/execution-report-*.md`，调研结论见 `docs/research-notes.md`，实战记录见 `docs/debug-log-…` 与 `docs/polish-log-…`。

**3. 测试**（双套件并行）：
```bash
./run_tests.sh    # minitest 套件（系统 Ruby 2.6.10）：10 个文件，103 runs 全绿
./run_specs.sh    # RSpec 套件（rbenv Ruby 4.0.9）：7 个 spec 文件，105 examples 全绿
```
- **minitest**（`test/`）：在系统 Ruby 2.6.10 上运行，覆盖配置、像素 diff、脚本完整性、MCP 端到端等
- **RSpec**（`spec/`）：在 rbenv Ruby 4.0.9 上运行（RSpec 3.13），覆盖 args/figma_url/layer_lint/session_diff/mcp_client/pixel_diff/config；无 vips 时 pixel_diff spec 自动 skip
- 两套件代码库双版本兼容（2.6.10 和 4.0.9 均全绿）

**维护注意**：
- `lib/figma_bridge/figma.rb` 的 `SESSION_TOOLS` 是硬编码列表——Figma MCP 新增文件类工具时需同步更新，否则调用不会自动携带 sessionId；
- `figma-write` 有写操作确认门禁：必须显式 `--confirm=true` 才执行（v0.6 安全模型），代表用户已确认本次写操作；
- `lib/figma_bridge/mcp_client.rb` 的协议版本默认 `2025-06-18`，可用环境变量 `MCP_PROTOCOL_VERSION` 覆盖；SSE 响应当前按«单个 JSON-RPC 响应»处理（见代码注释）。

## 五、Figma 开放能力全景与"巧妙利用"（v0.2 新增）

除设计稿读取/代码互转外，Figma MCP 还开放了以下能力，已全部封装进 `lib/figma.rb` 并配了脚本：

| 能力 | 工具 | 脚本 | 注意 |
|---|---|---|---|
| 文生图进文件 | `generate_image` | `figma-gen-image` | 付费，消耗 Figma AI credits；传 nodeId 可替换已有节点图片 fill |
| 文生矢量图标/插画 | `generate_vector_illustration` | `figma-gen-icon` | 付费；产出可编辑矢量，脚本自动接 `get_design_context` 抽 SVG asset，提示用 `figma-assets` 落地 |
| Mermaid → FigJam 图 | `generate_diagram` | `figma-diagram` | 需 board fileKey，`--new=true` 自动建 FigJam 文件 |
| 关键帧动画 → MP4 | `export_video` | `figma-export-video` | 自动轮询 jobId，输出 curl 落地命令 |
| Weave AI 工作流/模型 | `weave_*` 14 件 | `figma-weave` | 账号需先绑定 app.weavy.ai/connect/figma；付费 run 先报价，`--ack_cost` 确认才执行 |
| WebGPU shader 库 | `create/get/update/list_shaders`, `list_file_shaders` | `figma-shaders` | 文件内可用 `figma.importShaderById` 应用 |
| 生成式插件库 | `create/get/update/list_generative_plugins` | `figma-plugins` | "能改画布的可运行工具"，与 shader 区分 |
| 个人 Custom Skill | `create_custom_skill`, `edit_custom_skill` | `figma-skill` | 官方要求先预览后确认，脚本默认只打印预览，`--yes` 才保存 |
| 建文件/分支/上传资产 | `create_new_file`, `create_branch`, `upload_assets` | `figma-new-file` 等 | planKey 缺省自动从 whoami 选 |

**已实战验证**（演示文件 `https://www.figma.com/design/eiTf4wWE40s1ob75mWv3WW`，可删）：
`use_figma` 画卡片 → `generate_vector_illustration` 生成火箭矢量图标 →
`get_design_context` 自动把图标识别为 SVG asset 引用 → `get_screenshot` base64 内联截图 → `save_file_version` 存档。
注：该次生成调用了 Figma AI credits。
