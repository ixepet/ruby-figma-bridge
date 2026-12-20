# 数据集说明

> 第四篇：实战评测与数据闭环。本目录存放评测数据集。

## 目录结构

```
datasets/
├── README.md              # 本文件
├── public/                # 脱敏/合成样本，可入库
│   ├── l1-simple/         # L1：简单单组件还原
│   ├── l2-medium/         # L2：中等页面还原
│   ├── l3-complex/        # L3：复杂页面还原
│   └── traps/             # 陷阱样本（已知坑位）
├── private/               # 真实 URL 和截图，不入库（.gitignore）
└── holdout/               # 冻结的验收集，禁止反向迭代调参
```

## 样本格式

每个样本目录包含：

```
<sample-id>/
├── design.png           # 设计截图（脱敏）
├── brief.json           # brief 输出
├── meta.json            # 元信息（任务描述、难度、预期要点）
├── expected_notes.md    # 人工标注的验收要点
└── run_schema.json      # 运行时填写的 run JSON（符合 schemas/run-v1.json）
```

## 数据集分级

| 级别 | 内容 | 是否入库 |
|---|---|---|
| `public/` | 合成/脱敏样本 | ✅ 可入库 |
| `private/` | 真实 Figma URL、用户数据 | ❌ 不入库、不进 gem |
| `holdout/` | 冻结验收集 | ✅ 入库但禁止调参 |

## 版本冻结

- `holdout/` 集版本冻结，禁止反向迭代后再调参
- 每次扩样本记录 `dataset_version`
- run JSON 必须带 `dataset_version` 字段，否则前后结果不可对比

## 脱敏要求

- 不得含真实 token、真实 Figma URL、用户数据
- CI 可加扫描检查
