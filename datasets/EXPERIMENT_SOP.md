# 实验 SOP（第四篇：成本与安全护栏）

> 实战评测的实验红线。每次实验前必读。

## 实验前检查清单

- [ ] `figma-bridge doctor --json` 存档（环境差异才能解释）
- [ ] 确认使用测试文件/副本，**禁止写正式 Figma 文件**
- [ ] 设置 token 上限 / 轮次上限 / 付费调用上限
- [ ] 付费能力（generate_image/weave）默认关闭
- [ ] 所有写回强制 `--dry_run=true`

##实验红线

| 红线 | 说明 |
|---|---|
| Token 上限 | 单次实验不超过设定值，超限自动停并记录 |
| 轮次上限 | 修复轮次不超过设定值（如 5 轮） |
| 付费调用 | 默认关闭，单独实验单独批准 |
| 写回限制 | 强制 `--dry_run=true`，只有明确批准才 `--confirm=true` |
| 文件隔离 | 实验用副本文件 + 独立低权限 token，与正式文件物理隔离 |
| 裸模型对照 | 只做离线/受控实验：只读不写、用 mock 或只读 MCP |

## 误写可观测性

每次 run 前后必须存 `snapshot hash`：

```bash
# Run 前
figma-bridge snapshot "<test-url>" --out=before.snap

# ... 执行实验 ...

# Run 后
figma-bridge snapshot "<test-url>" --out=after.snap
figma-bridge sync "<test-url>" --snapshot=before.snap --json
# 检查 wrong_writes=0 且 covered_user_edits=0
```

没有 snapshot 对比就不能声称「误写=0」。

## 失败记录

每条失败记录必须包含：
- `failure_code`（见 docs/error-codes.md）
- `failure_layer`（CLI / heuristics / Skill / schema / model）
- 复现步骤

同类失败重复出现，就补进 `heuristics/` 或 Skill 铁律，**而不是每次靠 prompt 提醒**。
