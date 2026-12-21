# Image Diff Driver Baseline (Stage 0 forensics)

> Date: 2026-12-21 · vips-8.19.0 · chunky_png 1.4.0 · measured with the current
> `PixelDiff` (vips CLI) implementation before any refactor. Machine-readable copy:
> [`spec/fixtures/image_diff_baseline.json`](../../spec/fixtures/image_diff_baseline.json).

## Fixtures (`spec/fixtures/images/`)

| File | Size | Bands | Purpose |
|---|---|---|---|
| `rgb_a.png` / `rgb_b.png` | 100×100 | 3 | RGB pair: 20×20 block with R+60, one pixel with bandmean 1.67 (< threshold), one pixel with bandmean exactly 8.0 (boundary) |
| `gray_a.png` / `gray_b.png` | 100×100 | 1 | Grayscale pair with a +60 block |
| `rgba_a.png` / `rgba_b.png` | 100×100 | 4 | RGBA pair: translucent center (200,100,50,α128) vs opaque, fully transparent corner |
| `edges.png` | 50×50 | 4 | Transparent border + translucent white ring |
| `design_big.png` / `render_small.png` | 1280×800 / 750×1334 | 3 | Size-mismatch pair |

## Baseline metrics (vips driver, threshold=8)

| Run | mismatch_pct | mean | max | samples | resized |
|---|---|---|---|---|---|
| rgb_same | 0.0 | 0.0 | 0.0 | 10000 | false |
| rgb_diff | 4.0 | 0.801 | 20.0 | 10000 | false |
| gray_diff | 4.0 | 2.4 | 60.0 | 10000 | false |
| rgba_alpha | 4.0 | 2.333 | 58.3 | 10000 | false |
| size_mismatch | 87.563 | 28.714 | 57.3 | 1024000 | true |

## Normalization ground truth (measured, not assumed)

1. **Grayscale → sRGB is an exact channel copy, no gamma shift**: gray 100 → (100,100,100); gray 198 → (198,198,198).
2. **RGBA flatten composites onto black as `out = rgb * a / 255`** (8-bit, matches round within ±1):
   (200,100,50,α128) → (100,50,25); (255,255,255,α128) → (128,128,128); α0 → (0,0,0).
3. **Threshold semantics are strict `>`**: a pixel whose bandmean equals the threshold exactly (8.0) is
   NOT counted as mismatched.
4. Metrics are computed on the bandmean of per-channel absolute differences: `(|dr|+|dg|+|db|)/3`.

## ChunkyPngDriver alignment rules (derived)

- 1-band source: copy luminance to R=G=B, α=255 (no gamma).
- 3-band source: use as-is.
- 4-band source: `rgb * a / 255` onto black.
- Mismatch test uses `>`, never `>=`.
- Rounding: `mismatch_pct.round(3)`, `mean.round(3)`, `max.round(1)`.

## Pitfall discovered during forensics

`vips flatten` on an image **without an alpha band corrupts it** (treats the last band as alpha and
drops a band: 3-band RGB → 2-band b-w). `normalize_rgb` must only flatten 4-band inputs and must copy
3-band inputs verbatim — which is exactly what the current implementation does; fixture generation
must follow the same rule.

---

# 中文版

# 图像 diff 驱动基线（Stage 0 取证）

> 日期：2026-12-21 · vips-8.19.0 · chunky_png 1.4.0 · 全部数值为重构前现有 `PixelDiff`（vips CLI）
> 实现的实测结果。机器可读版本：[`spec/fixtures/image_diff_baseline.json`](../../spec/fixtures/image_diff_baseline.json)。

## Fixture 清单（`spec/fixtures/images/`）

| 文件 | 尺寸 | 波段 | 用途 |
|---|---|---|---|
| `rgb_a.png` / `rgb_b.png` | 100×100 | 3 | RGB 对照：20×20 的 R+60 色块、一个 bandmean=1.67（低于阈值）像素、一个 bandmean 恰为 8.0 的边界像素 |
| `gray_a.png` / `gray_b.png` | 100×100 | 1 | 灰度对照，含 +60 色块 |
| `rgba_a.png` / `rgba_b.png` | 100×100 | 4 | RGBA 对照：半透明中心 (200,100,50,α128) vs 不透明、全透明角 |
| `edges.png` | 50×50 | 4 | 全透明边框 + 半透明白环 |
| `design_big.png` / `render_small.png` | 1280×800 / 750×1334 | 3 | 尺寸不一致对照 |

## 基线指标（vips 驱动，threshold=8）

| 运行 | mismatch_pct | mean | max | samples | resized |
|---|---|---|---|---|---|
| rgb_same | 0.0 | 0.0 | 0.0 | 10000 | false |
| rgb_diff | 4.0 | 0.801 | 20.0 | 10000 | false |
| gray_diff | 4.0 | 2.4 | 60.0 | 10000 | false |
| rgba_alpha | 4.0 | 2.333 | 58.3 | 10000 | false |
| size_mismatch | 87.563 | 28.714 | 57.3 | 1024000 | true |

## 归一化实测真值（实测，非规范猜测）

1. **灰度 → sRGB 是精确通道复制，无 gamma 偏移**：灰度 100 → (100,100,100)；灰度 198 → (198,198,198)。
2. **RGBA flatten 按黑底合成 `out = rgb * a / 255`**（8-bit，与四舍五入差 ≤1）：
   (200,100,50,α128) → (100,50,25)；(255,255,255,α128) → (128,128,128)；α0 → (0,0,0)。
3. **阈值语义是严格大于**：bandmean 恰好等于阈值（8.0）的像素不计入不一致。
4. 指标基于逐通道绝对差的 bandmean：`(|dr|+|dg|+|db|)/3`。

## ChunkyPngDriver 对齐规则（由实测推导）

- 1 波段源：亮度复制到 R=G=B，α=255（无 gamma）。
- 3 波段源：原样使用。
- 4 波段源：黑底 `rgb * a / 255`。
- 不一致判定用 `>`，绝不用 `>=`。
- 舍入：`mismatch_pct.round(3)`、`mean.round(3)`、`max.round(1)`。

## 取证过程发现的坑

`vips flatten` 作用在**无 alpha 通道的图上会损坏图像**（把最后一个波段当 alpha 并丢一个波段：
3 波段 RGB → 2 波段 b-w）。`normalize_rgb` 只能对 4 波段输入做 flatten，3 波段必须原样复制——
现有实现正是如此；fixture 生成也必须遵守同一规则。
