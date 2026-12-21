# Fidelity Checklist — Design Fidelity Acceptance Checklist

> This file is `skills/ruby-figma-bridge/references/fidelity-checklist.md`.
> For the complete rules, see the project's `lib/figma_bridge/fidelity.rb` (FIDELITY_CHECKLIST).

## Before Starting Work (Sampling Gate)

- [ ] Reference images have been sampled and measured (actual values for color/font/spacing/border radius)
- [ ] Element mapping table has been output (design mockup element → implementation element mapping)
- [ ] Design tokens have been obtained (`ruby-figma-bridge figma-tokens <url>`)

## Layout Fidelity

- [ ] Overall size matches the design mockup (width/height)
- [ ] Padding matches the design mockup
- [ ] Child element spacing (gap) matches the design mockup
- [ ] Alignment (align/justify) matches the design mockup
- [ ] Overflow handling (overflow) matches the design mockup

## Visual Fidelity

- [ ] Background/fill colors match the design mockup (measured color values, not eyeballed)
- [ ] Text color/font size/font weight/line height match the design mockup
- [ ] Border radius matches the design mockup
- [ ] Shadow parameters match the design mockup
- [ ] Border thickness/color match the design mockup

## Content Fidelity

- [ ] Copy matches the design mockup word for word
- [ ] Icon/image assets have been downloaded locally (temporary URLs forbidden)
- [ ] Placeholder content has been replaced with real content

## Interaction Fidelity

- [ ] Click/hover states match the design mockup
- [ ] Disabled state matches the design mockup
- [ ] Loading/empty states match the design mockup

## Acceptance Method

```bash
# Pixel-level acceptance
ruby-figma-bridge diff --design=design.png --render=render.png --json
# Read mismatch_pct; target < 1%

# Layer-organization acceptance
ruby-figma-bridge lint "<url>" --strict=true
# Target: 0 error, 0 warn
```

---

# 中文版

# Fidelity Checklist — 还原度验收清单

> 本文件是 `skills/ruby-figma-bridge/references/fidelity-checklist.md`。
> 完整规则见项目 `lib/figma_bridge/fidelity.rb`（FIDELITY_CHECKLIST）。

## 动工前（采样门禁）

- [ ] 参考图已采样实测（颜色/字体/间距/圆角实测值）
- [ ] 要素对照表已输出（设计稿元素 → 实现元素映射）
- [ ] 设计 token 已获取（`ruby-figma-bridge figma-tokens <url>`）

## 布局还原

- [ ] 整体尺寸与设计稿一致（width/height）
- [ ] 内边距（padding）与设计稿一致
- [ ] 子元素间距（gap）与设计稿一致
- [ ] 对齐方式（align/justify）与设计稿一致
- [ ] 溢出处理（overflow）与设计稿一致

## 视觉还原

- [ ] 背景色/填充色与设计稿一致（实测色值，非目测）
- [ ] 文字颜色/字号/字重/行高与设计稿一致
- [ ] 圆角半径与设计稿一致
- [ ] 阴影（shadow）参数与设计稿一致
- [ ] 边框（border）粗细/颜色与设计稿一致

## 内容还原

- [ ] 文案与设计稿逐字一致
- [ ] 图标/图片资源已落地本地（禁止临时 URL）
- [ ] 占位内容已替换为真实内容

## 交互还原

- [ ] 点击/悬停状态与设计稿一致
- [ ] 禁用状态与设计稿一致
- [ ] 加载/空状态与设计稿一致

## 验收方式

```bash
# 像素级验收
ruby-figma-bridge diff --design=design.png --render=render.png --json
# 读 mismatch_pct，目标 < 1%

# 图层组织验收
ruby-figma-bridge lint "<url>" --strict=true
# 目标 0 error、0 warn
```
