# CHANGELOG

## v0.16.6 — Robustness patch from the deep-polish report and pitfalls record

Optimized against the deep-polish report and pitfalls record; patch release from v0.16.5:

- **Lint evidence**: R9 now requires explicit `layoutMode=NONE` plus an ordered flow; missing metadata is counted as `layout_mode_unknown`, never treated as NONE. Truncated XML raises a friendly `ArgumentError`.
- **Recipe / JS_KIT**: schema v1/v2 remain accepted; `layoutSizing*` validates `FIXED/HUG/FILL` and maps legacy `AUTO` to `HUG`, while axis sizing remains `FIXED/AUTO`. Explicit-null layout/axis sizing fields are rejected, while an omitted layout-sizing axis compiles to JavaScript `null`. Public entry points normalize symbol keys without mutating input, and dry-run preview follows the real reordered execution. Fixed real auto-layout conversion postconditions, read-only `children` reordering through `insertChild`, repeated wrap variable collisions, resize/sizing ordering, and always-on single kit injection. Added path/text/fill/cover helpers with styled-font loading and flow-aware movement guards. Compiled recipes return deduplicated created/mutated/removed node IDs; removed IDs are filtered from active lists, and `cover_text` tracks both its background and replacement text.
- **Measure**: negative/overflowing bboxes are clipped to the real canvas; fully outside targets retain explicit `skipped[]`, and an all-skipped CLI run exits 1 after emitting JSON. Metadata preserves request order, includes root, and rejects missing IDs/geometry. vips normalizes both images, aligns canvases, uses index-based temporary filenames, pads tiny images before reduction, and counts mask pixels by histogram for older libvips compatibility. Added the missing `measure` short CLI command.
- **Connector limit**: `use_figma` enforces 50,000 UTF-8 characters (not bytes), with write/recipe preflight before connection and no silent truncation.
- **Acceptance integrity**: missing, string, nonfinite, negative, or over-100 diff metrics/thresholds can no longer become `DIFF_PASS` or `pass:true`. BLOCKED runs do not generate drafts or advance session state. String/symbol keys remain supported for valid numeric metrics, and DONE wording now requires visual/fidelity-checklist verification rather than claiming pixel perfection.
- **Validation consistency**: `SchemaValidator` delegates recipe validation to the canonical recipe validator so the two entry points cannot disagree.
- **Verification**: Ruby 4.0.9 RSpec — 509 examples, 0 failures; system Ruby 2.6.10 `run_tests.sh` — 109 runs, 702 assertions, 0 failures. Also exercised the actual CLI, Node syntax/behavior mocks, real vips paths, and an isolated gem installation.

## v0.16.5 — Auto Layout toolchain: bulk measure + recipe ops + lint upgrade

Merged from `feat/v0170-measure` + `feat/v0170-auto-layout-fix` + `feat/v0170-auto-layout-helpers` + `feat/v0170-auto-layout-p2`. Patch-line release despite adding a new script and 5 recipe ops — all are additive, no breaking change to v0.16.4 behavior. Trigger: "评分类色彩" deep-polish report exposed gaps in structural layout ops (Body manual positioning, 3rd-division 1–3px oscillation, Connector-only `counterAxisAlignItems=CENTER` workaround).

- **New script `figma-measure`** (`scripts/figma-measure.rb`, `lib/measure.rb`): one-shot batch bbox pixel-diff quantifier — loads images once, iterates bboxes in memory (chunky_png zero-IO), outputs per-target `mismatch_pct` / `kind` (match/offset/color/text_edge) / center color. Three bbox input modes: inline `targets_json`, `targets_file` (JSON array / one-per-line / `#` comments), or `meta_xml + node_ids + frame_id` (subtracts canvas offset auto). Replaces the 38 repeated Ruby one-liners per alignment task.
- **Recipe `set_auto_layout` compile fix**: adds `primaryAxisAlignItems` / `counterAxisAlignItems` compile mapping — report §8.1 `counterAxisAlignItems=CENTER` no longer needs Connector bypass. Cross-op safety: `reorder_ops_for_safety` moves any `resize` before a following `set_auto_layout` on the same target (Figma `resize()` silently resets sizing modes to FIXED — MCP Rule 12c).
- **JS_KIT 4 new methods** on `FB`: `convertFrameToAutoLayout(frame, opts?)` (std-based direction inference, median-gap itemSpacing, child sort by axis, resize→sizing protected via `configAutoLayout`), `wrapInFrame(children, name, layoutMode?)` (bbox compute, sibling appendChild, `fixChildren` coord correction), `sortChildrenByPosition(frame, axis)` (x/y/center_x/center_y), `reparent(node, newParent, position?)` (first/last/absolute; auto-layout parent defaults to `layoutPositioning=AUTO`).
- **Recipe schema v2 expansion** (+5 ops): `convert_to_auto_layout`, `wrap_in_frame`, `reparent`, `reorder_children`, `set_sizing`. `wrap_in_frame` skips the single-target compile path (uses its own `targets[]` array resolution). `reparent` additionally resolves `new_parent`.
- **LayerLint upgrade**: R9 upgraded `info → warn` (aligned 3+ same-type children without auto layout = explicit MCP Rule 12a violation). Skips already-auto-layout frames — R9b/R9c own those cases. New rules: **R9b** (warn) auto-layout `itemSpacing < 0`; **R9c** (info) auto-layout direct child frame with only 1 child (redundant wrapper, candidate for `reparent`). Node struct gains `raw_attributes` + `layout_mode` / `has_auto_layout?` / `item_spacing` helpers.
- **brief_v2 parse**: extracts `primary_align` / `counter_align` alongside the existing sizing-mode fields from metadata XML.
- **Tests**: 462/463 pass (skill_export HOME `~` expand = sandbox limitation, unrelated).

## v0.16.4 — Budget probe speedup, explicit design re-pull (`run --refresh`)

Merged from `feat/v0170-misc`; shipped as a patch-line release rather than 0.17.0 since both
items are additive refinements of existing commands:

- **`fetch --budget` deep-collapse probe** (`design_format.rb`): exponential batch detection +
  in-batch binary search replaces the linear per-fold scan — full-tree re-renders drop from
  O(fold count) to O(log fold count), output verified byte-identical (3000-node tree: 552 ms → 217 ms);
  probing runs with pruning disabled (`prune:false`) and prunes once before emit, so undo/replay
  of batch probes can't corrupt results
- **`run --refresh=true`** (`figma-run.rb`): re-pulls the design screenshot through MCP before
  diffing (figma-screenshot flow reused in-library). Strictly opt-in — no implicit network wait in
  MCP-less environments; every failure path (no config / no MCP / no inline base64) warns and falls
  back to the existing design image; the missing-design `next_action` now mentions the flag
- **Tests**: +1 `figma_run_spec` example (refresh fallback with unreachable MCP — pipeline intact)

## v0.16.3 — Cross-platform test fix: shell-free bin listing

- **`test/test_scripts.rb`**: `test_bin_lists_all_commands` ran the CLI through backticks with
  `2>/dev/null`; on Windows Ruby's backticks fall through to cmd.exe, which parses `/dev/null`
  as a Windows path and fails with "The system cannot find the path specified." — a stable
  failure reported from a real Git Bash environment (`bin/ruby-figma list` itself was fine).
  Now uses `Open3.capture3` with array args: no shell at all, spaces in the project path
  handled natively, stderr captured and dropped
- No runtime code changed; the bump only ships the test fix in the gem

## v0.16.2 — Review polish: offset+color attribution, --json quiet mode, platform install hints, store copy

Five findings from hands-on review of v0.16.x:

- **offset+color combined attribution** (`diff_classify.rb`): a block that both shifted and changed
  color previously degraded to `unknown` (color-sensitive shift matching can't explain a move when
  every overlapped pixel differs in hue). New second probe aligns by **luminance only**
  (`lum_shift_score`, |ΔY| > 16), then compares mean colors in the shifted overlap →
  `kind: "offset+color"` with `details {dx, dy, from, to, dist}` and `move+set_fill` recipe;
  `figma-run` drafts emit both ops for such regions (validated against Recipe schema)
- **`diff --json` quiet mode**: human summary lines (heatmap/top-regions/AA/resize) are suppressed
  under `--json` — stdout was already pure JSON (summaries went to stderr), now JSON mode is fully
  silent except genuine warnings (vips fallback, session update failures)
- **Platform-aware libvips hints**: `PixelDiff.install_hint` (darwin→brew, linux→apt/dnf/pacman)
  replaces the hardcoded `brew install vips` in doctor's vips/vipsheader rows and the chunky_png
  driver error — consistent with the selector's multi-platform hint
- **README**: `--user-install` note — add `~/.gem/ruby/<ver>/bin` to PATH (both languages)
- **gemspec store copy**: summary/description rewritten as short sentences for the RubyGems page
- **Tests**: 461 RSpec examples (+2: offset+color classify fixture, --json quiet E2E; run draft
  offset+color dual-op case)

## v0.16.1 — Session robustness: atomic writes, index flock, structured resolution provenance

Two edge cases raised in the v0.16.0 review, fixed rather than documented:

- **Atomic writes**: `session.json`, `index.json` and migrate targets now go through
  `SessionState.atomic_write` (same-directory tmp + rename) — a crash or concurrent writer can no
  longer leave half-written JSON (corruption-rebuild stays as the last resort)
- **Index locking**: `index_upsert!`/`index_remove!` run their read-modify-write under
  `flock` on `sessions/.index.lock` — no more lost updates or `default` flapping between
  concurrent processes; filesystems without lock support degrade gracefully to unlocked
- **Resolution provenance** (weak models don't read stderr): new
  `SessionState.resolve_info` returns `{path, resolved_by ∈ explicit/url/node/sole/default/newest/
  legacy/none, candidates: [...]}`; `resolve` delegates unchanged. `state --json` and `run` output
  now carry `session_resolution`; when the hit is non-exact (default/newest/legacy with ≥2
  candidates), `run`'s `next_action` is prefixed with a warning and `--distill` embeds it in the
  status line — the structured output itself says "I was not precisely matched", so the model can
  stop or ask instead of silently writing progress into the wrong frame
- **Tests**: 459 RSpec examples (+7 session_robustness: tmp-free atomic writes, flock smoke,
  every resolved_by level, distill warning); legacy specs untouched

## v0.16.0 — Multi-node sessions: per-frame state with a top-level index

Real design work iterates several frames in one file; the single `session.json` forced
`--init/--reset` juggling that weak models misuse (progress recorded against the wrong frame).
Sessions now live at `.ruby-figma-bridge/sessions/<file_key>__<node>.json` behind an
`index.json`, with zero behavior change for legacy single-session workflows.

- **`SessionState.resolve(explicit:, url:, node:, base_dir:, quiet:)`** — seven-level priority:
  explicit path → URL (file_key+node_id exact index hit) → `--node` (1-2 ≡ 1:2, narrowed by
  unique/default file_key) → sole session → default (fallback: newest updated_at, with a stderr
  candidate list) → legacy `session.json` (warn suggesting `state --migrate`) → nil
- **Index maintenance**: `save` auto-upserts (phase/goal/updated_at; first entry becomes default,
  stale default rolls forward); corrupt `index.json` is backed up and rebuilt by scanning
  `sessions/*.json`; `--reset` removes the entry
- **`state` upgrades**: `--all` (table or JSON array, marks default/current), `--node` selection,
  `--migrate` (legacy file → sessions/ layout, idempotent, archives `.migrated-<ts>`),
  `--legacy=true` keeps the old single-file behavior; `--json` gains `node_id`/`file_key`
- **Hooks re-routed**: `run`/`diff`/`brief`/`version` resolve via the index (run accepts `--url`);
  `brief` refuses to write progress into a mismatched node's session (opens the right one instead);
  `run` round dirs become `rounds/<node-safe>/round-<n>/` under the new layout (legacy unchanged)
- **Tests**: 452 RSpec examples (+34: session_index 24, state +8, run +2); legacy session specs
  byte-identical; E2E smoke: two nodes indexed, `--all` table, `--node=5-6` routes correctly

## v0.15.1 — Recipe closed loop: run drafts dry-run directly (remove_node + flag_manual)

- **Recipe ops extended** (`remove_node`, `flag_manual`): the v0.15.0 run pipeline produced drafts
  that failed schema validation for extra/missing regions, forcing weak models to hand-write
  Plugin API JS — the loop's only real break point. Now every draft op validates and dry-runs
- **remove_node**: validator (target required, reason optional) + JS generator with a PAGE guard
  (`page.remove()` forbidden — field-measured pitfall, heuristics/figma_pitfalls.md)
- **flag_manual replaces add_node**: pixels can prove "design has it, render doesn't" but cannot
  infer what node to create; the op validates and shows in previews but compiles to a NOTE comment
  pointing at the `figma-write` code channel — honest boundary instead of garbage ops. `dry_run`
  reports `manual_flags` count and adjusts `next_action`
- **run mapping updated**: extra→remove_node, missing→flag_manual (with reason + bbox);
  draft notes rewritten; `Recipe.validate_schema(draft)` is asserted empty in specs
- **figma-version session hook**: successful `save_file_version` auto-appends to `versions_saved`
  + records a round when a session exists (zero side effects otherwise, failures only warn)
- **run distill fix**: BLOCKED early returns now carry goal/phase from the session, so
  `--distill=true` no longer degrades to "-"
- **Tests**: 418 RSpec examples (+14: recipe_ops 8 new suite — Recipe previously untested — plus
  updated run/classify expectations); minitest all green

## v0.15.0 — Orchestration scaffolding: session state file, one-shot round pipeline, context budget

Product-driven release targeting the second weakness of domestic models (after vision): **context
orchestration** — forgetting goals/progress, blowing the context window, skipping steps. The tool
now remembers and sequences, so the model only decides. Patterns borrowed: GitHub Spec Kit
(persistent artifact files), LangGraph (checkpointed phase machine), OpenHands condenser
(rule-based journal folding, no LLM), Aider repo-map (rank-then-fit token budget), Anthropic
structured note-taking / sub-agent distillation.

- **Session state file** (new `session_state.rb`, default `.ruby-figma-bridge/session.json`,
  `--session=PATH`): goal/phase/rounds/open_regions/last_diff/journal_memory with a six-phase
  machine `brief → implement → diff → fix → verify → archive`; every mutator auto-saves; corrupt
  files are backed up to `.corrupt-<ts>` and surface as BLOCKED guidance, never silently cleared
- **`state` command**: one call restores "where am I, what's next" — `next_action` maps each phase
  to the exact command string; `--init/--phase/--reset`; `--distill=true` prints three lines
  (goal / status / next step) as the sub-agent-style return for weak models
- **`run` command** (one-shot round pipeline): session check → `PixelDiff.compare(regions: true)`
  → attribution → **recipe draft file** (`offset→move+dx/dy`, `color→set_fill+hex`; missing/extra
  ops are placeholders with explicit notes since they are not in `Recipe::SUPPORTED_OPS` yet;
  targets stay `TODO:bbox(…)` — naming is addressing, the model must fill) → auto phase advance
  (pass→verify, fail→fix); writes never bypass the `--confirm` gate; exit codes follow convention
- **Journal compaction**: rounds beyond 20 fold into `journal_memory` (progress lines like
  "round 3: diff mismatch 2.1% pass", todos deduped from open_regions) — pure Ruby rules, no LLM
- **Context budget** (`DesignFormat.convert(budget:)`, `fetch --budget=N`): importance weights
  (TEXT +60 / media +25 / area / on-screen / style payload / keyword / −10 per depth) then
  three-stage degradation (collapse off-screen → collapse deepest-worst → skeleton) with a full
  `folded` id list for reverse fetch; consecutive placeholder runs merge so folding cannot eat
  the budget it saves (measured 30 off-screen nodes: 446 → 88 tokens at budget 120); no-budget
  output stays byte-identical
- **Hooks**: `figma-diff` auto-updates an existing session (silent warn on failure, exit codes
  unchanged); `figma-brief` records + advances to implement when `--session=true`
- **Tests**: 404 RSpec examples (+61: session_state 16, figma_state 15, figma_run 11, budget 25);
  E2E smoke: init → run(pass) → phase=verify → distill three lines

## v0.14.0 — Region-aware diff: pixels become text for weak-vision models

Product-driven release: the toolkit exists to compensate for weaker model capabilities (especially
visual understanding), so the diff engine now perceives **where** things differ and **what kind**
of difference it is — outputting ready-to-act text instead of a heatmap to eyeball. This also
activates the previously dead `diff_result[:regions]` branch in `DiffAttribution.analyze`
(no driver ever produced regions before).

- **Connected-component segmentation** (new `diff_regions.rb`): the chunky_png driver records a
  0-255 intensity mismatch mask inside its existing per-pixel loop (zero extra passes, both
  bandmean and perceptual paths); regions are clustered 8-connected, fragmented boxes merged
  (`merge_gap`), noise filtered (`min_pixels`), ranked by pixels × mean intensity
- **Region classification** (new `diff_classify.rb`): every region is classified with quantified
  details — `missing`/`extra` (background-vs-content luminance stats), `offset` (two-phase
  ±12px shift search with context padding; reports exact `dx/dy`), `color` (structure-correlated
  but RGB-shifted; reports `#RRGGBB → #RRGGBB` mean colors), `text_edge` (thin-structure
  distribution → font/weight/line-height/AH heuristics), `unknown` fallback. Offset is checked
  before missing/extra because a shifted block splits into two edge bands
- **Plumbing**: `Result` gains `regions` (additive; vips driver stays nil — no pixel mask);
  `figma-diff --json` emits real `top_regions` with `kind/likely_cause/suggested_recipe/details`;
  stderr prints a one-line human summary ("#1 offset 右移6px …"); `--regions=false` disables,
  `--crops=DIR` saves per-region design/render/diff crops and points `region.crop` at them;
  batch mode keeps `regions: false` (reports don't consume regions; saves pure-Ruby time);
  the fake `diff-crops/rN.png` placeholder is gone (nil unless crops are written)
- **Performance**: 1.92M-px pair with 5 regions — compare 1.25s → 1.75s with regions (clustering +
  classification ≈ 0.2s); shift search uses stride-4 coarse screening + ≤8 precise candidates
  after a periodic-texture pitfall ruled out coarse grids
- **Tests**: 343 RSpec examples (+29: diff_regions 10, diff_classify 19 incl. driver/CLI E2E);
  bandmean/vips baseline specs unchanged

## v0.13.0 — Node-ecosystem borrowing: REST direct read, perceptual/batch diff, token-lean formats, proxy

Research-driven release: compared against mature Node tools (Framelink/figma-developer-mcp,
pixelmatch, reg-cli, FigmaToCode, cursor-talk-to-figma-mcp, style-dictionary) and adopted their
best ideas in Ruby. Full findings: `docs/node-ecosystem-borrowing.md`.

- **REST direct-read channel** (borrowed from Framelink): new `lib/ruby_figma_bridge/rest_client.rb`
  + `fetch` command — a `figd_*` PAT against `api.figma.com` (X-Figma-Token) needs no OAuth, no desktop
  app and consumes **zero MCP quota** (fills the biggest field-measured pain: remote MCP is OAuth-only,
  Starter ≈ 20 calls/month). Endpoints: nodes/meta/styles/components/variables/images; 429 honors
  `Retry-After` with exponential backoff; `--download=true` saves rendered images with a directory sandbox;
  token resolution: explicit > `FIGMA_API_KEY` env > `[figma] api_key_env` > `[figma] api_key`
- **Perceptual diff** (borrowed from pixelmatch, MIT port): `--metric=perceptual` on the chunky_png driver —
  YIQ color delta with `maxDelta = 35215·threshold²`, anti-aliased pixel detection ignored by default
  (`--include_aa=true` to count them), reported as `aa_pixels_ignored`; `--diff_style=annotated` renders
  pixelmatch-style marks (red = diff, yellow = dark-on-light / AA, 0.1-alpha gray for unchanged,
  `--diff_mask=true` for a transparent-background mask). bandmean path and vips baseline untouched
- **Batch diff + reports** (borrowed from reg-cli): new `batch_diff.rb`; `--actual=DIR --expected=DIR
  --diff_dir=DIR` pairs PNGs by filename, classifies passed/failed/added/deleted, image-level thresholds
  `--threshold_rate` / `--threshold_pixel`, `--update_baseline=true` accepts new baselines,
  `--report=report.html` (self-contained, side-by-side thumbnails + badges) and `--json_report`;
  exit code 2 when anything fails (CI gate)
- **Token-lean design output** (borrowed from Framelink `--format=tree` + @tmegit CSS-aligned keys):
  new `design_format.rb`; `fetch --output_format=yaml|tree` — Figma props renamed to CSS habits
  (`layoutMode→flexDirection`, `itemSpacing→gap`…), repeated style objects deduplicated into a
  `globalVars` table, tree format encodes `id|name|type` positionally
- **Assets to disk** (borrowed from Framelink `download_figma_images`): `Util.download_file`
  (redirect-following, dir sandbox, content-type extension) + `figma-assets --download=true --out_dir=DIR`
  instead of only emitting curl commands
- **Responsive frame convention** (borrowed from FigmaToCode): `brief --responsive=true` groups frames
  named `"<base> @ <width>"` (`Catalog @ 360 / @768px / @ 1200`) into `responsive_variants`
  (smallest = fallback); off by default to avoid an extra `get_metadata` call
- **Proxy support** (borrowed from Framelink): `[mcp_servers.figma] proxy = "env" | "none" | "<url>"`;
  default `env` respects HTTP_PROXY/HTTPS_PROXY/NO_PROXY (exact/suffix/`*` matching); RestClient same;
  explicit proxy may carry user:pass
- **Tests**: 308 RSpec examples (new: rest_client 34, figma_fetch 23, perceptual_diff 15, batch_diff 9,
  design_format 7, util 4, responsive_variants 3, mcp_client proxy 8), minitest all green; bandmean/vips
  baseline specs unchanged

## v0.12.7 — Configurable MCP auth header; figd_* PATs auto-routed to X-Figma-Token

- **Bug**: `McpClient#post` hardcoded `Authorization: Bearer`, so Figma personal access tokens
  (`figd_*`) could not authenticate on endpoints that require the `X-Figma-Token` header
  (Figma REST API, local Dev Mode MCP — the remote MCP accepts OAuth access tokens only; see the
  field-evidence correction below)
- **New config key**: `[mcp_servers.figma] auth_header = "auto" | "bearer" | "x-figma-token" | "none"`.
  Default `auto`: tokens with the `figd_` prefix go to `X-Figma-Token`, everything else to `Authorization: Bearer`
  (so existing OAuth setups are unaffected and PATs work with zero config); explicit values are honored strictly;
  unknown values raise a clear McpError
- **Docs**: README server modes (both languages), troubleshooting gains a 401-with-`figd_*` entry;
  `config/mcp.example.toml` documents the new key; connection-failure hint mentions the PAT path
- **Connection strategy documented** (README + troubleshooting, both languages): ① reuse an existing
  remote **OAuth access token** from Claude Code / Codex (`codex mcp login figma`) — not a PAT;
  ② local desktop MCP as zero-token fallback (reuses desktop login); ③ `figd_*` PATs for the REST API only
- **Doctor**: new `auth token` check — reports whether the configured token env var is set and which
  auth header `auto` would actually use
- **Correction from field evidence (2026-12-21 Star Oasis session)**: remote `mcp.figma.com/mcp` accepts
  **OAuth only** — `figd_*` PATs return 401 even via `X-Figma-Token` (`WWW-Authenticate` demands OAuth).
  README/troubleshooting/example-config/mcp_client comments updated accordingly; PAT remains valid for the
  Figma REST API (`GET /v1/me` sanity check) and PAT-accepting endpoints; token hygiene documented
  (`chmod 600` file + `$(cat)` injection)
- **New doc `docs/html-to-figma.md`** (bilingual): local pre-render pipeline (ferrum + Chrome),
  six field-measured layout rules (fixed tables + colgroup, CJK-safe wrapping, swatch placement,
  no emoji in tables, card layout for dense tables, explicit `<br>` near edges), server re-verification
- **Five new `use_figma` pitfalls** in `heuristics/figma_pitfalls.md` (bilingual): `page.remove()` forbidden,
  `loadAllPagesAsync` unavailable, cross-page reference handling, whole-call atomic rollback,
  Arimo/`figma.mixed` fonts on imported text
- **Doctor double-handshake fix** (from the 2026-12-21 local-MCP session): `doctor --ping` re-called
  `connect!` after `RubyFigmaBridge.connect` had already handshaked, which the single-session local
  Dev Mode server rejects with `HTTP 400 Server already initialized`; the ping check is now adaptive —
  it lists tools and only calls `whoami` when present (the local server has none), otherwise reporting
  server name/version/tool count
- **Local vs remote toolsets documented** (README + troubleshooting, both languages): the local Dev Mode
  MCP exposes ~10 read-oriented tools and accepts `figd_*` PATs via `X-Figma-Token` (verified, no remote
  quota burn); the remote endpoint has the full 60-tool write set but accepts OAuth only — they are
  complementary, not a priority order; plus single-session guidance (let the CLI handshake first,
  `lsof -iTCP:3845` liveness check) and three more html_to_figma rules (fresh promptId per prompt,
  `line-height >= 1.6`, ~10% extra width for Latin under Arimo)
- **Tests**: 4 new minitest + 6 new RSpec cases covering auto detection, all explicit styles,
  strict-bearer with figd_ tokens and invalid values

## v0.12.6 — Fix the user-level config path (leftover from the v0.12.0 rename)

- **Bug**: `Config.find` still read `~/.config/figma-bridge/mcp.toml` while every comment, error message,
  doctor label and doc said `~/.config/ruby-figma-bridge/mcp.toml` (the rename missed this one line)
- **Fix**: user-level lookup now prefers `~/.config/ruby-figma-bridge/mcp.toml` (`:user`) and falls back to
  the legacy `~/.config/figma-bridge/mcp.toml` (`:legacy_user`), mirroring the existing legacy-project pattern;
  lookup order is now 7 levels (spec updated)
- **Docs**: README quickstart (both languages) and troubleshooting `cp` targets corrected to the new path

## v0.12.5 — Thorough English sections in bilingual docs

- **Docs**: eliminated leftover Chinese in the English sections of all bilingual documents —
  code-block comments (bash, directory trees, TOML) are now translated; only legitimate literals remain
  (real file paths, Figma layer/page names, command argument examples, lint keyword tables, error-message strings),
  each annotated in English on first occurrence in prose
- **SKILL.md**: YAML front matter still byte-for-byte unchanged; Chinese section after `# 中文版` verified byte-identical

## v0.12.4 — chunky_png image diff driver with automatic vips fallback

- **Dual-driver architecture**: added `lib/ruby_figma_bridge/image_diff/` (driver interface / selector /
  vips_driver / chunky_png_driver); `pixel_diff.rb` becomes a compatibility facade, old signatures and fields unchanged
- **Driver selection**: `--driver=auto|vips|chunky_png` (default auto) plus the `RUBY_FIGMA_BRIDGE_IMAGE_DIFF_DRIVER` env
  override; auto prefers vips and falls back to chunky_png when missing (stderr warns once);
  an explicit `--driver=vips` without vips exits 1 with install hints instead of silently downgrading
- **chunky_png driver**: pure Ruby, zero external binaries; normalization aligned with the vips baseline measured in Stage 0
  (grayscale exact copy without gamma, RGBA black-background `rgb*a/255`); mismatch uses strict `> threshold`;
  size alignment via bilinear with `resize.method` recorded; `--max-pixels` guard (default 4,000,000)
- **New fields (additive)**: `diff --json` gains `driver` / `fallback_used` / `effective_samples` / `resize`;
  `doctor --json` gains the `image_diff` block; installing the gem alone now makes doctor and basic diff work without vips
- **Dependency**: `chunky_png >= 1.4, < 2.0` joins the gem runtime dependencies (lazily required; the vips path never loads it)
- **Tests**: Stage 0 fixture forensics (`spec/fixtures/images/` + baseline JSON + `docs/reports/2026-12-21-image-diff-baseline.md`);
  new selector / chunky_png / vips driver specs; same-size metrics match the vips baseline within tolerance

## v0.12.3 — Bilingual documentation (English first, Chinese second)

- **Docs**: all 15 Markdown documents now carry full English translations; each file is structured as
  English version → `---` → `# 中文版` (Chinese-version section marker) → original Chinese (kept byte-for-byte)
- **SKILL.md**: YAML front matter left byte-for-byte unchanged
- **release.yml**: fixed the release-notes extraction regex (headers use `## v?X.Y.Z`), so GitHub Release
  bodies now include the matching CHANGELOG section instead of falling back to "See CHANGELOG.md."

## v0.12.2 — SKILL front matter fixes and README improvements

- **SKILL.md**: Fixed YAML front matter parsing errors (description folded onto a single line, `requires` values quoted);
  previously the GitHub page reported `could not find expected ':'` and Agent loading of the Skill would fail
- **README**: Added Gem Version / CI / License badges at the top; removed local absolute paths; gem has been published, installation instructions updated
- **CHANGELOG**: Cleaned local absolute paths out of historical entries
- **release.yml**: Added an idempotency guard "skip push if the version is already published"; when the GitHub Release already exists, edit it instead

## v0.12.1 — License changed to BSD-3-Clause, release process aligned with powertom conventions

### Changes
- **LICENSE**: MIT → BSD-3-Clause
- **gemspec**: license field updated, metadata aligned with powertom style
- **Rakefile**: Introduced `bundler/gem_tasks` (provides `rake release`)
- **release.yml**: OIDC trusted publishing + Sigstore attestation + automatic GitHub Release creation
- **Repo cleanup**: Removed local configuration and internal development docs; cleaned references to internal session tooling from README / CHANGELOG / docs
- **Test fixes**: Config-related tests fall back to `config/mcp.example.toml`; example config completes the `skills` mapping; fixed syntax error in `scripts/figma-gen-icon.rb`

## v0.12.0 — Project renamed: figma-bridge → ruby-figma-bridge

> Comprehensive rename (user-confirmed): gem name, CLI command, module name, directory names, environment variables, and config directories all replaced.

### Change list
- **Gem name**: `figma-bridge` → `ruby-figma-bridge`
- **CLI command**: `figma-bridge` → `ruby-figma-bridge` (`bin/figma-bridge` → `bin/ruby-figma-bridge`)
- **Compatibility shim**: `bin/figma` → `bin/ruby-figma`
- **Module name**: `FigmaBridge` → `RubyFigmaBridge`
- **Directory names**: `lib/figma_bridge/` → `lib/ruby_figma_bridge/`, `lib/figma_bridge.rb` → `lib/ruby_figma_bridge.rb`
- **Gemspec**: `figma-bridge.gemspec` → `ruby-figma-bridge.gemspec`
- **Skills directory**: `skills/figma-bridge/` → `skills/ruby-figma-bridge/`
- **Environment variables**: `FIGMA_BRIDGE_CLI` → `RUBY_FIGMA_BRIDGE_CLI`, `FIGMA_BRIDGE_CONFIG` → `RUBY_FIGMA_BRIDGE_CONFIG`
- **Config directories**: `.figma-bridge/` → `.ruby-figma-bridge/`, `~/.config/figma-bridge/` → `~/.config/ruby-figma-bridge/`
- **client_info.name**: changed from `figma-bridge` to `ruby-figma-bridge` in config files

### Unchanged (to avoid collateral damage)
- Script file names (`figma-doctor.rb`, `figma-brief.rb`, etc.) unchanged
- Figma-related environment variables such as `FIGMA_OAUTH_TOKEN`, `FIGMA_MCP_URL` unchanged
- URLs such as `figma.com`, `mcp.figma.com` unchanged
- Figma MCP tool names such as `use_figma`, `get_figjam` unchanged

### Notes
- The project root directory name must be renamed manually (the session working directory cannot rename itself)
- `client_info.name` in existing config files can be updated manually; it does not affect functionality
- The old `FIGMA_BRIDGE_CONFIG` environment variable must be changed to `RUBY_FIGMA_BRIDGE_CONFIG`

## v0.11.0 — Aligned with Figma official best practices (layer / auto-layout / Frame management research-driven optimizations)

> Research sources: Figma official Plugin API docs, figma/mcp-server-guide (figma-use SKILL.md + gotchas.md + plugin-api-patterns.md), OpenAI plugins figma skill, "Structure your Figma file for better code" official developer docs.

### JS_KIT additions (aligned with official plugin-api-patterns)
- **`createAutoLayout(direction, name)`**: officially recommended way to create layout containers (replaces createFrame)
- **`configAutoLayout(frame, opts)`**: safely configure auto-layout properties, with the correct "resize first, then set sizing modes" order built in
- **`absPos(node, x, y)`**: absolute positioning inside auto-layout (layoutPositioning: "ABSOLUTE")
- **`setSizing(node, horizontal, vertical)`**: safely set FILL/HUG (checks whether the parent node is auto-layout)
- **`collectIds(created, mutated)`**: returns affected node IDs (official pattern: no state persistence between calls)
- **`isType/isFrame/hasLayout`**: node type checks (official gotcha: check type before accessing properties)
- **`switchPage(pageName)`**: safe page switching (official: switch pages only once per call)
- **`placeAt(node, x, y)`**: handles the default (0,0) stacking problem of create*()

### Recipe compiler: new auto-layout ops
- **`set_auto_layout`**: direction/item_spacing/padding/primary_sizing/counter_sizing
- **`set_padding`**: top/right/bottom/left
- **`set_item_spacing`**: spacing
- **Fix**: compiled output uses `console.warn + throw` instead of `figma.notify` (official: figma.notify does not exist in the MCP context)
- **Schema update**: recipe-v1.json adds 3 new ops and their supporting fields

### Layer Lint: new R9/R10 rules
- **R9 (auto-layout suggestion, info)**: when a frame has 3+ same-type children aligned in order, suggest using auto layout (official best practice)
- **R10 (group vs frame, info)**: when a group's name implies a container role (card/container/list, etc.) and it has 2+ children, suggest converting to a frame

### Heuristics: new official pitfalls (9 items)
- `resize_before_sizing_modes`: resizing silently resets sizing modes to FIXED
- `create_at_origin_stacking`: create*() places nodes at (0,0) by default
- `page_switch_once_per_call`: switch pages at most once per use_figma call
- `fill_hug_requires_auto_layout_parent`: FILL/HUG requires the parent node to be auto-layout
- `append_before_sizing`: appendChild first, then set FILL/HUG
- `notify_not_in_mcp`: figma.notify does not exist in the MCP context
- `node_type_check`: check the node type before accessing properties
- `return_node_ids`: must return the affected node IDs
- `layout_positioning_absolute`: absolute positioning inside auto-layout requires layoutPositioning
- `stretch_requires_fixed_axis`: STRETCH requires the corresponding axis to be FIXED

### Brief v2 enhancements
- Extract auto-layout information (layoutMode/itemSpacing/padding/sizing modes) from metadata XML attributes

### Tests
- RSpec: **183 examples all green** (10 spec files, new v011_optimizations_spec.rb with 24 examples)
- minitest: **103 runs all green**

## v0.10.0 — Phases 7-12 + Part Three + Part Four + Appendix (all remaining phases completed)

### Phase 10: state-machine JSON (foundation)
- **New `lib/figma_bridge/status.rb`**: unified output `{status, code, message, next_action, evidence}`
  - Four status states: DONE / NEEDS_FIX / NEEDS_CONFIRM / BLOCKED
- **New `lib/figma_bridge/error_codes.rb`**: error-code registry (append-only, never delete), with default_next_action
- **New `docs/error-codes.md`**: error-code documentation

### Phase 7: brief v2 (compressed output)
- **New `lib/figma_bridge/brief_v2.rb`**: layout skeleton + tokens mapping + to-do list + acceptance points

### Phase 8: diff attribution
- **New `lib/figma_bridge/diff_attribution.rb`**: top_regions + kind + likely_cause + suggested_recipe
  - Built-in 7 attribution rule categories (offset/size/color/text/radius/shadow/z-order)

### Phase 9 + Part Three + Appendix: recipe compiler + Schema governance + TOML support
- **New `lib/figma_bridge/recipe.rb`**: declarative recipe compiler
  - Supported ops: set_text/set_fill/move/resize/cover_text/clear_text/clear_fill
  - Schema validation (shape layer, errors located down to field paths like `/ops/0/hex`)
  - Compiles to JS_KIT-executable JS
  - dry_run preview (does not write to Figma)
  - Dispatch by extension `.json`/`.toml` (no content sniffing)
  - TOML deep stringify of keys (toml-rb symbol keys converted to strings)
- **New `lib/figma_bridge/schema_validator.rb`**: JSON Schema validator (prefers json_schemer, built-in simplified validation as fallback)
- **New `schemas/`**: recipe-v1.json (additionalProperties: false), status-v1.json, run-v1.json
- **`scripts/figma-write.rb` updated**: supports `--recipe=FILE`, `--dry_run=true`, `--json`
  - Four-layer pipeline: shape → semantic → compile → dry_run
  - dry_run does not write to Figma by default; writing requires --confirm=true

### Phase 11: heuristics knowledge base
- **New `heuristics/`**: layout.yml, diff_attribution.yml, typography.yml, figma_pitfalls.md
- **New `heuristics/recipes/`**: JSON/TOML examples + CASES.md (3 few-shot cases)

### Phase 12: Skill recipe-ization
- **SKILL.md v2**: state-machine routing table + recipe mode + four explicit prohibitions (CI-checkable)

### Part Four: real-world evaluation framework
- **New `datasets/`**: README (dataset tiering / version freezing / anonymization requirements) + EXPERIMENT_SOP.md (experiment red lines)
- **New `schemas/run-v1.json`**: run-log schema (includes dataset_version, snapshot_hash, failure_layer)
- **`.gitignore`**: datasets/private/ and datasets/holdout/ not committed to the repo

### Tests
- RSpec: **159 examples all green** (9 spec files, new status_machine_spec.rb with 48 examples)
- minitest: **103 runs all green**
- gemspec updated: packaging includes `schemas/*.json` and `heuristics/**/*`

## v0.9.0 — Phases 4/5/6: Gemspec + Skill-ization + CI (Gem-ification completed)

### Phase 4: Gemspec + local build verification
- **New `ruby-figma-bridge.gemspec`**: includes `bin/`, `lib/`, `scripts/`, `config/mcp.example.toml`, `skills/`, README/CHANGELOG/LICENSE
- **New `Rakefile`**: test/spec/build/install tasks
- **New `LICENSE`** (MIT)
- **New `Gemfile`**
- **Verified**: `gem build` succeeds; after `gem install --local`, `ruby-figma-bridge --version` / `list` work normally
- **`required_ruby_version >= 2.6`** (code verified compatible on both 2.6.10 and 4.0.9)

### Phase 5: Skill files + skill export
- **New `skills/ruby-figma-bridge/SKILL.md`**: When to use / When NOT / Prerequisites / Workflow / Command index / Iron rules (nine) / References / version alignment
- **New `skills/ruby-figma-bridge/references/`** with four documents: sop.md, fidelity-checklist.md, layer-organization.md, troubleshooting.md
- **New `lib/figma_bridge/skill_export.rb`**: export logic (refuses when files already exist without --force, never writes tokens, outputs file manifest)
- **CLI gains `skill export` subcommand**: `ruby-figma-bridge skill export --to=PATH [--force]` (intercepted at the CLI layer, not routed through script dispatch)
- **New `spec/skill_export_spec.rb`** (6 examples)

### Phase 6: CI + release + docs
- **New `.github/workflows/ci.yml`**: Ruby 3.1/3.2/3.3 matrix tests + gem build verification + syntax check + token leak scan
- **New `.github/workflows/release.yml`**: tag push triggers RubyGems publishing
- **README additions**: installation instructions (RubyGems/source/no-install), quick start, Skill installation

### Tests
- RSpec: **111 examples all green** (8 spec files)
- minitest: **103 runs all green** (10 test files)

## v0.8.2 — Phase 3: RSpec test suite (spec/)
- **New `spec/` directory**: 7 RSpec spec files, **105 examples all green**
  - `spec_helper.rb` + `.rspec` configuration
  - `args_spec.rb` (8 examples): argument parsing, JSON coerce, bare flags
  - `figma_url_spec.rb` (14 examples): design/branch/make/board/slides URL parsing
  - `layer_lint_spec.rb` (30 examples): R1-R8 rules, strict mode, English naming, extract_xml fallback
  - `session_diff_spec.rb` (11 examples): adds/deletes/changes / rebuild pairing / float tolerance / protocol blocks
  - `mcp_client_spec.rb` (11 examples): mock server end-to-end, HTTP 401/500/bad JSON, protocol version env
  - `pixel_diff_spec.rb` (7 examples): vips pixel diff (skipped when vips is unavailable)
  - `config_spec.rb` (24 examples): TOML loading, six-level lookup priority, cfg_get compatibility
- **New `run_specs.sh`**: runs RSpec via rbenv Ruby 4.0.9 (system Ruby 2.6.10 has no RSpec)
- **New `Gemfile`**: preparation for the Phase 4 gemspec
- **Compatibility verified**: all existing minitest tests are also all green under Ruby 4.0.9; the codebase is compatible with both versions
- **Kept the `test/` minitest suite** (103 runs): dual test frameworks in parallel, minitest runs on 2.6.10, RSpec runs on 4.0.9

## v0.8.1 — Phase 2: multi-level config lookup + doctor --json
- **New `lib/figma_bridge/config.rb`**: multi-level configuration lookup (§4.3 contract)
  - Lookup order: `--config=PATH` → `ENV["RUBY_FIGMA_BRIDGE_CONFIG"]` → `./.ruby-figma-bridge/mcp.toml` (project-level, searched upward from cwd) → `~/.config/figma-bridge/mcp.toml` (user-level) → `<project>/config/mcp.toml` (legacy compatibility) → gem-bundled `config/mcp.example.toml` (hint only)
  - `Config.find` returns `[path, source_symbol]`; `Config.load_with_source` returns `[cfg, path, source]`
  - When nothing is found, prints a friendly error message containing the full lookup order
- **New `config/mcp.example.toml`**: gem-bundled example config (contains no real tokens)
- **`figma.rb` wired to the new lookup**: `load_config` with no arguments uses the multi-level lookup; `connect` prints a warning when the example config is hit; `CONFIG_TOML/CONFIG_JSON` constants kept for backward compatibility
- **`figma-doctor.rb` rewritten** (§4.4 contract):
  - `--json` outputs a stable structure `{ok, checks:[{name,status,detail,hint}]}`
  - Three status states: `pass` / `warn` (missing optional dependency gives a hint without failing) / `fail` (critical problem exits 1)
  - New checks: rexml, node, playwright (missing → warn + fix-command hint)
  - Prints the path and source (which level was hit) of the effective config file
  - `--ping=true` adds a planKey check
- **`args.rb` behavior change**: bare `--flag` (no `=value`) now parses as `true` (previously `nil`), supporting natural boolean switches such as `--json` and `--ping`; `--key=value` behavior unchanged
- **Tests**: new `test_config_lookup.rb` (20 runs, covering six-level lookup priority / loading / error messages); `test_args.rb` adds bare-flag cases; full suite **103 runs all green** (10 test files)

## v0.8.0 — Phase 1: directory restructure + CLI subcommand dispatch (first step of Gem-ification)
- **Directory restructure**: `lib/*.rb` → `lib/figma_bridge/*.rb` (11 files moved), `lib/figma_bridge.rb` as the unified entry point
- **New `lib/figma_bridge/version.rb`**: `RubyRubyFigmaBridge::VERSION = "0.8.0"`
- **New `lib/figma_bridge/cli.rb`**: subcommand dispatch with short-name mapping (doctor/brief/lint/diff/write/version/snapshot/sync/skill → figma-* scripts), compatible with full script names
- **New `bin/ruby-figma-bridge`**: executable entry point, adds `lib` to the load path, supports running `./bin/ruby-figma-bridge <subcommand>` directly
- **`bin/ruby-figma` converted to a compatibility shim**: prints a deprecation warning then forwards to the new CLI; old command names (figma-doctor) are automatically converted to short names (doctor)
- **Path fixes**: `CONFIG_TOML/CONFIG_JSON` in `figma.rb` changed from `../config/` to `../../config/` (due to `__dir__` depth change)
- **CLI gains `list` command**: lists core subcommand mappings + all available commands
- **Test updates**: require paths updated in 4 test files; the lib syntax check in `test_scripts.rb` expanded to `lib/figma_bridge/*.rb`; full suite **81 runs all green**
- **README**: updated directory structure and usage examples; added a "Migrating from bin/figma to bin/ruby-figma-bridge" comparison table
- **Execution plan**: `docs/execution-plan.md` (complete Gem-ification + Skill-ification execution plan, Phases 0-12 + three review parts)

## v0.7.0 — Code review remediation (mcp_client/figma/brief/layer_lint/pixel_diff/session_diff/js_kit/doctor/write)
- **mcp_client.rb**: non-2xx HTTP now throws McpError with the status code + first 500 chars of the body (no longer throwing JSON::ParserError that buries the real error); 200 with a non-JSON body also throws a friendly McpError; notify checks for 2xx otherwise warns; PROTOCOL_VERSION supports override via the `MCP_PROTOCOL_VERSION` environment variable; the SSE single-response assumption and connection non-reuse are both documented in comments
- **figma.rb**: `whoami` unified unwrap (consistent return shape with raw/call); SESSION_TOOLS gains maintenance comments; ensure_session! recursive-safety comment (poll_video's tries/interval were already configurable, no change needed)
- **brief.rb**: sparse detection changed to explicit field checks (`sparse_response?`, text hits no longer trigger false positives); metadata child node IDs reuse LayerLint parsing (`metadata_child_ids`, trailing explanatory text no longer interferes); sparse re-fetch adds progress output; screenshots support `screenshot_out` landing the PNG at the lib layer, with brief storing only path/size metadata (figma-brief script synchronized with the simplification)
- **layer_lint.rb**: R2 adds same-prefix duplicate warn; R4/R5/R6 add English naming recognition (mask/dim/overlay/bg/background/modal); extract_xml adds a tag-start fallback and skips the <?xml?> declaration
- **pixel_diff.rb**: alignment logic changed to "crop to the min size first, then embed" (the embed canvas is always >= the source image, eliminating boundary error ambiguity); results add `sample_count` and `mismatch_pixels`; vipsheader abstracted into `vipsheader_bin` for doctor reuse
- **session_diff.rb**: pair_rebuilt indexes by [name,type], pairing goes from O(n*m) → O(n+m)
- **js_kit.rb**: hex supports 3-digit color value expansion and documents that only #RGB/#RRGGBB are supported; shadow's catch changed to console.warn (no longer silently swallowing errors); bindPaint documents that only fills[0] SOLID is supported
- **figma-doctor**: new vipsheader check (failure includes the install command)
- **figma-write**: new write-operation confirmation gate — execution requires an explicit `--confirm=true` (the v0.6 safety model enforced at the code layer)
- Tests add 8 cases (HTTP 401/500/bad JSON, protocol version env override, R2 duplicate prefix, English naming, extract_xml fallback, pixel_diff embed branch and sample count fields, sparse detection, metadata_child_ids, JS_KIT hex); full suite **81 runs all green**
- Also fixed 4 previously mixed-in Arabic characters (comments in mcp_client/session_diff/figma-sync) and established a broad foreign-character scanning habit

## v0.6.0 — Session snapshots and sync (figma-snapshot / figma-sync, human-AI collaboration safety model)
- New `lib/session_diff.rb`: snapshot diff engine — matches and compares nodes by ID on name/type/x/y/w/h/hidden (float tolerance 0.01); unmatched nodes are paired by (name, type) to identify "rebuilt / re-cloned" (after pairing, the entire subtree is consumed together to avoid duplicate parent-child reporting; structural consistency is determined by subtree signature multiset comparison)
- New `scripts/figma-snapshot.rb`: end-of-round snapshot, stores metadata XML + snapshot.json (timestamp / git commit / node stats) to `docs/snapshots/<nodeId>/<ts>/`, supports offline `--file` mode and optional screenshots
- New `scripts/figma-sync.rb`: start-of-round comparison, outputs a "human modification report" (adds / deletes / changes / rebuilds); the `--deep=true` deep-thinking switch appends an "intent analysis hint block"; the report ends with a **mandatory safety protocol**: when requests like "apply to all relevant pages" are detected, produce the report first and let the user decide; before spreading, must ask "new frame (default) or overwrite the original"; write operations are forbidden without confirmation; user manual edits are never overwritten
- New `test/test_session_diff.rb` (10 runs 54 assertions); full suite 67 runs all green; commands registered up to 27
- Dogfooding demo complete loop: snapshot → simulated manual edit (note moved down 20px) → sync precisely detects `y: -425 → -405 (Δ+20)` → revert → sync reports "no changes detected"; demo report archived at `docs/snapshots/demo-sync-report.md`
- SOP adds section 8 "Session snapshots and sync"

## v0.5.1 — Pet status v5: figma-lint-driven compliance cleanup round (0 warn, zero visual regression)
- Cleanup driven by the figma-lint dogfooding report: four student cards moved into the newly created `02_内容/学生卡片列表` (02_Content / Student Card List) section frame (pure grouping container, clipsContent=false); two modal pages' backgrounds re-cloned as whole frames and synchronized while preserving z-order; four default-named nodes renamed
- Dual-tool acceptance: v5 screenshot and v4 screenshot **MD5 byte-identical** (zero visual regression); figma-lint recheck **0 error / 0 warn** (the remaining 17 info are all design-acceptable); addressable naming 94.9%→95.9%
- Figma version archive `2435016526314246192`; polish log appends the v5 chapter (including the standard "lint finds issues → fix organization → pixel diff proves zero regression" loop and the section-frame clipsContent pitfall)

## v0.5.0 — figma-lint: layer organization health-check command (first item of the execution report's next phase delivered)
- New `lib/layer_lint.rb`: layer organization health-check engine — parses the get_metadata structure tree with REXML (auto-trims trailing explanatory text, skips hidden nodes), R1-R8 rules (section prefix / prefix z-order / default-name addressability / modal background clone frame / overlay z-order error / toast on top / text directly under root / empty frames), default names in background decoration areas downgraded to info, modal overlay naming exempt from R1, strict mode warn→error, markdown report (over-long names truncated)
- New `scripts/figma-lint.rb`: online mode (connects to MCP) + offline `--file=` mode; exit code 1 when errors exist (CI gate); registered in `config/mcp.toml` skills (25 commands)
- New `test/test_layer_lint.rb`: 20 runs 68 assertions, fixtures cover every rule + clean tree + strict + hidden nodes + trailing text trimming + offline mode; added to `run_tests.sh`, full suite 57 runs all green
- Dogfooding: health check on the real page `809:2` (389 nodes) — 0 error / 8 warn / 17 info, report archived at `docs/lint/lint-report-809-2.md`; the warns are genuine compliance deviations (4 student cards missing the NN_ section prefix, default names Group 35863/Rectangle 19653/image 1 left over from the original draft)
- Docs: README adds section 2.6 and updates the directory structure; SOP section 2 adds figma-lint; execution report section 5 marks this item complete

## v0.4.2 — Execution report delivered: fidelity baseline + layer organization spec (experience abstracted → applied)
- New `docs/execution-report-还原度与图层组织-2026-12.md` (fidelity & layer organization): v1-v4 cost analysis, 14-item fidelity failure-mode library (F1-F14), fidelity tier model (L1 exact / L2 semantic / L3 not restored), six layer-organization patterns, effectiveness metrics and next-phase suggestions (figma-lint / auto-layout comparison experiment / card componentization)
- New `docs/layer-organization.md`: full layer-organization spec (numeric section prefixes, naming-as-address, frame-as-unit, standard modal page structure, z-order = append order, component instance boundaries, auto-layout priority, acceptance checks)
- `docs/sop.md` upgraded to v0.5: new section 1 "Pre-work gate: reference image sampling + element comparison table", layer organization spec chapter, iron rules expanded to 12
- `lib/fidelity.rb`: FIDELITY_CHECKLIST adds 5 items (pre-work gate, tiered fidelity acceptance, asset visual inspection, layer organization acceptance, post-change archiving), now 17 in total
- `lib/js_kit.rb`: new `FB.byName/byNameAll` for name-based addressing; `test_bridge_flow.rb` adds 3 regression assertions; full test suite 37 runs all green

## v0.4.1 — Pet status v4: dark theme redo + JS_KIT shadow silent-failure fix
- Design redone to the dark theme per user confirmation (matching the reference image): list page rebuilt (white nav bar + dark landscape background + dark cards + surname avatars + mint-green pet names + diamond rank badges + gold coin counts + teal buttons); pet names / ranks / coin counts aligned with the reference image (RENO/谛听/焱虎/铠犬 — Diting, Flame Tiger, Armored Hound); pet images reuse this file's assets (fox-spirit series `647:456`, divine-beast series `36:352`/`36:312`/`36:257`); the two modal pages changed to whole-frame clone of the list page background + 50% mask + white modal color-picked from the reference image; add-coins modal bottom whitespace tightened (440→384); version `2435003310706716530`
- **JS_KIT fix**: `FB.shadow` adds `blendMode:"NORMAL"` — in this environment effects validation throws on the entire block when this field is missing, and the old code wrapped it in try/catch causing shadows to fail silently; parameterized (n,a,y,r); new `FB.cloneInto` (cross-page clone attach)
- New pitfalls documented: pet images normalized by visible size (different internal whitespace), pet images avoid pet names, ★ character baseline raised 5px, whole-frame clone used as modal background; build scripts archived at `docs/js/v4-rebuild-list.js` / `v4-rebuild-modals.js`; polish log appends the v4 chapter

## v0.3.4 — Add-coins modal v3: toast embedded in the modal page, modal refined per the new reference image
- Toast "输入值为空" (empty-input toast) changed from a standalone frame to being embedded above the add-coins modal page; modal redone (large title / centered info rows / input divider + coin suffix / amber quick amounts / dark green confirm); exchange page title restored to "宠物领养" (Pet Adoption)
- JS_KIT adds FB.centerText (async centered text, preventing a repeat of the not-awaited pitfall); docs append polish-log v3

## v0.4.0 — Workflow optimization: hardening battle-tested experience into the bridge
- New `lib/js_kit.rb` (JS_KIT): auto-injected via figma-write `--with_kit=1` — font fallback, relative coordinate correction, instance text masking, variable binding, pet asset lookup, all derived from the debug log
- New `lib/brief.rb` + `figma-brief`: one command produces a design-to-code brief (sparse re-fetch / tokens / code_connect / screenshot landing / asset inventory)
- New `figma-version` (save_file_version archiving), `figma-doctor` (environment self-check, --ping includes the MCP handshake)
- figma-write supports `--code_file` external JS
- New `docs/sop.md` standard workflow + 8 iron rules; new `test/test_bridge_flow.rb`; tests 37 runs all green

## v0.3.3 — Polished "养宠情况" (Pet Status) v2 per the reference image
- File `vHbPOtgfVGZVSShzW8U6pk` page `809:2` redone as a light theme (parchment background bound to a variable + white cards with shadow + bright green buttons), all 6 frames closely matching the reference image, version `2434969436309615582`
- New `docs/polish-log-养宠情况-v2.md`: per-frame comparison table, three failure modes and the correct way for variable binding, three rounds of pet image screening, coordinate iron rule, v3 to-do list

## v0.3.2 — Detailed real-world debugging record
- New `docs/debug-log-养宠情况-2026-12.md`: staged record of the asset inventory, 7 failures with complete errors and root causes (font unloadable / 64KB return limit / 60s budget, await syntax, \n escaping, text inside instances not deletable/editable, parent-child double coordinate offset, wrongly selected ripple image), fix techniques, and an 8-item to-fix detail list

## v0.3.1 — Real-world: added the "养宠情况" design to the 星萌宠 (Star Pet) file
- Created the page "08_养宠情况（新增）" (08_Pet Status, newly added) in the target file `vHbPOtgfVGZVSShzW8U6pk`; all 6 artboards reuse the file's original assets (background / pet portraits / coins / rank icons / modal decorations) and 星动力 (Star Power) UI tokens, version archived
- Detailed process, nodeId comparison table, and pitfall conclusions in `docs/practice-养宠情况.md` (fonts cannot be guessed, parent-child coordinate offsets, instance text masking/replacement, assets must be selected by rendered result)

## v0.3.0 — Fidelity and TOML configuration
- Config migrated from `config/mcp.json` to `config/mcp.toml` (aligned with Codex `config.toml`'s `[mcp_servers.figma]` style), depending on the pure Ruby gem `toml-rb` (`gem install --user-install toml-rb`)
- New `lib/pixel_diff.rb`: pixel diff via the system vips CLI (auto scale-align → float subtract → mask-based mismatch ratio → heatmap), intermediate results use the `.v` format to prevent clipping
- New commands `figma-diff` (single-image comparison) and `figma-verify` (multi-breakpoint / multi-state screenshots + diff + markdown acceptance report)
- New `lib/fidelity.rb`: FIDELITY_CHECKLIST (distilled from the Figma official figma-design-to-code/figma-use skills and the OpenAI Codex frontend workflow), shared by figma-design-to-code's brief and acceptance report
- `figma-design-to-code` upgraded: calls carry `skillNames="figma-design-to-code"`; after detecting a sparse response, batch re-fetches high-fidelity context per child node
- New `test/test_config.rb`, `test/test_pixel_diff.rb`; `test_scripts.rb` adds an ARGS anti-freeze regression; all 30+ cases pass
- New `docs/research-notes.md` (research process and conclusions, pitfall records)

## v0.2.0 — Full capabilities unlocked
- New 9 commands: figma-new-file / figma-gen-image / figma-gen-icon / figma-diagram / figma-export-video / figma-weave / figma-shaders / figma-plugins / figma-skill
- `lib/figma.rb` adds 30+ methods covering all 60 connector tools (including weave_*, the shader library, the generative plugin library, custom skill, export_video polling)
- When weave is unbound, output binding guidance; paid calls (AI credits / Weave credits) are annotated in the scripts and quoted for confirmation before run (ack_cost)
- Real-world demo file: https://www.figma.com/design/eiTf4wWE40s1ob75mWv3WW (deletable)

## v0.1.0 — Initial version
- `bin/ruby-figma` unified CLI, `lib/` (MCP client / URL parsing / session / args), 10 basic commands, mock MCP server end-to-end tests

---

# 中文版

# CHANGELOG

## v0.16.5 —— Auto Layout 工具链：批量 measure + recipe ops + lint 升级

来自 `feat/v0170-measure` + `feat/v0170-auto-layout-fix` + `feat/v0170-auto-layout-helpers` + `feat/v0170-auto-layout-p2` 四个分支合并。新增脚本和 5 个 recipe op 均为增量，不破坏 v0.16.4 行为，按补丁版本发布而非 0.17.0。触发原因：评分类色彩深磨报告暴露结构性布局操作的能力短板（Body 手工定位、第三分区 1–3px 振荡、`counterAxisAlignItems=CENTER` 只能走 Connector 直调）。

- **新脚本 `figma-measure`**（`scripts/figma-measure.rb` + `lib/measure.rb`）：批量 bbox 像素偏差量化——整图加载一次、逐 bbox 在内存里遍历（chunky_png 零 IO），输出每个 target 的 `mismatch_pct` / `kind`（match/offset/color/text_edge）/ 中心点取色。三种 bbox 输入方式：内联 `targets_json`、`targets_file`（JSON 数组 / 每行一个 / `#` 注释）、`meta_xml + node_ids + frame_id`（自动扣 canvas 偏移）。替换了每次像素对齐任务里重复 38 次的 Ruby 单行脚本。
- **Recipe `set_auto_layout` compile 补 align 映射**：`primaryAxisAlignItems` / `counterAxisAlignItems` 编译进 JS——报告 §8.1 `counterAxisAlignItems=CENTER` 不必再走 Connector 直调。跨 op 安全：`reorder_ops_for_safety` 在同一 target 上 `resize` 排在 `set_auto_layout` 之后时自动前移（Figma `resize()` 会把 sizing modes 静默重置为 FIXED——MCP Rule 12c）。
- **JS_KIT 新增 4 个 FB.* 方法**：`convertFrameToAutoLayout(frame, opts?)`（std-based direction 推断、中位数 itemSpacing、按主轴排序子节点、resize→sizing 顺序由 `configAutoLayout` 保护）、`wrapInFrame(children, name, layoutMode?)`（bbox 计算、兄弟节点 appendChild、`fixChildren` 坐标校正）、`sortChildrenByPosition(frame, axis)`（x/y/center_x/center_y 四轴）、`reparent(node, newParent, position?)`（first/last/绝对坐标；auto layout parent 默认 `layoutPositioning=AUTO` 参与布局）。
- **Recipe schema v2 扩展（+5 op）**：`convert_to_auto_layout` / `wrap_in_frame` / `reparent` / `reorder_children` / `set_sizing`。`wrap_in_frame` 跳过常规 target 解析路径（它用 `targets[]` 数组自查节点）。`reparent` 额外解析 `new_parent` 节点路径。
- **LayerLint 升级**：R9 `info → warn`（对齐的 3+ 同类型子节点未启用 auto layout = 违反 MCP Rule 12a 强指令）。已是 auto layout 的 frame 跳过——R9b/R9c 管 auto layout 的质量问题。新规则：**R9b**（warn）auto layout `itemSpacing < 0`；**R9c**（info）auto layout 直接子帧只有 1 子节点（冗余 wrapper，候选 `reparent`）。Node struct 加 `raw_attributes` + `layout_mode` / `has_auto_layout?` / `item_spacing` 便捷方法。
- **brief_v2 parse**：从 metadata XML 同步提取 `primary_align` / `counter_align`。
- **测试**：462/463 通过（skill_export HOME `~` expand = 沙箱限制，与本次改动无关）。

## v0.16.4 —— 预算探测提速、run --refresh 显式重拉设计图

来自 `feat/v0170-misc` 分支合并；两项均为既有命令的增量优化，按补丁版本发布而非 0.17.0：

- **`fetch --budget` 深度折叠探测**（`design_format.rb`）：指数批探测 + 批内二分替代逐个折叠
  的线性扫描——整树重渲染从 O(折叠数) 降到 O(log 折叠数)，输出逐字节一致（3000 节点：
  552ms → 217ms）；探测期关闭剪枝（`prune:false`）、输出前统一剪一次，批量探测的
  撤销/重放不会与剪枝副作用互踩
- **`run --refresh=true`**（`figma-run.rb`）：比对前先经 MCP 重拉设计截图（库内复用
  figma-screenshot 流程）。严格显式开启——无 MCP 环境不隐式联网等待；无配置/无 MCP/
  响应无内联 base64 等失败路径一律 warn 后回退既有设计图；缺图时的 `next_action`
  同步提示该开关
- **测试**：`figma_run_spec` 新增 1 例（MCP 不可达时 --refresh 回退，流水线照常）

## v0.16.3 —— 跨平台测试修复：bin 列表断言不再经过 shell

- **`test/test_scripts.rb`**：`test_bin_lists_all_commands` 此前用反引号 + `2>/dev/null`；
  Windows 下 Ruby 反引号落到 cmd.exe，把 `/dev/null` 当 Windows 路径解析，稳定报
  "The system cannot find the path specified."（Git Bash 环境实测反馈；
  `bin/ruby-figma list` 本身输出完全正确）。改为 `Open3.capture3` 数组参数——
  完全不经 shell，含空格的项目路径天然安全，stderr 捕获后丢弃
- 未改动任何运行时代码，本版本号仅让测试修复随包发布

## v0.16.2 —— 评审修补：offset+color 组合归因、--json 静默、平台化安装提示、商店文案

来自 v0.16.x 实走评审的五条发现：

- **offset+color 组合归因**（`diff_classify.rb`）：色块"既位移又变色"此前退化为 `unknown`
  （颜色敏感的位移匹配解释不了——平移对齐后每个像素色相都不同）。新增第二探针：**按亮度对齐**
  （`lum_shift_score`，|ΔY| > 16），再在平移后的重叠区比均色 → `kind: "offset+color"`，
  `details {dx, dy, from, to, dist}`，recipe 为 `move+set_fill`；`figma-run` 草案对该区域同时产出
  两个 op（已通过 Recipe schema 校验断言）
- **`diff --json` 静默模式**：人类摘要行（热力图/top 区域/AA/尺寸）在 `--json` 下不再输出——
  stdout 本就是纯 JSON（摘要在 stderr），现在 JSON 模式彻底安静，只保留真实警告（vips 回退、
  session 更新失败）
- **平台化 libvips 提示**：`PixelDiff.install_hint`（darwin→brew，linux→apt/dnf/pacman）替换
  doctor 的 vips/vipsheader 两行与 chunky_png 驱动报错里硬编码的 `brew install vips`，
  与 selector 的多平台提示对齐
- **README**：`--user-install` 后需把 `~/.gem/ruby/<ver>/bin` 加进 PATH 的提示（双语）
- **gemspec 商店文案**：summary/description 拆成短句，改善 RubyGems 页面可读性
- **测试**：RSpec 461 examples（+2：offset+color 判定 fixture、--json 静默 E2E；另 run 草案
  offset+color 双 op 用例）

## v0.16.1 —— 会话健壮性：原子写、索引 flock、命中方式结构化透出

v0.16.0 评审提出的两个边界，直接修掉而非只记文档：

- **原子写**：`session.json`、`index.json`、migrate 目标文件统一走 `SessionState.atomic_write`
  （同目录 tmp + rename）——崩溃或并发写不再可能留下半截 JSON（损坏重建保留作最后防线）
- **索引加锁**：`index_upsert!`/`index_remove!` 的读-改-写全程持 `sessions/.index.lock` 的
  `flock`——消除并发丢更新与 default 抖动；不支持锁的文件系统自动降级为无锁继续
- **命中方式透出**（弱模型不看 stderr）：新增 `SessionState.resolve_info` 返回
  `{path, resolved_by ∈ explicit/url/node/sole/default/newest/legacy/none, candidates}`，
  `resolve` 原样委托。`state --json` 与 `run` 输出携带 `session_resolution`；非精确命中
  （default/newest/legacy 且候选 ≥2）时 `run` 的 `next_action` 前置警示、`--distill` 现状行内嵌
  警示——结构化输出自己说明"我不是精确命中"，模型才有机会停下来问而不是把进度写进错误 frame
- **测试**：RSpec 459 examples（+7 session_robustness：无 tmp 残留、flock 冒烟、逐级
  resolved_by、distill 警示）；旧 spec 零改动

## v0.16.0 —— 多节点会话：每 frame 独立状态 + 顶层索引

真实设计工作是一个文件里多个 frame 并行迭代，单文件 session.json 逼着模型玩
`--init/--reset` 切换——弱模型极易把进度记到错误的 frame 上。现在会话落在
`.ruby-figma-bridge/sessions/<file_key>__<node>.json` + `index.json` 顶层索引，
旧单会话工作流行为零变化。

- **`SessionState.resolve(explicit:, url:, node:, base_dir:, quiet:)`** 七级优先级：
  显式路径 → URL（file_key+node_id 精确命中索引）→ `--node`（1-2 ≡ 1:2，按唯一/default file_key
  收窄）→ 唯一会话 → default（失效退最新，stderr 列全部候选）→ legacy session.json（warn 建议
  `state --migrate`）→ nil
- **索引自维护**：`save` 自动 upsert（phase/goal/updated_at；首条自动成 default，default 失效顺延）；
  `index.json` 损坏→备份后按 `sessions/*.json` 扫描重建，绝不静默丢；`--reset` 同步清条目
- **`state` 升级**：`--all`（表格或 JSON 数组，标注 default/当前命中）、`--node` 选择、
  `--migrate`（legacy 迁入新布局，幂等，归档 `.migrated-<ts>`）、`--legacy=true` 保留旧单文件行为；
  `--json` 增加 `node_id`/`file_key` 字段
- **钩子改走 resolve**：`run`/`diff`/`brief`/`version`（run 新增可选 `--url`）；`brief` 命中会话与
  本命令 URL 节点不一致时拒绝串写、自动为正确节点开会话；新布局下 run 轮次目录按节点隔离
  （`rounds/<node-safe>/round-<n>/`，legacy 路径不变）
- **测试**：RSpec 452 examples（+34：session_index 24、state +8、run +2）；legacy 会话旧 spec
  逐字节通过；E2E 冒烟：双节点入索引、`--all` 表格、`--node=5-6` 精确路由

## v0.15.1 —— Recipe 闭环：run 草案可直接 dry_run（remove_node + flag_manual）

- **Recipe 新增 op**（`remove_node`、`flag_manual`）：v0.15.0 的 run 草案遇到 extra/missing 区域会
  schema 校验失败，弱模型被迫手写 Plugin API JS——闭环唯一的真断点。现在草案全部 op 可校验、可 dry_run
- **remove_node**：校验（target 必填、reason 可选）+ JS 生成器带 PAGE 防护
  （`page.remove()` 禁止——实测坑位，见 heuristics/figma_pitfalls.md）
- **flag_manual 取代 add_node**：像素能证明"设计有渲染无"，但推不出该创建什么节点；该 op 校验通过、
  预览可见，但编译只留 NOTE 注释并指向 figma-write 代码通道——诚实标注能力边界，不产垃圾 op。
  `dry_run` 报告 `manual_flags` 数量并调整 `next_action`
- **run 映射更新**：extra→remove_node、missing→flag_manual（带 reason + bbox）；notes 重写；
  spec 断言 `Recipe.validate_schema(draft)` 为空
- **figma-version 入档钩子**：存档成功后若 session 存在，自动写 `versions_saved` + record 一轮
  （无 session 零副作用，失败仅 warn）
- **run distill 修复**：BLOCKED 早退分支带上 goal/phase，`--distill=true` 三行不再退化为 "-"
- **测试**：RSpec 418 examples（+14：新 recipe_ops 8 例——Recipe 此前完全无 spec——及 run/classify
  期望更新）；minitest 全绿

## v0.15.0 —— 编排外挂：会话状态文件、一轮式流水线、上下文预算

产品驱动发布，针对国内大模型在视觉之后的第二大短板——**上下文编排**：忘目标忘进度、上下文塞爆、
跳步骤。现在由工具负责记忆与排程，模型只做决策。借鉴：GitHub Spec Kit（持久化文件流）、
LangGraph（checkpoint 阶段机）、OpenHands condenser（规则化日志折叠，无 LLM）、
Aider repo-map（排序装预算）、Anthropic 结构化笔记/子代理蒸馏。

- **会话状态文件**（新 `session_state.rb`，默认 `.ruby-figma-bridge/session.json`，`--session=PATH`）：
  goal/phase/rounds/open_regions/last_diff/journal_memory，六阶段机 `brief → implement → diff → fix →
  verify → archive`；所有变更器自动落盘；损坏文件备份 `.corrupt-<ts>` 并以 BLOCKED 引导重初始化，
  绝不静默清空
- **`state` 命令**：一条命令恢复「我在哪、下一步干什么」——`next_action` 按阶段映射到具体命令串；
  `--init/--phase/--reset`；`--distill=true` 输出三行（目标/现状/下一步），即子代理式回传格式
- **`run` 命令**（一轮式本地流水线）：session 校验 → `PixelDiff.compare(regions: true)` → 归因 →
  **recipe 草案文件**（`offset→move+dx/dy`、`color→set_fill+hex`；missing/extra 为占位 op 并附明确
  notes——尚未进 `Recipe::SUPPORTED_OPS`；target 留 `TODO:bbox(…)`——命名即地址，须由模型补）→
  阶段自动推进（pass→verify，fail→fix）；写操作仍须过 `--confirm` 门禁；退出码循仓库约定
- **journal 压缩**：rounds 超 20 条折叠进 `journal_memory`（progress 形如 "round 3: diff mismatch
  2.1% pass"，todos 由 open_regions 去重）——纯 Ruby 规则，无 LLM
- **上下文预算**（`DesignFormat.convert(budget:)`、`fetch --budget=N`）：重要性权重（TEXT+60/媒体+25/
  面积/可视区/样式负载/关键词/每层 −10）→ 三级降级（离屏折叠→最深最差逐个折叠→骨架）+ 完整
  `folded` id 清单可反向 fetch；连续 ≥3 占位合并防「折叠把省下的预算吃回去」（实测 30 个离屏节点
  budget=120 时 446 → 88 token）；不带 budget 输出逐字节不变
- **集成钩子**：`figma-diff` 在 session 存在时自动更新（失败仅 warn，不改退出码）；`figma-brief`
  `--session=true` 时入档并推进到 implement
- **测试**：RSpec 404 examples（+61：session_state 16、figma_state 15、figma_run 11、budget 25）；
  E2E 冒烟：init → run(pass) → phase=verify → distill 三行

## v0.14.0 —— 区域化感知 diff：把像素变成弱视觉模型可直接消费的文字

产品驱动发布：本工具包的使命是补国内大模型的短板（尤其视觉理解），所以 diff 引擎现在自己感知
「哪里不同、什么类型的不同」，输出可执行文字结论而不是让人看图。同时激活
`DiffAttribution.analyze` 里从未被供数的 `diff_result[:regions]` 死分支（此前没有任何驱动产出 regions）。

- **连通域切分**（新 `diff_regions.rb`）：chunky_png 驱动在既有逐像素循环内顺手记 0-255 强度
  mismatch 掩码（bandmean/perceptual 两条路径，零额外遍历）；8-邻域聚类 + `merge_gap` 碎片合并 +
  `min_pixels` 噪声过滤，按 像素数×平均强度 排序取 top N
- **区域类型判定**（新 `diff_classify.rb`）：每区域量化归因——`missing`/`extra`（背景 vs 内容的
  亮度统计）、`offset`（两阶段 ±12px 位移搜索，bbox 外扩提供上下文，输出精确 `dx/dy`）、
  `color`（结构相关但 RGB 偏移大，输出 `#RRGGBB → #RRGGBB` 均色对）、`text_edge`（细结构分布 →
  字体/字重/行高/抗锯齿）、`unknown` 兜底。位移检验先于增删判定（平移色块会被切成两条边缘带）
- **管线打通**：`Result` 追加 `regions`（additive；vips 无像素掩码恒为 nil）；`figma-diff --json`
  输出真实 `top_regions`（kind/likely_cause/suggested_recipe/details）；stderr 打一行摘要
  （"#1 offset 右移6px …"）；`--regions=false` 关闭；`--crops=DIR` 存每区域三图裁片并回填
  `region.crop`；批量模式显式关 regions（报告不消费，省纯 Ruby 开销）；移除伪造的
  `diff-crops/rN.png` 占位（未开 crops 时为 nil，防弱视觉模型误信文件存在）
- **性能**：1.92M px 图对 5 区域——比对 1.25s → 开 regions 1.75s（聚类+归因净开销 ≈0.2s）；
  位移搜索 stride 4 粗筛 + ≤8 候选精验（周期纹理实测踩坑后放弃粗步长网格）
- **测试**：RSpec 343 examples（+29：diff_regions 10、diff_classify 19 含驱动/CLI E2E）；
  bandmean/vips 基线用例未动

## v0.13.0 —— 借鉴 Node 生态：REST 直读、感知/批量 diff、省 token 格式、代理

调研驱动的发布：对标 Node 生态成熟工具（Framelink/figma-developer-mcp、pixelmatch、reg-cli、
FigmaToCode、cursor-talk-to-figma-mcp、style-dictionary），取其所长用 Ruby 落地。调研全文见
`docs/node-ecosystem-borrowing.md`。

- **REST 直读通道**（借鉴 Framelink）：新增 `lib/ruby_figma_bridge/rest_client.rb` + `fetch` 命令——
  `figd_*` PAT 直打 `api.figma.com`（X-Figma-Token），无需 OAuth、无需开桌面端、**完全不占 MCP 额度**
  （直击实测最大痛点：远程 MCP 仅 OAuth、Starter 约 20 次/月）。端点：nodes/meta/styles/components/
  variables/images；429 优先读 `Retry-After` 并指数退避；`--download=true` 带目录沙箱落盘渲染图；
  token 解析顺序：显式参数 > `FIGMA_API_KEY` 环境变量 > `[figma] api_key_env` > `[figma] api_key`
- **感知 diff**（移植 pixelmatch，MIT 注明出处）：chunky_png 驱动新增 `--metric=perceptual`——
  YIQ 感知色差（`maxDelta = 35215·threshold²`）、抗锯齿像素默认识别并忽略（`--include_aa=true` 计入），
  忽略数报告为 `aa_pixels_ignored`；`--diff_style=annotated` 输出 pixelmatch 风格标注图
  （红=差异、黄=dark-on-light/AA、未变像素 0.1 alpha 淡显、`--diff_mask=true` 透明底差异蒙版）。
  bandmean 路径与 vips 基线逐字节不变
- **批量比对 + 报告**（借鉴 reg-cli）：新增 `batch_diff.rb`；`--actual=DIR --expected=DIR --diff_dir=DIR`
  按文件名配对，分类 passed/failed/added/deleted，图片级阈值 `--threshold_rate` / `--threshold_pixel`，
  `--update_baseline=true` 接受新基线，`--report=report.html`（自包含：并排缩略图 + 状态徽章）与
  `--json_report`；有 failed 退出码 2（CI 门禁）
- **省 token 设计输出**（借鉴 Framelink `--format=tree` + @tmegit 的 CSS 对齐属性名）：新增
  `design_format.rb`；`fetch --output_format=yaml|tree`——Figma 属性名映射为 CSS 习惯
  （`layoutMode→flexDirection`、`itemSpacing→gap`…），重复样式抽 `globalVars` 去重，
  tree 格式按 `id|name|type` 位置编码
- **资产直接落盘**（借鉴 Framelink `download_figma_images`）：`Util.download_file`
  （跟随重定向、目录沙箱、Content-Type 补扩展名）+ `figma-assets --download=true --out_dir=DIR`，
  不再只生成 curl 命令
- **响应式 frame 约定**（借鉴 FigmaToCode）：`brief --responsive=true` 把 `"<基名> @ <宽度>"` 命名的
  frame（`Catalog @ 360 / @768px / @ 1200`）归组为 `responsive_variants`（最小宽度为 fallback）；
  默认关闭以免多打一次 `get_metadata`
- **代理支持**（借鉴 Framelink）：`[mcp_servers.figma] proxy = "env" | "none" | "<url>"`；默认 `env`
  尊重 HTTP_PROXY/HTTPS_PROXY/NO_PROXY（精确/后缀/`*` 匹配）；RestClient 同款；显式代理支持 user:pass
- **测试**：RSpec 308 examples（新增 rest_client 34、figma_fetch 23、perceptual_diff 15、batch_diff 9、
  design_format 7、util 4、responsive_variants 3、mcp_client 代理 8），minitest 全绿；
  bandmean/vips 基线用例未动

## v0.12.7 — MCP 鉴权头可配置；figd_ 个人访问令牌自动走 X-Figma-Token

- **Bug**：`McpClient#post` 硬编码 `Authorization: Bearer`，导致 Figma 个人访问令牌（`figd_*`）
  无法在要求 `X-Figma-Token` 头的端点鉴权（Figma REST API、本地 Dev Mode MCP——远程 MCP 仅接受
  OAuth access token；见下方实测更正条目）
- **新配置项**：`[mcp_servers.figma] auth_header = "auto" | "bearer" | "x-figma-token" | "none"`。
  默认 `auto`：`figd_` 前缀令牌走 `X-Figma-Token`，其余走 `Authorization: Bearer`
  （既有 OAuth 用法零影响，PAT 免配置直连）；显式值严格生效；非法值抛明确 McpError
- **文档**：README server 模式（双语）、troubleshooting 新增「figd_ 令牌 401」条目、
  `config/mcp.example.toml` 补新键说明、连接失败提示覆盖 PAT 场景
- **连接策略成文**（README + troubleshooting 双语）：① 优先复用 Claude Code / Codex
  （`codex mcp login figma`）已有的远程 **OAuth access token**（不是 PAT）；
  ② 远程走不通时本地桌面 MCP 零 token 兜底（复用桌面登录态）；③ `figd_*` PAT 仅限 REST API
- **doctor**：新增 `auth token` 检查——报告配置的 token 环境变量是否已设置、auto 实际会生效的鉴权头
- **实测更正（2026-12-21 星绿洲会话）**：远程 `mcp.figma.com/mcp` **只接受 OAuth**——`figd_*` PAT
  即使走 `X-Figma-Token` 也 401（`WWW-Authenticate` 明确要求 OAuth）。README/troubleshooting/
  示例配置/mcp_client 注释同步更正；PAT 仍适用于 Figma REST API（`GET /v1/me` 自查）及接受 PAT 的
  端点；补充 token 卫生实践（`chmod 600` 文件 + `$(cat)` 注入）
- **新增 `docs/html-to-figma.md`**（双语）：本地预渲染管线（ferrum + Chrome）、六条实测排版规则
  （fixed 表格+colgroup、CJK 安全换行、色块摆放、表格禁 emoji、密表改卡片、贴边文本加 `<br>`）、
  导入后服务端截图复验
- **`heuristics/figma_pitfalls.md` 新增 5 个 `use_figma` 坑位**（双语）：禁 `page.remove()`、
  `loadAllPagesAsync` 不可用、跨页移动引用、单次调用原子回滚、导入文本 Arimo/`figma.mixed` 字体
- **doctor 重复握手修复**（来自 2026-12-21 本地 MCP 打通会话）：`doctor --ping` 在
  `RubyFigmaBridge.connect`（内部已握手）之后又调了一次 `connect!`，被单会话的本地 Dev Mode
  服务以 `HTTP 400 Server already initialized` 拒绝；ping 检查改为自适应——先 `tools/list`，
  存在 `whoami` 才调用（本地服务没有），否则报告服务名/版本/工具数
- **本地 vs 远程工具集成文**（README + troubleshooting 双语）：本地 Dev Mode MCP 约 10 个读取类工具、
  `figd_*` PAT 走 `X-Figma-Token` 实测可用且不烧远端额度；远程 60 工具含全部写入能力但只接受
  OAuth——两者互补而非优先级；另记录单会话注意事项（让 CLI 先握手、`lsof -iTCP:3845` 查活）
  与 html_to_figma 三条新规则（每 prompt 新 UUID、`line-height >= 1.6`、Arimo 英文预留 ~10% 宽度）
- **测试**：minitest 4 个 + RSpec 6 个新用例，覆盖 auto 识别、全部显式样式、
  强制 bearer 对 figd_ 的行为与非法值

## v0.12.6 — 修复用户级配置路径（v0.12.0 更名遗留）

- **Bug**：`Config.find` 实际读取的仍是 `~/.config/figma-bridge/mcp.toml`，而注释、报错文案、
  doctor 标签、文档全部写的是 `~/.config/ruby-figma-bridge/mcp.toml`（更名漏掉了这一行代码）
- **修复**：用户级查找优先 `~/.config/ruby-figma-bridge/mcp.toml`（`:user`），并回退旧位置
  `~/.config/figma-bridge/mcp.toml`（`:legacy_user`），与既有 legacy_project 兼容模式一致；
  查找顺序变为 7 级（spec 同步更新）
- **文档**：README 快速开始（双语）与 troubleshooting 的 `cp` 目标路径改为新位置

## v0.12.5 — 双语文档英文部分彻底化

- **文档**：清理全部双语文档英文部分残留的中文——代码块注释（bash、目录树、TOML）译为英文；
  仅保留合理字面量（真实文件路径、Figma 图层/页面名、命令参数示例、lint 关键词表、报错原文），
  并在散文首现处加英文括注
- **SKILL.md**：YAML front matter 依旧逐字节未动；`# 中文版` 之后的中文原文经校验逐字节一致

## v0.12.4 — chunky_png 图像 diff 驱动与 vips 自动回退

- **双驱动架构**：新增 `lib/ruby_figma_bridge/image_diff/`（driver 接口 / selector / vips_driver /
  chunky_png_driver）；`pixel_diff.rb` 改为兼容门面，旧签名与旧字段不变
- **驱动选择**：`--driver=auto|vips|chunky_png`（默认 auto）+ `RUBY_FIGMA_BRIDGE_IMAGE_DIFF_DRIVER`
  环境变量覆盖；auto 优先 vips、缺失自动回退 chunky_png（stderr 一次性警告）；
  显式 `--driver=vips` 而 vips 缺失时退出码 1 并给安装提示，不静默降级
- **chunky_png 驱动**：纯 Ruby 零外部二进制；归一化按 Stage 0 实测基线对齐（灰度精确复制无 gamma、
  RGBA 黑底 `rgb*a/255`）；不一致判定严格大于阈值；尺寸不一致走双线性并记录 `resize.method`；
  `--max-pixels` 护栏（默认 4,000,000）
- **JSON 新字段（纯加法）**：`diff --json` 增 `driver` / `fallback_used` / `effective_samples` / `resize`；
  `doctor --json` 增 `image_diff` 块；只装 gem 无 vips 也能跑通 doctor 与基础 diff
- **依赖**：`chunky_png >= 1.4, < 2.0` 进 gem 运行时依赖（延迟 require，vips 路径不加载）
- **测试**：Stage 0 fixture 取证（`spec/fixtures/images/` + 基线 JSON + `docs/reports/2026-12-21-image-diff-baseline.md`）；
  新增 selector / chunky_png / vips 驱动 spec；同尺寸指标与 vips 基线在容差内一致

## v0.12.3 — 文档双语化（先英语版，后中文版）

- **文档**：15 个 Markdown 文档全部加上完整英文翻译；每个文件结构为英文版 → `---` → `# 中文版` → 原中文（逐字节保留）
- **SKILL.md**：YAML front matter 逐字节保持不变
- **release.yml**：修复 release notes 提取正则（标题格式为 `## v?X.Y.Z`），GitHub Release 正文不再退化为 "See CHANGELOG.md."

## v0.12.2 — SKILL front matter 修复与 README 完善

- **SKILL.md**：修复 YAML front matter 解析错误（description 折为单行、`requires` 值加引号），
  此前 GitHub 页面报 `could not find expected ':'`，Agent 加载 Skill 会失败
- **README**：顶部新增 Gem Version / CI / License 徽章；删除本地绝对路径；gem 已发布，更新安装说明
- **CHANGELOG**：清理历史条目中的本地绝对路径
- **release.yml**：新增「版本已发布则跳过推送」幂等守卫，GitHub Release 已存在时改为编辑

## v0.12.1 — 许可证改为 BSD-3-Clause，发布流程对齐 powertom 规范

### 变更
- **LICENSE**：MIT → BSD-3-Clause
- **gemspec**：license 字段更新，metadata 对齐 powertom 风格
- **Rakefile**：引入 `bundler/gem_tasks`（提供 `rake release`）
- **release.yml**：OIDC trusted publishing + Sigstore attestation + 自动创建 GitHub Release
- **仓库清理**：移除本地配置与内部开发文档；README / CHANGELOG / docs 清理内部会话工具相关引用
- **测试修复**：配置相关测试回退到 `config/mcp.example.toml`，示例配置补齐 `skills` 映射；修复 `scripts/figma-gen-icon.rb` 语法错误

## v0.12.0 — 项目更名：figma-bridge → ruby-figma-bridge

> 全面改名（用户确认）：gem 名、CLI 命令、模块名、目录名、环境变量、配置目录全部更换。

### 变更清单
- **Gem 名**：`figma-bridge` → `ruby-figma-bridge`
- **CLI 命令**：`figma-bridge` → `ruby-figma-bridge`（`bin/figma-bridge` → `bin/ruby-figma-bridge`）
- **兼容 shim**：`bin/figma` → `bin/ruby-figma`
- **模块名**：`FigmaBridge` → `RubyFigmaBridge`
- **目录名**：`lib/figma_bridge/` → `lib/ruby_figma_bridge/`，`lib/figma_bridge.rb` → `lib/ruby_figma_bridge.rb`
- **Gemspec**：`figma-bridge.gemspec` → `ruby-figma-bridge.gemspec`
- **Skills 目录**：`skills/figma-bridge/` → `skills/ruby-figma-bridge/`
- **环境变量**：`FIGMA_BRIDGE_CLI` → `RUBY_FIGMA_BRIDGE_CLI`，`FIGMA_BRIDGE_CONFIG` → `RUBY_FIGMA_BRIDGE_CONFIG`
- **配置目录**：`.figma-bridge/` → `.ruby-figma-bridge/`，`~/.config/figma-bridge/` → `~/.config/ruby-figma-bridge/`
- **client_info.name**：配置文件中从 `figma-bridge` 改为 `ruby-figma-bridge`

### 保持不变（避免误伤）
- 脚本文件名（`figma-doctor.rb`、`figma-brief.rb` 等）不变
- `FIGMA_OAUTH_TOKEN`、`FIGMA_MCP_URL` 等 Figma 相关环境变量不变
- `figma.com`、`mcp.figma.com` 等 URL 不变
- `use_figma`、`get_figjam` 等 Figma MCP 工具名不变

### 注意事项
- 项目根目录名需手动重命名（会话工作目录无法自改）
- 已有配置文件中的 `client_info.name` 可手动更新，不影响功能
- 旧的 `FIGMA_BRIDGE_CONFIG` 环境变量需改为 `RUBY_FIGMA_BRIDGE_CONFIG`

## v0.11.0 — Figma 官方最佳实践对齐（图层/自动布局/Frame 管理调研优化）

> 调研来源：Figma 官方 Plugin API 文档、figma/mcp-server-guide（figma-use SKILL.md + gotchas.md + plugin-api-patterns.md）、OpenAI plugins figma skill、「Structure your Figma file for better code」官方开发者文档。

### JS_KIT 新增（对齐官方 plugin-api-patterns）
- **`createAutoLayout(direction, name)`**：官方推荐的布局容器创建方式（替代 createFrame）
- **`configAutoLayout(frame, opts)`**：安全配置 auto-layout 属性，内置「先 resize 再设 sizing modes」正确顺序
- **`absPos(node, x, y)`**：auto-layout 内绝对定位（layoutPositioning: "ABSOLUTE"）
- **`setSizing(node, horizontal, vertical)`**：安全设置 FILL/HUG（检查父节点是否为 auto-layout）
- **`collectIds(created, mutated)`**：返回受影响节点 ID（官方模式：调用间无状态持久化）
- **`isType/isFrame/hasLayout`**：节点类型检查（官方 gotchas：访问属性前检查类型）
- **`switchPage(pageName)`**：安全页面切换（官方：每次调用只切一次页面）
- **`placeAt(node, x, y)`**：处理 create*() 默认 (0,0) 堆叠问题

### Recipe 编译器新增 auto-layout ops
- **`set_auto_layout`**：direction/item_spacing/padding/primary_sizing/counter_sizing
- **`set_padding`**：top/right/bottom/left
- **`set_item_spacing`**：spacing
- **修复**：编译产物中 `figma.notify` 改为 `console.warn + throw`（官方：MCP 上下文中 figma.notify 不存在）
- **schema 更新**：recipe-v1.json 新增 3 个 op 及配套字段

### Layer Lint 新增 R9/R10 规则
- **R9 (auto-layout 建议, info)**：frame 有 3+ 同类型子节点且对齐排列时，建议使用 auto layout（官方最佳实践）
- **R10 (group vs frame, info)**：group 节点名字暗示容器职责（card/container/list 等）且有 2+ 子节点时，建议改用 frame

### Heuristics 新增官方 pitfalls（9 条）
- `resize_before_sizing_modes`：resize 会静默重置 sizing modes 为 FIXED
- `create_at_origin_stacking`：create*() 默认放在 (0,0)
- `page_switch_once_per_call`：每次 use_figma 只切一次页面
- `fill_hug_requires_auto_layout_parent`：FILL/HUG 要求父节点是 auto-layout
- `append_before_sizing`：先 appendChild 再设 FILL/HUG
- `notify_not_in_mcp`：figma.notify 在 MCP 上下文中不存在
- `node_type_check`：访问属性前检查节点类型
- `return_node_ids`：必须返回受影响的节点 ID
- `layout_positioning_absolute`：auto-layout 内绝对定位需 layoutPositioning
- `stretch_requires_fixed_axis`：STRETCH 要求对应轴为 FIXED

### Brief v2 增强
- 从 metadata XML 属性中提取 auto-layout 信息（layoutMode/itemSpacing/padding/sizing modes）

### 测试
- RSpec：**183 examples 全绿**（10 个 spec 文件，新增 v011_optimizations_spec.rb 24 examples）
- minitest：**103 runs 全绿**

## v0.10.0 — Phase 7-12 + 第三篇 + 第四篇 + 附篇（剩余全部阶段完成）

### Phase 10：状态机 JSON（地基）
- **新增 `lib/figma_bridge/status.rb`**：`{status, code, message, next_action, evidence}` 统一输出
  - status 四态：DONE / NEEDS_FIX / NEEDS_CONFIRM / BLOCKED
- **新增 `lib/figma_bridge/error_codes.rb`**：错误码注册表（只增不删），含 default_next_action
- **新增 `docs/error-codes.md`**：错误码文档

### Phase 7：brief v2（压缩输出）
- **新增 `lib/figma_bridge/brief_v2.rb`**：布局骨架 + tokens 映射 + 待实现清单 + 验收点

### Phase 8：diff 归因
- **新增 `lib/figma_bridge/diff_attribution.rb`**：top_regions + kind + likely_cause + suggested_recipe
  - 内置 7 类归因规则（offset/size/color/text/radius/shadow/z-order）

### Phase 9 + 第三篇 + 附篇：recipe 编译器 + Schema 治理 + TOML 支持
- **新增 `lib/figma_bridge/recipe.rb`**：声明式 recipe 编译器
  - 支持 op：set_text/set_fill/move/resize/cover_text/clear_text/clear_fill
  - Schema 校验（shape 层，错误定位到 `/ops/0/hex` 级字段路径）
  - 编译为 JS_KIT 可执行 JS
  - dry_run 预览（不写 Figma）
  - 按扩展名分发 `.json`/`.toml`（不做内容嗅探）
  - TOML 深层 stringify 键（toml-rb 符号键转字符串）
- **新增 `lib/figma_bridge/schema_validator.rb`**：JSON Schema 校验器（优先 json_schemer，内置简化校验兜底）
- **新增 `schemas/`**：recipe-v1.json（additionalProperties: false）、status-v1.json、run-v1.json
- **`scripts/figma-write.rb` 更新**：支持 `--recipe=FILE`、`--dry_run=true`、`--json`
  - 四层管道：shape → semantic → compile → dry_run
  - dry_run 默认不写 Figma，写入需 --confirm=true

### Phase 11：heuristics 知识库
- **新增 `heuristics/`**：layout.yml、diff_attribution.yml、typography.yml、figma_pitfalls.md
- **新增 `heuristics/recipes/`**：JSON/TOML 示例 + CASES.md（3 个 few-shot 案例）

### Phase 12：Skill 配方化
- **SKILL.md v2**：状态机路由表格 + recipe 模式 + 明确禁止四条（CI 可检查）

### 第四篇：实战评测框架
- **新增 `datasets/`**：README（数据集分级/版本冻结/脱敏要求）+ EXPERIMENT_SOP.md（实验红线）
- **新增 `schemas/run-v1.json`**：运行日志 schema（含 dataset_version、snapshot_hash、failure_layer）
- **`.gitignore`**：datasets/private/ 和 datasets/holdout/ 不入库

### 测试
- RSpec：**159 examples 全绿**（9 个 spec 文件，新增 status_machine_spec.rb 48 examples）
- minitest：**103 runs 全绿**
- gemspec 更新：打包包含 `schemas/*.json` 和 `heuristics/**/*`

## v0.9.0 — Phase 4/5/6：Gemspec + Skill 化 + CI（Gem 化完成）

### Phase 4：Gemspec + 本地构建验证
- **新增 `ruby-figma-bridge.gemspec`**：包含 `bin/`、`lib/`、`scripts/`、`config/mcp.example.toml`、`skills/`、README/CHANGELOG/LICENSE
- **新增 `Rakefile`**：test/spec/build/install 任务
- **新增 `LICENSE`**（MIT）
- **新增 `Gemfile`**
- **验证**：`gem build` 成功，`gem install --local` 后 `ruby-figma-bridge --version` / `list` 正常
- **`required_ruby_version >= 2.6`**（代码在 2.6.10 和 4.0.9 均验证兼容）

### Phase 5：Skill 文件 + skill export
- **新增 `skills/ruby-figma-bridge/SKILL.md`**：When to use / When NOT / Prerequisites / Workflow / Command index / Iron rules（九条）/ References / 版本对齐
- **新增 `skills/ruby-figma-bridge/references/`** 四份文档：sop.md、fidelity-checklist.md、layer-organization.md、troubleshooting.md
- **新增 `lib/figma_bridge/skill_export.rb`**：导出逻辑（已存在无 --force 拒绝、不写 token、输出文件清单）
- **CLI 新增 `skill export` 子命令**：`ruby-figma-bridge skill export --to=PATH [--force]`（CLI 层拦截，不经过脚本分发）
- **新增 `spec/skill_export_spec.rb`**（6 examples）

### Phase 6：CI + 发布 + 文档
- **新增 `.github/workflows/ci.yml`**：Ruby 3.1/3.2/3.3 矩阵测试 + gem 构建验证 + syntax 检查 + token 泄漏扫描
- **新增 `.github/workflows/release.yml`**：tag 推送触发 RubyGems 发布
- **README 新增**：安装说明（RubyGems/源码/免安装）、快速开始、Skill 安装

### 测试
- RSpec：**111 examples 全绿**（8 个 spec 文件）
- minitest：**103 runs 全绿**（10 个测试文件）

## v0.8.2 — Phase 3：RSpec 测试套件（spec/）
- **新增 `spec/` 目录**：7 个 RSpec spec 文件，**105 examples 全绿**
  - `spec_helper.rb` + `.rspec` 配置
  - `args_spec.rb`（8 examples）：参数解析、JSON coerce、裸 flag
  - `figma_url_spec.rb`（14 examples）：design/branch/make/board/slides URL 解析
  - `layer_lint_spec.rb`（30 examples）：R1-R8 规则、strict 模式、英文命名、extract_xml 兜底
  - `session_diff_spec.rb`（11 examples）：增删改/重建配对/浮点容差/协议块
  - `mcp_client_spec.rb`（11 examples）：mock server 端到端、HTTP 401/500/坏 JSON、协议版本 env
  - `pixel_diff_spec.rb`（7 examples）：vips 像素 diff（无 vips 时 skip）
  - `config_spec.rb`（24 examples）：TOML 加载、六级查找优先级、cfg_get 兼容
- **新增 `run_specs.sh`**：通过 rbenv Ruby 4.0.9 运行 RSpec（系统 Ruby 2.6.10 无 RSpec）
- **新增 `Gemfile`**：为 Phase 4 gemspec 做准备
- **兼容性验证**：全部既有 minitest 测试在 Ruby 4.0.9 下同样全绿，代码库双版本兼容
- **保留 `test/` minitest 套件**（103 runs）：双测试框架并行，minitest 在 2.6.10 跑、RSpec 在 4.0.9 跑

## v0.8.1 — Phase 2：配置多级查找 + doctor --json
- **新增 `lib/figma_bridge/config.rb`**：多级配置查找（§4.3 契约）
  - 查找顺序：`--config=PATH` → `ENV["RUBY_FIGMA_BRIDGE_CONFIG"]` → `./.ruby-figma-bridge/mcp.toml`（项目级，从 cwd 向上查找）→ `~/.config/figma-bridge/mcp.toml`（用户级）→ `<project>/config/mcp.toml`（旧版兼容）→ gem 自带 `config/mcp.example.toml`（仅提示）
  - `Config.find` 返回 `[path, source_symbol]`，`Config.load_with_source` 返回 `[cfg, path, source]`
  - 未找到时给出含完整查找顺序的友好错误信息
- **新增 `config/mcp.example.toml`**：gem 自带示例配置（不含真实 token）
- **`figma.rb` 接入新查找**：`load_config` 无参时走多级查找；`connect` 命中 example 配置时打印警告；保留 `CONFIG_TOML/CONFIG_JSON` 常量向后兼容
- **`figma-doctor.rb` 重写**（§4.4 契约）：
  - `--json` 输出稳定结构 `{ok, checks:[{name,status,detail,hint}]}`
  - 状态三态：`pass` / `warn`（缺可选依赖给 hint 不失败）/ `fail`（关键问题 exit 1）
  - 新增检查项：rexml、node、playwright（缺失均 warn + 修复命令 hint）
  - 打印当前命中的配置文件路径及来源（哪一级命中）
  - `--ping=true` 增加 planKey 检查
- **`args.rb` 行为变更**：裸 `--flag`（无 `=value`）现在解析为 `true`（此前为 `nil`），支持 `--json` 、`--ping` 等布尔开关的自然写法；`--key=value` 行为不变
- **测试**：新增 `test_config_lookup.rb`（20 runs，覆盖六级查找优先级/加载/错误信息）；`test_args.rb` 新增裸 flag 用例；全量 **103 runs 全绿**（10 个测试文件）

## v0.8.0 — Phase 1：目录重构 + CLI 子命令分发（Gem 化第一步）
- **目录重构**：`lib/*.rb` → `lib/figma_bridge/*.rb`（11 个文件移动），`lib/figma_bridge.rb` 为统一入口
- **新增 `lib/figma_bridge/version.rb`**：`RubyRubyFigmaBridge::VERSION = "0.8.0"`
- **新增 `lib/figma_bridge/cli.rb`**：子命令分发，短名映射（doctor/brief/lint/diff/write/version/snapshot/sync/skill → figma-* 脚本），兼容完整脚本名
- **新增 `bin/ruby-figma-bridge`**：可执行入口，`lib` 加入 load path，支持直接执行 `./bin/ruby-figma-bridge <subcommand>`
- **`bin/ruby-figma` 改为兼容 shim**：打印废弃警告后转发到新 CLI，旧命令名（figma-doctor）自动转换为短名（doctor）
- **修复路径问题**：`figma.rb` 的 `CONFIG_TOML/CONFIG_JSON` 从 `../config/` 改为 `../../config/`（`__dir__` 深度变化）
- **CLI 新增 `list` 命令**：列出核心子命令映射 + 全部可用命令
- **测试更新**：4 个测试文件的 require 路径更新；`test_scripts.rb` 的 lib syntax 检查扩大到 `lib/figma_bridge/*.rb`；全量 **81 runs 全绿**
- **README**：更新目录结构、用法示例，新增「从 bin/figma 迁移到 bin/ruby-figma-bridge」对照表
- **执行文稿**：`docs/execution-plan.md`（Gem 化 + Skill 化完整执行计划，Phase 0-12 + 三篇评审）

## v0.7.0 — 代码审查整改（mcp_client/figma/brief/layer_lint/pixel_diff/session_diff/js_kit/doctor/write）
- **mcp_client.rb**：HTTP 非 2xx 先抛带状态码+body 前 500 字符的 McpError（不再抛 JSON::ParserError 淹没真实错误）；200 但 body 非 JSON 也抛友好 McpError；notify 检查 2xx 否则 warn；PROTOCOL_VERSION 支持 `MCP_PROTOCOL_VERSION` 环境变量覆盖；SSE 单响应假设与连接不复用均写明注释
- **figma.rb**：`whoami` 统一 unwrap（与 raw/call 返回形状一致）；SESSION_TOOLS 增加维护注释；ensure_session! 递归安全注释（poll_video 的 tries/interval 本已可配置，无需改动）
- **brief.rb**：sparse 判定改为显式字段检查（`sparse_response?`，文本命中不再误触发）；metadata 子节点 ID 复用 LayerLint 解析（`metadata_child_ids`，尾部说明文本不再干扰）；sparse 补拉增加进度输出；截图支持 `screenshot_out` 在 lib 层落地 PNG、brief 只存路径/尺寸元数据（figma-brief 脚本同步 simplification）
- **layer_lint.rb**：R2 增加同前缀重复 warn；R4/R5/R6 增加英文命名识别（mask/dim/overlay/bg/background/modal）；extract_xml 增加标签起点兜底与 <?xml?> 声明跳过
- **pixel_diff.rb**：对齐逻辑改为«先 crop 到 min 尺寸再 embed»（embed 画布永远 >= 源图，消除边界报错歧义）；结果增加 `sample_count` 与 `mismatch_pixels`；vipsheader 抽象为 `vipsheader_bin` 供 doctor 复用
- **session_diff.rb**：pair_rebuilt 按 [name,type] 建索引，配对 O(n*m) → O(n+m)
- **js_kit.rb**：hex 支持 3 位色值展开并注明仅支持 #RGB/#RRGGBB；shadow 的 catch 改为 console.warn（不再静默吞错）；bindPaint 注明仅支持 fills[0] SOLID
- **figma-doctor**：新增 vipsheader 检查项（失败附安装命令）
- **figma-write**：新增写操作确认门禁——必须显式 `--confirm=true` 才执行（v0.6 安全模型落到代码层）
- 测试新增 8 个用例（HTTP 401/500/坏 JSON、协议版本 env 覆盖、R2 重复前缀、英文命名、extract_xml 兜底、pixel_diff embed 分支与样本数字段、sparse 判定、metadata_child_ids、JS_KIT hex），全量 **81 runs 全绿**
- 顺手修复 4 处此前混入的阿拉伯字符（mcp_client/session_diff/figma-sync 注释），并建立广谱外语字符扫描习惯

## v0.6.0 — 会话快照与同步（figma-snapshot / figma-sync，人机协作安全模型）
- 新增 `lib/session_diff.rb`：快照差异引擎——按节点 ID 匹配比较 name/type/x/y/w/h/hidden（浮点容差 0.01）；未匹配节点按 (名称,类型) 配对识别«重建/重克隆»（配对后整棵子树一并消费，避免父子重复报告；子树签名多重集比较判定结构是否一致）
- 新增 `scripts/figma-snapshot.rb`：轮末快照，存 metadata XML + snapshot.json（时间戳/git commit/节点统计）到 `docs/snapshots/<nodeId>/<ts>/`，支持离线 `--file` 模式与可选截图
- 新增 `scripts/figma-sync.rb`：轮初对照，输出«人类修改报告»（新增/删除/修改/重建）；`--deep=true` 深思考开关附加«意图分析提示块»；报告末尾**强制附带安全协议**：检测到«应用到所有相关页面»类请求时先出报告请用户判断、铺展前必须询问«新建 frame（默认）还是覆盖原图»、未经确认禁止写操作、用户手动修改永不覆盖
- 新增 `test/test_session_diff.rb`（10 runs 54 assertions）；全量 67 runs 全绿；命令注册至 27 个
- 犬食演示完整闭环：快照 → 模拟手动修改（备注下移 20px）→ sync 精确检出 `y: -425 → -405（Δ+20)` → revert → sync 报告«未检测到任何变化»；演示报告存档 `docs/snapshots/demo-sync-report.md`
- SOP 新增第 8 节「会话快照与同步」

## v0.5.1 — 养宠情况 v5：figma-lint 驱动规范清理轮（0 warn、零视觉回归）
- 用 figma-lint 犬食报告驱动清理：四张学生卡片归入新建 `02_内容/学生卡片列表` 分区帧（纯分组容器 clipsContent=false）、两个弹窗页背景重新整帧 clone 同步并保持 z 序、四处默认名节点改名
- 验收双工具链：v5 截图与 v4 截图 **MD5 字节级完全一致**（零视觉回归）；figma-lint 复检 **0 error / 0 warn**（剩余 17 info 均为设计上可接受），可寻址命名 94.9%→95.9%
- Figma 版本存档 `2435016526314246192`；polish log 追加 v5 章节（含«lint 定问题→改组织→像素 diff 证明零回归»标准闭环与分区帧 clipsContent 坑）

## v0.5.0 — figma-lint：图层组织体检命令（执行报告下一阶段第 1 项落地）
- 新增 `lib/layer_lint.rb`：图层组织体检引擎——REXML 解析 get_metadata 结构树（自动裁尾部说明文本、跳过隐藏节点），R1-R8 规则（分区前缀/前缀 z 序/默认名可寻址性/弹窗背景克隆帧/浮层 z 序 error/toast 置顶/根下文本/空帧），背景装饰区默认名降级 info，弹窗浮层命名豁免 R1，strict 模式 warn→error，markdown 报告（超长名称截断）
- 新增 `scripts/figma-lint.rb`：在线模式（连 MCP）+ 离线 `--file=` 模式；存在 error 时退出码 1（CI 门禁）；注册进 `config/mcp.toml` skills（25 个命令）
- 新增 `test/test_layer_lint.rb`：20 runs 68 assertions，fixture 覆盖每条规则+干净树+strict+隐藏节点+尾部文本裁剪+离线模式；`run_tests.sh` 纳入，全量 57 runs 全绿
- 犬食：对真实页面 `809:2`（389 节点）体检——0 error / 8 warn / 17 info，报告存档 `docs/lint/lint-report-809-2.md`；warn 为真实规范偏差（4 张学生卡片缺 NN_ 分区前缀、原稿遗留默认名 Group 35863/Rectangle 19653/image 1）
- 文档：README 新增 2.6 节与目录结构更新；SOP 第 2 节加入 figma-lint；执行报告第五节标记该项已完成

## v0.4.2 — 执行报告落地：还原度底线 + 图层组织规范（经验抽象→应用）
- 新增 `docs/execution-report-还原度与图层组织-2026-12.md`：v1-v4 代价分析、14 条还原度失败模式库（F1-F14）、还原度分层模型（L1 精确/L2 语义/L3 不还原）、图层组织六模式、效果衡量指标与下一阶段建议（figma-lint / auto-layout 对比实验 / 卡片抽组件）
- 新增 `docs/layer-organization.md`：图层组织规范全文（分区数字前缀、命名即地址、帧即单元、弹窗页标准结构、z 序即 append 顺序、组件实例边界、auto-layout 优先、验收检查项）
- `docs/sop.md` 升级 v0.5：新增第 1 节「动工前门禁：参考图采样+要素对照表」、图层组织规范章节、铁律扩充至 12 条
- `lib/fidelity.rb`：FIDELITY_CHECKLIST 新增 5 条（动工前门禁、还原度分层验收、素材目检、图层组织验收、改动后存档），现共 17 条
- `lib/js_kit.rb`：新增 `FB.byName/byNameAll` 按名寻址；`test_bridge_flow.rb` 新增 3 条回归断言；全量测试 37 runs 全绿

## v0.4.1 — 养宠情况 v4：深色主题重做 + JS_KIT 阴影静默失败修复
- 设计稿按用户确认改回深色主题（贴参考图）：列表页重建（白导航栏+深色山水背景+深色卡+姓氏头像+薄荷绿宠物名+菱形等级徽章+金色币数+青绿按钮），宠物名称/等级/币数对齐参考图（RENO/谛听/焱虎/铠犬），宠物图复用本文件素材（狐灵系 `647:456`、神兽系 `36:352`/`36:312`/`36:257`）；两个弹窗页改为整帧 clone 列表页背景+50% 遮罩+参考图取色白弹窗；加币弹窗收紧底部留白（440→384）；版本 `2435003310706716530`
- **JS_KIT 修复**：`FB.shadow` 补 `blendMode:"NORMAL"`——本环境 effects 校验缺该字段整段抛错，旧代码外包 try/catch 导致阴影静默失败；参数化 (n,a,y,r)；新增 `FB.cloneInto`（跨页面克隆挂载）
- 新坑记录：宠物图按可见大小归一化（内部留白不同）、宠物图避让宠物名、★ 字符基线上移 5px、整帧 clone 当弹窗背景；构建脚本归档 `docs/js/v4-rebuild-list.js` / `v4-rebuild-modals.js`；polish log 追加 v4 章节

## v0.3.4 — 加币弹窗 v3：toast 内嵌弹窗页、弹窗按新参考图精修
- toast「输入值为空」从独立帧改为内嵌在加币弹窗页上方；弹窗重做（大标题/居中信息行/输入框分隔线+币后缀/琥珀快捷档/深绿确认）；更换页标题还原「宠物领养」
- JS_KIT 新增 FB.centerText（async 居中文字，防再踩未 await 的坑）；文档追加 polish-log v3

## v0.4.0 — 流程优化：把实战经验固化进 bridge
- 新增 `lib/js_kit.rb`（JS_KIT）：figma-write `--with_kit=1` 自动注入——字体回退、相对坐标校正、实例文字遮盖、变量绑定、宠物素材查找，全部来自 debug log
- 新增 `lib/brief.rb` + `figma-brief`：一条命令产出 design-to-code brief（sparse 补拉/tokens/code_connect/截图落地/资产清单）
- 新增 `figma-version`（save_file_version 存档）、`figma-doctor`（环境自检，--ping 含 MCP 握手）
- figma-write 支持 `--code_file` 外部 JS
- 新增 `docs/sop.md` 标准工作流 + 8 条铁律；新增 `test/test_bridge_flow.rb`；测试 37 runs 全绿

## v0.3.3 — 按参考图打磨「养宠情况」v2
- 文件 `vHbPOtgfVGZVSShzW8U6pk` 页面 `809:2` 重做为浅色主题（parchment 底绑定变量 + 白卡阴影 + 亮绿按钮），6 帧全部贴近参考图，版本 `2434969436309615582`
- 新增 `docs/polish-log-养宠情况-v2.md`：逐帧对照表、变量绑定三种失败姿势与正确姿势、宠物图三轮筛选、坐标铁律、v3 待办清单

## v0.3.2 — 实测调试详细记录
- 新增 `docs/debug-log-养宠情况-2026-12.md`：分阶段记录素材盘点、7 次失败的完整报错与根因（字体不可加载/64KB 返回上限/60s budget、await 语法、\n 转义、实例内文字不可删改、父子坐标双重偏移、素材误选波纹图）、修复手法与 8 条待修细节清单

## v0.3.1 — 实战：为星萌宠文件新增「养宠情况」设计
- 在目标文件 `vHbPOtgfVGZVSShzW8U6pk` 新建页面「08_养宠情况（新增）」，6 个画稿全部复用文件内原素材（背景/宠物立绘/金币/等级图标/弹窗装饰）与星动力UI token，版本已存档
- 详细过程、nodeId 对照表与踩坑结论见 `docs/practice-养宠情况.md`（字体不可猜、父子坐标偏移、实例内文字遮盖替换、素材需按渲染效果挑选）

## v0.3.0 — 还原度与 TOML 配置化
- 配置从 `config/mcp.json` 迁移到 `config/mcp.toml`（对齐 Codex `config.toml` 的 `[mcp_servers.figma]` 写法），依赖纯 Ruby gem `toml-rb`（`gem install --user-install toml-rb`）
- 新增 `lib/pixel_diff.rb`：用系统 vips CLI 做像素 diff（自动缩放对齐 → float subtract → 掩码统计不一致占比 → 热力图），中间结果用 `.v` 格式防裁剪
- 新增命令 `figma-diff`（单图对比）与 `figma-verify`（多断点/多状态截图 + diff + markdown 验收报告）
- 新增 `lib/fidelity.rb`：FIDELITY_CHECKLIST（蒸馏自 Figma 官方 figma-design-to-code/figma-use skill 与 OpenAI Codex 前端工作流），figma-design-to-code 的 brief 与验收报告共用
- `figma-design-to-code` 升级：调用带 `skillNames="figma-design-to-code"`；检测 sparse 响应后按子节点批量补拉高保真上下文
- 新增 `test/test_config.rb`、`test/test_pixel_diff.rb`；`test_scripts.rb` 增加 ARGS 防 freeze 回归；全部 30+ 用例通过
- 新增 `docs/research-notes.md`（调研过程与结论、踩坑记录）

## v0.2.0 — 能力全开
- 新增 9 个命令：figma-new-file / figma-gen-image / figma-gen-icon / figma-diagram / figma-export-video / figma-weave / figma-shaders / figma-plugins / figma-skill
- `lib/figma.rb` 新增 30+ 方法，覆盖全部 60 个 connector 工具（含 weave_*、shader 库、generative plugin 库、custom skill、export_video 轮询）
- weave 未绑定时输出绑定引导；付费调用（AI credits / Weave credits）脚本内标注并在 run 前报价确认（ack_cost）
- 实战演示文件：https://www.figma.com/design/eiTf4wWE40s1ob75mWv3WW（可删）

## v0.1.0 — 初始版本
- `bin/ruby-figma` 统一 CLI、`lib/`（MCP client / URL 解析 / session / args）、10 个基础命令、mock MCP server 端到端测试
