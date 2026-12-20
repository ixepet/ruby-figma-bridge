---
name: figma-bridge
description: Use when the user provides a Figma URL, asks for design-to-code,
pixel fidelity verification, layer organization lint, or write-back edits
via figma-bridge CLI.
requires: figma-bridge >= 0.8, < 1.0
---

# figma-bridge Skill

## When to use

- 用户贴出 Figma 链接，要求还原设计、生成代码、改图、体检或验收
- 需要像素级对比设计稿与渲染图（diff）
- 需要图层组织体检（lint R1-R8）
- 需要会话快照/差异同步（snapshot/sync），检测用户手动修改
- 需要写回 Figma（write，需确认门禁）

## When NOT to use

- 只要静态图片，不涉及 Figma 文件操作
- 付费生成能力（generate_image/weave）但用户未确认报价
- 用户明确要求不使用 CLI，只想看设计稿

## Prerequisites

先跑 `figma-bridge doctor --json`，缺失项按 `hint` 字段修复：

```bash
figma-bridge doctor --json
# 读取 {ok, checks:[{name,status,detail,hint}]}
# status="fail" 的项必须先修复；status="warn" 的项按需安装
```

配置文件按以下顺序查找（doctor 会打印当前命中了哪一级）：
1. `--config=PATH`
2. `ENV["FIGMA_BRIDGE_CONFIG"]`
3. `./.figma-bridge/mcp.toml`（项目级，推荐）
4. `~/.config/figma-bridge/mcp.toml`（用户级）
5. `<project>/config/mcp.toml`（旧版兼容）

## Workflow

### 设计还原闭环（design-to-code）

```
brief → 实现 → screenshot → diff → 修复 → verify → version
```

1. `figma-bridge brief <url> --out_dir=brief-out` — 生成设计 brief（design.png + brief.json + asset-urls.txt）
2. 按 brief 中的 FIDELITY_CHECKLIST 用项目组件/tokens 实现
3. `figma-bridge figma-screenshot <url> --out=design.png` — 设计截图落地
4. 浏览器/Playwright 截渲染图 render.png
5. `figma-bridge diff --design=design.png --render=render.png --out=diff.png` — 像素 diff
6. 按热力图修复，重跑直到 mismatch_pct 趋近 0
7. `figma-bridge version <url> --title="v1" --description="..."` — 存档

### 改图闭环（write-back）

```
snapshot → 确认 → write → screenshot → version
```

1. `figma-bridge snapshot <url>` — 轮末快照
2. 用户手动修改后，下一轮 `figma-bridge sync <url> --deep=true` — 输出«人类修改报告»
3. 检测到«应用到所有相关页面»类请求时，强制先出报告，询问«新建 frame（默认）还是覆盖原图»
4. 确认后才 `figma-bridge write <url> --code_file=fix.js --confirm=true`
5. 改动后必截图目检 + `figma-bridge version` 存档

### 图层组织体检

```
lint → 只改组织 → diff 证明零回归 → lint 复检 0 warn → 存档
```

## Command index

| Intent | Command | Read | Next |
|---|---|---|---|
| 环境自检 | `figma-bridge doctor [--json] [--ping=true]` | JSON: `ok`, `checks[].status/hint` | fail 项按 hint 修复 |
| 生成 brief | `figma-bridge brief <url> --out_dir=DIR` | `brief-out/brief.json`, `design.png` | 按 checklist 实现 |
| 图层体检 | `figma-bridge lint <url> [--strict=true] [--json]` | lint报告，exit 2=有 error | 修组织问题 |
| 像素对比 | `figma-bridge diff --design=a.png --render=b.png [--json]` | `mismatch_pct`, 热力图 | 修视觉差异 |
| 轮末快照 | `figma-bridge snapshot <url>` | `docs/snapshots/` | 等待用户手动修改 |
| 轮初同步 | `figma-bridge sync <url> [--deep=true] [--json]` | «人类修改报告» | 确认后决定是否铺展 |
| 写操作 | `figma-bridge write <url> --code_file=fix.js --confirm=true` | 执行结果 | 截图 + version |
| 存档 | `figma-bridge version <url> --title="..."` | 版本号 | 继续下一轮 |
| Skill 导出 | `figma-bridge skill export --to=PATH [--force]` | 安装路径清单 | 在 Agent 中使用 |

退出码：`0`=成功，`1`=参数/配置/环境错误，`2`=有阻断 finding，`3`=MCP 连接/协议错误。

## Iron rules（九条铁律）

1. **用户手动修改最高优先级，AI 永不覆盖**
2. **铺展前先出报告，问「新建 frame 还是覆盖原图」，默认新建**
3. **任何写操作前必须用户明确确认**（`write` 需要 `--confirm=true`）
4. **付费能力（generate_image/weave）先报价确认**
5. **资产临时 URL 必须下载到本地，禁止写进代码**
6. **动工前参考图必须采样实测 + 输出要素对照表**
7. **改动后必截图目检 + 存档**
8. **包 try/catch 不等于安全，可能静默失败**（catch 内必须 warn）
9. **命名即地址，重命名等于改接口**

## References

- `references/sop.md` — 标准工作流详细说明
- `references/fidelity-checklist.md` — 还原度验收清单
- `references/layer-organization.md` — 图层组织规范（lint 规则出处）
- `references/troubleshooting.md` — 常见问题排查

## 版本对齐

```
requires: figma-bridge >= 0.8, < 1.0
```

CLI 与 Skill 版本同步记录在 CHANGELOG.md。Agent 调旧 CLI 遇参数不匹配时，先 `figma-bridge doctor` 看版本。
