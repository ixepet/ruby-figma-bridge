# 研究记录：Claude Code / Codex 的 Figma 操作模式 & 设计还原度结论

> 过程记录，2026-12。调研对象：Figma 官方 MCP server 文档与 `figma/mcp-server-guide` GitHub 仓库（skills 源码）、
> OpenAI 官方文档（Codex Figma use-cases / 前端 prompt 指南 / blog）、社区最佳实践文章。

## 一、调研过程

1. 搜索并阅读了 Figma 官方文档：MCP server 工具全表（60 个）、remote/desktop 两种 server、
   `claude mcp add` / codex `config.toml [mcp_servers]` 的注册方式。
2. 直接从 `github.com/figma/mcp-server-guide` 拉取了官方 skills 源码：
   `figma-design-to-code/SKILL.md`（还原度核心规则）、`figma-use/SKILL.md`（418 行，写操作/自校正规则）、
   `figma-code-connect/SKILL.md`（528 行，Code Connect 工作流）。
3. 阅读 OpenAI 官方文档：`developers.openai.com/codex/use-cases/figma-designs-to-code`、
   `frontend-designs`（Playwright 多 viewport 截图对比）、`api/docs/guides/frontend-prompt`（前端还原度"do not"清单）。
4. 在本机实战验证：建演示文件 → `use_figma` 画卡片 → `generate_vector_illustration` 生成矢量图标 →
   `get_design_context`（自动识别 SVG asset）→ `get_screenshot`（base64 内联）→ `save_file_version`。
   weave_* 实测返回"需先绑定 app.weavy.ai/connect/figma"。

## 二、Claude Code / Codex 的操作模式（结论）

| 维度 | 模式 |
|---|---|
| 连接 | 配置化注册一次（`claude mcp add` / codex `config.toml` + `bearer_token_env_var` + `codex mcp login`），本地可走桌面 `127.0.0.1:3845` 免 token |
| 定位 | URL 解析 fileKey/nodeId；桌面端跟随当前选中 selection |
| 流程 | skills 固化顺序：先加载 skill → `create_session` → sessionId 贯穿 → 按 skill 调工具 |
| 上下文 | 一次拉齐：`get_design_context`（参考代码+截图+资产）+ `get_variable_defs` + `get_code_connect_map` + `get_metadata`（大文件先建地图） |
| 还原度关键 | **截图是视觉靶子**（永不当资产）；sparse 响应必须按子节点批量补拉；绝对定位→原生布局；Code Connect 节点必须直接复用组件；资产全部下载到本地、SVG 不改 root 宽高；实现后用浏览器（Codex 用 Playwright）在**多 viewport/多状态**截图与设计稿像素对比、迭代到匹配 |
| 闭环 | design→code→渲染截图→对比→修复，逐 frame/断点/状态重复；交付前必须做过真实渲染与设计稿的视觉确认 |

## 三、还原度（fidelity）结论 —— 已固化为 `lib/fidelity.rb` 的 FIDELITY_CHECKLIST

1. 首轮 AI 还原度通常 85–90%，最后 10–15%（断点、圆角、阴影、RTL）必须人工/像素级核对；
2. 永远以截图作为视觉靶子做双图对比（我们用 `figma-diff`/`figma-verify` + vips 做像素级，替代 Playwright 的角色）；
3. 多断点/多状态分别验收，不要只看桌面默认态；
4. 资产四处核对（本地文件/设计槽位/调用点/渲染几何），单个错位即 FAIL；
5. 只验收本次范围，范围外偏差只记录不改；
6. 大文件先 `get_metadata` 建结构地图再按需拉节点，避免截断。

## 四、本轮工程化结论（踩坑记录）

- gem 安装：系统 gem 目录无写权限 → `gem install --user-install toml-rb`（纯 Ruby，兼容 Ruby 2.6）；
  `ruby-vips` 装不上（ffi 需 Ruby≥3.0），但系统已有 `vips` CLI 8.19 → 像素 diff 直接调 CLI；
- vips 踩坑：① 中间结果存 PNG 会被裁回 uchar，float diff 失真 → 中间文件用 `.v` 原生格式；
  ② 整数格式 subtract 会裁剪到区间（黑减白=0）→ 先 `cast float`；③ `bandjoin` 只吃两个输入 →
  单波段转三波段用 `colourspace x srgb`，去 alpha 用 `flatten`；④ `relational_const` 的枚举是
  `more/moreeq` 不是 `greater`；⑤ `vips header` 不存在 → 用 `vipsheader` 二进制读尺寸；
- TOML 踩坑：顶层数组 `tools = [...]` 写在 `[skills]` 之后会被归进 skills 表 → 顶层键必须放在所有 `[table]` 之前；
- 项目路径含空格（`Lenovo 1To`）→ 所有 shell 调用必须用 Shellwords 引号（测试里已覆盖）；
- CLI 入口需要 `ARGS.merge!` → ARGS 不能 `.freeze`（已加防回归测试）。
