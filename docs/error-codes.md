# Error Code Registry

> This file is generated from the REGISTRY in `lib/figma_bridge/error_codes.rb`; the two must be kept in sync.
> Iron rule: **only add codes, never delete old ones**. CI checks that every new code is registered.

## Environment / Configuration

| Code | Description | Default next_action |
|---|---|---|
| `CONFIG_NOT_FOUND` | Configuration file not found | `run ruby-figma-bridge doctor --json` |
| `CONFIG_INVALID` | Malformed configuration file | `run ruby-figma-bridge doctor --json` |
| `MCP_CONNECT_FAILED` | MCP connection failed | `run ruby-figma-bridge doctor --ping=true` |
| `MCP_PROTOCOL_ERROR` | MCP protocol error | `run ruby-figma-bridge doctor --json` |

## Arguments / Input

| Code | Description | Default next_action |
|---|---|---|
| `INVALID_ARGS` | Invalid arguments | `run ruby-figma-bridge help` |
| `URL_PARSE_ERROR` | Failed to parse the Figma URL | Check the URL format |
| `FILE_NOT_FOUND` | File does not exist | Check the file path |

## Schema Validation (Part 3)

| Code | Description | Default next_action |
|---|---|---|
| `SCHEMA_INVALID` | JSON Schema validation failed | Fix the input per the reported error field/rule |
| `UNSUPPORTED_SCHEMA_VERSION` | Unsupported schema_version | Upgrade the CLI or convert the input |
| `INVALID_RECIPE` | Malformed recipe | Refer to schemas/recipe-v1.json |
| `RECIPE_COMPILE_ERROR` | Recipe compilation failed | Check the recipe's ops and targets |

## Business Gates

| Code | Description | Default next_action |
|---|---|---|
| `WRITE_NOT_CONFIRMED` | Write operation not confirmed | Add `--confirm=true` after the user confirms |
| `DIFF_THRESHOLD_EXCEEDED` | Pixel diff exceeds the threshold | Inspect the heatmap and fix the visual differences |
| `LINT_HAS_ERRORS` | Layer lint reports errors | Fix the organization issues in the lint report |
| `SYNC_NEEDS_CONFIRM` | sync detected changes that need confirmation | Review the «Human Changes Report» and confirm |
| `PROTOCOL_BLOCK` | Safety protocol block (spread request) | Ask the user: create a new frame or overwrite? |

## Recipe Semantic Validation

| Code | Description | Default next_action |
|---|---|---|
| `TARGET_NOT_FOUND` | recipe target node does not exist | Check the target path in the recipe |
| `TARGET_OUT_OF_SCOPE` | target is outside the current snapshot scope | Keep targets within the current snapshot |
| `INVALID_COLOR` | Invalid color value | Use the #RGB or #RRGGBB format |

## Evaluation (Part 4)

| Code | Description | Owning layer |
|---|---|---|
| `BRIEF_INCOMPLETE` | Brief information incomplete | CLI |
| `MODEL_HALLUCINATION` | Model hallucination | model |
| `SCHEMA_INVALID` | Schema validation failed | schema |
| `DIFF_MISATTRIBUTED` | Diff attribution inaccurate | heuristics |
| `RENDER_ENV_DIFF` | Rendering environment difference | CLI |
| `WRITE_BLOCKED` | Write operation blocked | CLI |
| `CONTEXT_OVERFLOW` | Context overflow | model |
| `TOOL_UNSTABLE` | Tool unstable | CLI |

## Generic

| Code | Description | Default next_action |
|---|---|---|
| `INTERNAL_ERROR` | Internal error | `run ruby-figma-bridge doctor --json` |
| `NOT_IMPLEMENTED` | Feature not yet implemented | Check the CHANGELOG |

---

# 中文版

# 错误码注册表

> 本文件由 `lib/figma_bridge/error_codes.rb` 的 REGISTRY 生成，二者需同步更新。
> 铁律：**只增不删旧 code**。CI 检查新 code 已登记。

## 环境/配置

| Code | 描述 | 默认 next_action |
|---|---|---|
| `CONFIG_NOT_FOUND` | 未找到配置文件 | `run ruby-figma-bridge doctor --json` |
| `CONFIG_INVALID` | 配置文件格式错误 | `run ruby-figma-bridge doctor --json` |
| `MCP_CONNECT_FAILED` | MCP 连接失败 | `run ruby-figma-bridge doctor --ping=true` |
| `MCP_PROTOCOL_ERROR` | MCP 协议错误 | `run ruby-figma-bridge doctor --json` |

## 参数/输入

| Code | 描述 | 默认 next_action |
|---|---|---|
| `INVALID_ARGS` | 参数错误 | `run ruby-figma-bridge help` |
| `URL_PARSE_ERROR` | Figma URL 解析失败 | 检查 URL 格式 |
| `FILE_NOT_FOUND` | 文件不存在 | 检查文件路径 |

## Schema 校验（第三篇）

| Code | 描述 | 默认 next_action |
|---|---|---|
| `SCHEMA_INVALID` | JSON Schema 校验失败 | 按 error field/rule 修复输入 |
| `UNSUPPORTED_SCHEMA_VERSION` | 不支持的 schema_version | 升级 CLI 或转换输入 |
| `INVALID_RECIPE` | recipe 格式错误 | 参考 schemas/recipe-v1.json |
| `RECIPE_COMPILE_ERROR` | recipe 编译失败 | 检查 recipe ops 和 targets |

## 业务门禁

| Code | 描述 | 默认 next_action |
|---|---|---|
| `WRITE_NOT_CONFIRMED` | 写操作未确认 |用户确认后加 `--confirm=true` |
| `DIFF_THRESHOLD_EXCEEDED` | 像素 diff 超阈值 | 查看热力图修复视觉差异 |
| `LINT_HAS_ERRORS` | 图层 lint 存在 error | 修复 lint 报告中的组织问题 |
| `SYNC_NEEDS_CONFIRM` | sync 检测到需确认的改动 | 查看«人类修改报告»并确认 |
| `PROTOCOL_BLOCK` | 安全协议阻断（铺展请求） | 询问用户：新建 frame 还是覆盖？ |

## Recipe 语义校验

| Code | 描述 | 默认 next_action |
|---|---|---|
| `TARGET_NOT_FOUND` | recipe target 节点不存在 | 检查 recipe 中的 target 路径 |
| `TARGET_OUT_OF_SCOPE` | target 超出当前 snapshot 范围 | 限制 target 在当前 snapshot 内 |
| `INVALID_COLOR` | 颜色值不合法 | 使用 #RGB 或 #RRGGBB 格式 |

## 评测（第四篇）

| Code | 描述 | 归属层 |
|---|---|---|
| `BRIEF_INCOMPLETE` | brief 信息不完整 | CLI |
| `MODEL_HALLUCINATION` | 模型幻觉 | model |
| `SCHEMA_INVALID` | Schema 校验失败 | schema |
| `DIFF_MISATTRIBUTED` | diff 归因不准确 | heuristics |
| `RENDER_ENV_DIFF` | 渲染环境差异 | CLI |
| `WRITE_BLOCKED` | 写操作被阻断 | CLI |
| `CONTEXT_OVERFLOW` | 上下文溢出 | model |
| `TOOL_UNSTABLE` | 工具不稳定 | CLI |

## 通用

| Code | 描述 | 默认 next_action |
|---|---|---|
| `INTERNAL_ERROR` | 内部错误 | `run ruby-figma-bridge doctor --json` |
| `NOT_IMPLEMENTED` | 功能尚未实现 | 查看 CHANGELOG |
