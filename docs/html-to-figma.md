# html_to_figma Pre-flight Pipeline & Layout Rules

> Distilled from the 2026-12-21 Star Oasis color-spec session: the Figma **server-side** HTML
> renderer measures text differently from local Chrome (fonts are mapped to Arimo), so first-pass
> imports produced overflowing text, overlapping columns and clipped cells. The pipeline below
> catches those before import; the rules keep them from happening.

## Pipeline

1. **Write self-contained HTML** (inline CSS, no external assets) and submit via the one-time
   `submitUrl` (`curl -X POST -H "Content-Type: text/html" --data-binary @file.html`).
   Each user prompt needs a **fresh promptId (UUID)** — never reuse across prompts; frames land
   on the *current page* named "Document", so confirm which page is current before importing.
2. **Pre-render locally before importing**: render the same HTML to PNG with a local browser
   (e.g. Ruby `ferrum` + system Chrome) and inspect for overflow/overlap/clipping.
   Zero new dependencies if the machine already has Chrome + a Ruby driver.
3. **Import**, then **always re-verify with `get_screenshot`** — server rendering can still differ
   from the local pre-render.
4. Imported frames land on the current page named "Document": reposition/rename via `use_figma`
   (see `heuristics/figma_pitfalls.md`: `page_remove_forbidden`, `load_all_pages_disabled`,
   `cross_page_move`, `call_atomic_rollback`, `html_import_font_mixed`).

## Layout rules (all measured the hard way)

1. **Tables**: `table-layout: fixed` + explicit `<colgroup>` widths summing to the content width.
2. **Wrapping**: `word-break: normal; overflow-wrap: break-word` — natural CJK breaks, English words
   intact. `break-all` shatters tokens like `to/ken`.
3. **Color swatches** (`<span>` blocks): only in dedicated table cells or card columns —
   **never inline within flowing text** (they overlap the text in the Figma renderer).
4. **No emoji inside tables** — they distort column width calculations.
5. **Dense multi-column tables with long text** → switch to a **card-style vertical layout**
   (label column + swatch column + flex text column).
6. **Long text near container edges** may not wrap and gets `overflow: hidden`-clipped by the
   server renderer — insert explicit `<br>` for key text and leave slack.
7. **Generous line height** (`line-height >= 1.6`) — the Arimo-mapped text needs more vertical room
   than Chrome previews suggest.
8. **Mixed CJK + Latin**: English renders ~wider under Arimo — budget roughly 10% extra width
   for Latin runs inside fixed containers.

## After import

- Re-screenshot with `get_screenshot` and compare against the local pre-render.
- Surgical text fixes on imported nodes usually fail (`html_import_font_mixed`) — prefer
  fixing the HTML and re-importing the frame.

---

# 中文版

# html_to_figma 导入预检管线与排版规则

> 蒸馏自 2026-12-21 星绿洲色彩规范会话：Figma **服务端** HTML 渲染器的文字测量与本地 Chrome 不同
> （字体被映射为 Arimo），首轮导入出现文字溢出表格、列间重叠、单元格裁切。以下管线在导入前拦截
> 这类问题，规则让它们根本不发生。

## 管线

1. **写自包含 HTML**（内联 CSS、无外部资源），经一次性 `submitUrl` 提交
   （`curl -X POST -H "Content-Type: text/html" --data-binary @file.html`）。
   每个用户 prompt 需要**全新的 promptId（UUID）**，不可跨 prompt 复用；frame 落在**当前页面**、
   命名为 "Document"，导入前先确认当前页是谁。
2. **导入前本地预渲染**：用本地浏览器（如 Ruby `ferrum` + 系统 Chrome）把同一份 HTML 渲染成 PNG，
   检查溢出/重叠/裁切。机器已有 Chrome + Ruby 驱动时零新依赖。
3. **导入**，然后**必须用 `get_screenshot` 服务端截图复验**——服务端渲染与本地预检仍可能有差异。
4. 导入的 frame 默认落在当前页、命名为 "Document"：用 `use_figma` 移动重命名
   （见 `heuristics/figma_pitfalls.md`：`page_remove_forbidden`、`load_all_pages_disabled`、
   `cross_page_move`、`call_atomic_rollback`、`html_import_font_mixed`）。

## 排版规则（全部实测踩出来的）

1. **表格**：`table-layout: fixed` + `<colgroup>` 显式列宽（合计=内容宽）。
2. **换行**：`word-break: normal; overflow-wrap: break-word`——CJK 自然换行、英文不拆词；
   `break-all` 会把 token 拆成 to/ken。
3. **色块 span**：只放独立单元格或卡片独立列，**禁止混在流动文本中**（Figma 渲染器下会与文字重叠）。
4. **表格内避免 emoji**——干扰列宽计算。
5. **长内容多列表格易挤压** → 改用**卡片式垂直布局**（标签列 + 色块列 + flex 文本列）。
6. **贴近容器边缘的长文本**在服务端渲染器下可能不换行而被 `overflow: hidden` 裁切 →
   关键文本加显式 `<br>` 并留余量。
7. **行高留足**（`line-height >= 1.6`）——映射为 Arimo 后需要的纵向空间比 Chrome 预览更大。
8. **中英混排**：英文在 Arimo 下度量偏宽约 10%——定宽容器里的英文要额外预留宽度。

## 导入之后

- 用 `get_screenshot` 复验，与本地预渲染图对比。
- 对导入节点做外科式改字通常失败（`html_import_font_mixed`）——优先改 HTML 重导整个 frame。
