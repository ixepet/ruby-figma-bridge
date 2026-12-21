# Node Ecosystem Research & Borrowing Log (v0.13.0)

Research date: 2026-12-21. Goal: find mature Node-ecosystem counterparts of ruby-figma-bridge,
identify what they do better, and adopt the best ideas in Ruby. What shipped is summarized in
CHANGELOG v0.13.0; this document records the comparison itself.

## Tools surveyed

| Tool | Kind | Standout strengths |
|---|---|---|
| Framelink / figma-developer-mcp (GLips, 13k+ stars, ~84k weekly npm downloads) | MCP server over Figma REST + PAT | PAT-only auth (no OAuth, no desktop app, any plan); ~90% context compression; `--format=yaml\|tree` with `globalVars` dedup; `download_figma_images` writes assets into a sandboxed `--image-dir`; `fetch` subcommand shares one pipeline with the MCP tool; per-request `X-Figma-Token` in HTTP mode; `--proxy` + standard proxy envs; `--skip-image-downloads` tool-surface control |
| @tmegit/figma-developer-mcp (fork) | MCP server | 99.5% payload reduction; CSS-aligned property names (`backgroundColor`, `flexDirection`) matching LLM training distribution |
| cursor-talk-to-figma-mcp | MCP server + WebSocket + Figma plugin | ~50 atomic write tools; batch ops (`set_multiple_text_contents`, chunked `scan_text_nodes`); instance-override propagation; native annotations; built-in strategy prompts |
| FigmaToCode (7k+ stars) | Figma plugin + CLI + MCP | one normalized layer tree → 5 generators (HTML/Tailwind/Flutter/SwiftUI/Compose); responsive naming convention `Catalog @ 360`; every export returns `code + files + textStyles + diagnostics`; KNOWN_GAPS.md; layer-count guardrails (4k limit, 1.2k preview skip) |
| Official Figma MCP + skills | reference | `create_design_system_rules` prompt; `download_assets` 20 nodes/call with raw source images; `export_video`; comment filters |
| pixelmatch | diff library | YIQ perceptual color delta; anti-aliased pixel detection & ignoring; `diffColorAlt` add-vs-remove coloring; `diffMask`; 0.1-alpha unchanged blending |
| reg-cli | batch diff CLI | directory-level pairing (actual/expected/diff); added/deleted detection; HTML report with side-by-side viewer; `-U` baseline update; two-level thresholds (pixel + image rate/pixel count); parallel compare |
| Argos / lost-pixel | visual-regression platforms | baselines from Git history, PR checks, review UI — lost-pixel team has since joined Figma and is sunsetting the product |
| style-dictionary / tokens-studio | token pipelines | DTCG format, alias/reference resolution, multi-platform outputs |

## What we already had (equal or ahead)

Bilingual skill system, layer-organization lint (R1–R10 + offline XML + CI gate), session
snapshot/sync human-modification report, recipe compiler, dual-driver pixel diff architecture,
doctor, official URL parsing, session threading, full 60-tool wrapper — none of these have a
Node counterpart.

## Adopted in v0.13.0

1. **REST direct-read channel** (`rest_client.rb`, `fetch`) — Framelink's core: kills the
   OAuth/desktop/quota pain. Biggest win.
2. **Perceptual diff** (`--metric=perceptual`, `--diff_style=annotated`) — pixelmatch port.
3. **Batch diff + HTML/JSON reports + baseline update** (`batch_diff.rb`) — reg-cli.
4. **Token-lean formats** (`design_format.rb`, `--output_format=yaml|tree`) — Framelink + @tmegit.
5. **Assets to disk** (`Util.download_file`, `figma-assets --download`) — Framelink.
6. **Responsive frame convention** (`brief --responsive`) — FigmaToCode.
7. **Proxy support** (`proxy = env|none|URL` in MCP + REST clients) — Framelink.

## Deliberately not adopted

- **Telemetry** (Framelink): privacy-sensitive for a personal gem.
- **WebSocket plugin channel** (cursor-talk-to-figma): official `use_figma` already covers remote
  writes; maintaining a JS plugin duplicates effort.
- **Cloud review platform** (Argos/Percy model): out of scope.
- **stdio MCP server mode**: valuable but large; candidate for a future release.
- **DTCG token export** (style-dictionary): candidate for a future release.

## Further candidates (not yet done)

- `export_video` wrapper polish, comment-filter parameters (official parity)
- KNOWN_GAPS-style diagnostics section in brief output (FigmaToCode)
- Baselines-from-git-history flow for `diff --actual` (Argos idea, local variant)

---

# 中文版

调研日期：2026-12-21。目标：找出 Node 生态中成熟的同类工具，对比 ruby-figma-bridge，
把别人做得更好的地方用 Ruby 借鉴落地。已发布内容见 CHANGELOG v0.13.0，本文记录对比本身。

## 调研对象

| 工具 | 形态 | 突出优势 |
|---|---|---|
| Framelink / figma-developer-mcp（13k+ stars，周下载约 8.4 万） | MCP server（REST + PAT） | 仅需 PAT：无 OAuth、不开桌面端、任何套餐可用；上下文压缩约 90%；`--format=yaml\|tree` + `globalVars` 去重；`download_figma_images` 沙箱目录直接落盘；`fetch` 子命令与 MCP 工具共用同一管线；HTTP 模式 per-request `X-Figma-Token`；`--proxy` + 标准代理环境变量；`--skip-image-downloads` 收缩工具面 |
| @tmegit/figma-developer-mcp（fork） | MCP server | 载荷缩减 99.5%；属性名 CSS 对齐（`backgroundColor`/`flexDirection`）贴合 LLM 训练分布 |
| cursor-talk-to-figma-mcp | MCP server + WebSocket + 插件 | 约 50 个原子写工具；批处理（批量文本替换、分块扫描）；instance override 传播；原生 annotations；内置策略 prompts |
| FigmaToCode（7k+ stars） | 插件 + CLI + MCP | 一棵 normalized layer tree → 5 生成器；响应式命名约定 `Catalog @ 360`；输出统一带 `diagnostics`；KNOWN_GAPS.md；层数护栏 |
| 官方 Figma MCP + skills | 参照系 | `create_design_system_rules`；`download_assets` 20 节点/次含原图；`export_video`；评论过滤 |
| pixelmatch | diff 库 | YIQ 感知色差；抗锯齿像素识别与忽略；`diffColorAlt` 区分增/删；`diffMask`；未变像素 0.1 alpha 淡显 |
| reg-cli | 批量 diff CLI | 目录级配对；added/deleted 检测；HTML 报告并排对比；`-U` 更新基线；像素级+图片级双阈值；并行比对 |
| Argos / lost-pixel | 视觉回归平台 | Git 历史基线、PR 检查、审批 UI——lost-pixel 团队已加入 Figma、产品停维 |
| style-dictionary / tokens-studio | token 管线 | DTCG 格式、别名解析、多平台输出 |

## 我们已有（持平或领先）

双语 skill 体系、图层组织 lint（R1–R10 + 离线 XML + CI 门禁）、人机协作快照差异、recipe 编译器、
双驱动 diff 架构、doctor、官方 URL 解析、session 贯穿、60 工具全封装——这些在 Node 生态没有对等物。

## v0.13.0 已借鉴落地

1. **REST 直读通道**（`rest_client.rb`、`fetch`）——Framelink 核心，消掉 OAuth/桌面端/额度三大痛点，收益最大
2. **感知 diff**（`--metric=perceptual`、`--diff_style=annotated`）——pixelmatch 移植
3. **批量比对 + HTML/JSON 报告 + 基线更新**（`batch_diff.rb`）——reg-cli
4. **省 token 格式**（`design_format.rb`、`--output_format=yaml|tree`）——Framelink + @tmegit
5. **资产直接落盘**（`Util.download_file`、`figma-assets --download`）——Framelink
6. **响应式 frame 约定**（`brief --responsive`）——FigmaToCode
7. **代理支持**（MCP/REST 客户端 `proxy = env|none|URL`）——Framelink

## 明确不借鉴

- **遥测**（Framelink）：个人 gem，隐私敏感
- **WebSocket 插件通道**（cursor-talk-to-figma）：官方 `use_figma` 已覆盖远程写入，再养一个 JS 插件重复
- **云端审批平台**（Argos/Percy 模式）：超出工具定位
- **stdio MCP server 模式**：有价值但工作量大，留待后续版本
- **DTCG token 导出**（style-dictionary）：留待后续版本

## 后续候选

- `export_video` 封装打磨、评论过滤参数（对齐官方）
- brief 输出加 KNOWN_GAPS 式诊断段（FigmaToCode）
- `diff --actual` 的 git 历史基线流（Argos 思路的本地变体）
