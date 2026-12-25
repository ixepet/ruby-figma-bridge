# ruby-figma-bridge — A Figma MCP Ruby Bridge Toolkit

[![Gem Version](https://img.shields.io/gem/v/ruby-figma-bridge?logo=rubygems&label=ruby-figma-bridge)](https://rubygems.org/gems/ruby-figma-bridge)
[![Gem Downloads](https://img.shields.io/gem/dt/ruby-figma-bridge)](https://rubygems.org/gems/ruby-figma-bridge)
[![CI](https://github.com/ixepet/ruby-figma-bridge/actions/workflows/ci.yml/badge.svg)](https://github.com/ixepet/ruby-figma-bridge/actions/workflows/ci.yml)
[![License: BSD-3-Clause](https://img.shields.io/badge/license-BSD--3--Clause-blue.svg)](LICENSE)

> Goal: replicate how Claude Code / Codex operate Figma, and bake that logic into a reusable
> set of local Ruby scripts, closing the gap between Figma MCP and local CLI workflows,
> scripted processes, and fidelity verification — so that **weaker models (limited vision or
> context orchestration) can still ship pixel-faithful designs**.

## Installation

### Install from RubyGems

```bash
gem install ruby-figma-bridge
ruby-figma-bridge doctor
```
If you installed with `gem install --user-install` and the command isn't found, add the user gem
bin dir to PATH (standard RubyGems behavior, not gem-specific):
`export PATH="$HOME/.gem/ruby/$(ruby -e 'print RbConfig::CONFIG["ruby_version"]')/bin:$PATH"`

### Install from source

```bash
git clone https://github.com/ixepet/ruby-figma-bridge.git
cd ruby-figma-bridge
gem build ruby-figma-bridge.gemspec
gem install --local ./ruby-figma-bridge-*.gem
```

### Run directly from source (no install)

```bash
./bin/ruby-figma-bridge doctor
./bin/ruby-figma-bridge list
```

### Install the Skill into an agent directory

```bash
ruby-figma-bridge skill export --to=~/.claude/skills/ruby-figma-bridge
# or
ruby-figma-bridge skill export --to=.agents/skills/ruby-figma-bridge
```

## Quick Start

```bash
# 1. Environment self-check (config, token, vips/chunky_png, MCP handshake)
ruby-figma-bridge doctor --json

# 2. Configuration (the first run prompts you to create it)
#    Project-level: ./.ruby-figma-bridge/mcp.toml
#    User-level: ~/.config/ruby-figma-bridge/mcp.toml
#    Reference: config/mcp.example.toml

# 3. Open a session (per-frame state; several frames per file are tracked independently)
ruby-figma-bridge state --init "https://www.figma.com/design/KEY/F?node-id=1-2" --goal="login card"

# 4. Generate the design brief (auto-records into the session)
ruby-figma-bridge brief "https://www.figma.com/design/KEY/F?node-id=1-2" --out_dir=brief-out --session=true

# 5. After implementing locally, run one round: diff → region attribution → recipe draft
ruby-figma-bridge run --render=render.png

# 6. Ask the tool where you are / what's next (three-line distill for weak models)
ruby-figma-bridge state --distill=true

# Layer organization lint (CI gate)
ruby-figma-bridge lint "https://www.figma.com/design/KEY/F?node-id=1-2"
```

## 1. How Competitors Operate Figma (Research Findings)

### Claude Code
- **Register an MCP server** (pick one; the configuration persists)
  ```bash
  claude mcp add --transport http figma https://mcp.figma.com/mcp            # Remote (OAuth browser login)
  claude mcp add --transport http figma-desktop http://127.0.0.1:3845/mcp   # Local desktop (enable the MCP server in Dev Mode)
  ```
- **Official Figma skills codify the workflow**: `figma-design-to-code` (must be loaded before calling
  `get_design_context`), `figma-use` (write operations via `use_figma`), `figma-code-connect`, `figma-create-new-file`.
- **Typical design-to-code loop**: paste a node link → `get_design_context` (reference code + screenshot + asset URLs,
  Code Connect by default) + `get_variable_defs` (design tokens) + `get_code_connect_map` (mapped components must
  reuse their code implementation) → adapt to the project's existing components/tokens → `download_assets` to pull
  assets into the local project → visual comparison against the design screenshot in a browser → iterate.
- **Hard rules**: URLs are auto-parsed into fileKey/nodeId (`node-id=1-2` → `1:2`; branch links take the branchKey;
  `/make/` links default to node `0:1`); large nodes return metadata only by default — code requires `forceCode`;
  Figma ephemeral asset URLs must never be written into code; screenshots exclude nothing by default.

### Codex
- **Registration** (`~/.codex/config.toml`, equivalent to Claude's setup)
  ```toml
  [mcp_servers.figma]
  url = "https://mcp.figma.com/mcp"
  bearer_token_env_var = "FIGMA_OAUTH_TOKEN"
  http_headers = { "X-Figma-Region" = "us-east-1" }
  ```
  Or `codex mcp add figma --url https://mcp.figma.com/mcp`, then `codex mcp login figma` to complete OAuth.
- Shares the **same Figma MCP tools and skills** with Claude Code; additionally, Codex↔Figma has official
  two-way integration (design-to-code / code-to-design).
- **Code Connect**: write local `.figma.ts` template files and publish them with `npx figma connect publish`;
  on the agent side, `get_code_connect_suggestions` → **human confirmation** → `send_code_connect_mappings` to save the mappings.

### Shared operating logic (i.e., "their way")
1. **JSON-RPC 2.0 calls over MCP HTTP(SSE)**; servers are registered in config files — configure once, use for a long time;
2. **URL-driven targeting**: fileKey + nodeId locate a node precisely (the desktop server follows the current selection instead);
3. **Skills codify the call order and checks** (load guidance first, then call tools; assets must land locally; compare screenshots after implementation);
4. **Fetch the full design context in one pass**: structured reference code + screenshot + variable tokens + Code Connect mappings + asset download URLs + interaction/motion context;
5. **Two-way loop**: design→code (the flow above), code→design (`html_to_figma` / `send_code_to_figma`), comment review, and version saving.

## 2. Current State and Gap Analysis

**Status quo**: Figma MCP exposes 60 tools that must be called one by one with hand-assembled parameters.

**Existing capabilities (some already ahead of competitors)**: two-way read/write — `use_figma` (Plugin API writes to Figma),
`html_to_figma`, `send_code_to_figma` (three import modes: git/github/upload), `generate_figma_design` (web capture into Figma);
comment read/write and resolve, version saving via `save_file_version`, branching via `create_branch`, libraries and guidelines,
`get_interaction_context` / `get_motion_context` (interaction and motion context), weave workflows, generative plugins and shaders.

**Gaps (what this toolkit fills)**:

| Gap | Competitor approach | This toolkit's answer |
|---|---|---|
| Tool parameters hand-assembled on every call; no configurable MCP client | Register once via `config.toml` / `.mcp.json` / `claude mcp add` | `config/mcp.toml` + `lib/mcp_client.rb` (standard MCP Streamable-HTTP client) |
| URLs require manual parsing of fileKey/nodeId | Built-in parsing rules (incl. branch/make) | `lib/figma_url.rb` (rules match the official docs, with unit tests) |
| sessionId must be threaded through every call by hand | Server-side session management | `FigmaSession` equivalent: `create_session` once, auto-injected into all file-scoped tools (`lib/figma.rb`) |
| Ephemeral URLs/screenshots returned by the server cannot be saved directly | A local CLI can simply curl them to disk | Screenshots force `enableBase64Response` and decode to local PNGs; the assets script turns ephemeral URLs into curl commands |
| Call order lives in memory; easy to miss tokens/code-connect/assets | Skills enforce the flow | Each `scripts/*.rb` command = one skill's full workflow (the design-to-code main flow pulls all 5 context types in one pass) |
| Assets are hard to land in the project directory | `download_assets` + local save | `figma-assets.rb` collects download URLs and generates batch curl commands |

## 3. Directory Structure

```
figma-bridge/
├── bin/
│   ├── ruby-figma-bridge                # ★ New CLI entry point (v0.8+): ruby-figma-bridge <subcommand> [url] [--key=value ...]
│   └── figma                       # [DEPRECATED] Compatibility shim, forwards to ruby-figma-bridge
├── run_tests.sh                    # minitest suite (Ruby 2.6.10)
├── run_specs.sh                    # ★ RSpec suite (rbenv Ruby 4.0.9)
├── Gemfile                         # ★ gem dependency declarations (Phase 4 prep)
├── config/
│   ├── mcp.toml                  # Local config (legacy location, backward compatible; prefer ./.ruby-figma-bridge/mcp.toml)
│   └── mcp.example.toml          # ★ Example config (shipped with the gem, documents all fields, contains no real tokens)
├── lib/
│   ├── figma_bridge.rb             # Unified entry point: require "figma_bridge"
│   └── figma_bridge/
│       ├── version.rb              # gem version number
│       ├── cli.rb                  # ★ CLI subcommand dispatch (short name → script mapping)
│       ├── config.rb               # ★ Multi-level config lookup (--config > ENV > ./.ruby-figma-bridge/ > ~/.config/ > legacy fallback)
│       ├── mcp_client.rb           # MCP Streamable-HTTP client (JSON-RPC + SSE + Mcp-Session-Id + Bearer; proxy-aware)
│       ├── rest_client.rb          # ★ Figma REST API direct read (PAT via X-Figma-Token, 429 backoff, proxy, sandboxed downloads)
│       ├── figma_url.rb            # Official URL parsing rules (fileKey/nodeId/branch/make)
│       ├── args.rb                 # Command-line argument parsing (bare arg = url; --key=value overrides ARGS keys; values auto-parsed as JSON)
│       ├── util.rb                 # Extract base64 from MCP responses / collect download URLs / download_file (redirect-following, dir sandbox)
│       ├── design_format.rb        # ★ Token-lean design-data output (json/yaml/tree; CSS-aligned keys, globalVars dedup) — borrowed from Framelink
│       ├── fidelity.rb             # ★ Fidelity rule checklist FIDELITY_CHECKLIST (official skill + Codex workflow + distilled from v1-v4 hands-on practice)
│       ├── layer_lint.rb           # ★ Layer organization lint engine (rules R1-R10; executable form of docs/layer-organization.md)
│       ├── session_diff.rb         # ★ Session snapshot diff engine (detects human modifications; core of figma-sync)
│       ├── pixel_diff.rb           # ★ Pixel-diff compatibility facade (dual drivers: auto/vips/chunky_png)
│       ├── batch_diff.rb           # ★ Directory-level batch comparison + HTML/JSON reports + baseline update (reg-cli style)
│       ├── diff_regions.rb         # ★ Connected-component segmentation of the mismatch mask (8-neighbor BFS + merge + rank)
│       ├── diff_classify.rb        # ★ Region → text attribution: missing/extra/offset(dx,dy)/color(#hex→#hex)/text_edge for weak-vision models
│       ├── session_state.rb        # ★ Session state file (.ruby-figma-bridge/session.json): six-phase machine + journal compaction (Spec Kit / LangGraph / OpenHands style)
│       ├── image_diff/             # ★ Diff drivers: driver/selector/vips_driver/chunky_png_driver (perceptual YIQ + AA detection in chunky_png)
│       ├── brief.rb                # Brief generation logic
│       ├── js_kit.rb               # ★ Figma Plugin API JS toolkit (injected for write operations)
│       └── figma.rb                # High-level client: auto session + 60 tool methods + TOML config + connection error hints
├── scripts/                        # Each script = one official skill / one common workflow (you can also edit ARGS and run ruby scripts/xxx.rb directly)
│   ├── figma-pages.rb              # List top-level pages (get_metadata without nodeId)
│   ├── figma-inspect.rb            # Node structure tree, drill down into child nodes
│   ├── figma-design-to-code.rb     # ★ Main flow: skillNames + sparse re-fetch + design_context + tokens + code_connect + screenshot → brief (incl. checklist)
│   ├── figma-tokens.rb             # Export design tokens (flat table, convertible to tokens.css/json)
│   ├── figma-assets.rb             # Download node assets (exported images / raw bitmaps / SVGs), generate curl commands or --download=true to save locally
│   ├── figma-fetch.rb              # ★ REST direct read with a PAT (nodes/meta/styles/components/variables/images; --output_format=json|yaml|tree; no MCP quota)
│   ├── figma-screenshot.rb         # High-res screenshot (base64 → local PNG), for post-implementation visual comparison
│   ├── figma-comments.rb           # Fetch comments / filter by node / mark as resolved
│   ├── figma-code-connect.rb       # Code Connect: existing mappings / suggestions / save (mirrors figma-code-connect)
│   ├── figma-write.rb              # use_figma write-operation template (mirrors figma-use)
│   ├── figma-sync-code.rb          # Code → Figma: html_to_figma converts self-contained HTML into layers
│   ├── figma-new-file.rb           # Create a new file (planKey auto-selected from whoami)
│   ├── figma-gen-image.rb          # ★ AI text-to-image into a file (consumes Figma AI credits)
│   ├── figma-gen-icon.rb           # ★ AI text-to-vector icon/illustration (credits), auto-extracts the SVG asset
│   ├── figma-diagram.rb            # Mermaid → FigJam diagram (can auto-create a board)
│   ├── figma-export-video.rb       # Animated keyframes → MP4, auto-polls the jobId
│   ├── figma-weave.rb              # ★ Weave full suite: tools / models / workflows / reports (paid runs require --ack_cost confirmation)
│   ├── figma-shaders.rb            # Shader library management (fill/effect)
│   ├── figma-plugins.rb            # Generative plugin library management
│   ├── figma-skill.rb              # Create a personal Custom Skill (preview first, confirm with --yes)
│   ├── figma-diff.rb               # ★ Pixel diff: single pair or batch dirs; --json emits top_regions text attribution (--regions/--crops)
│   ├── figma-state.rb              # ★ Orchestration external memory: where am I / what's next (--init/--phase/--reset/--distill)
│   ├── figma-run.rb                # ★ One-shot round pipeline: diff → attribution → recipe draft → auto phase advance (writes still gated by --confirm)
│   ├── figma-verify.rb             # ★ Fidelity acceptance pipeline: multi-breakpoint screenshots + per-breakpoint diff + markdown acceptance report
│   ├── figma-lint.rb               # ★ Layer organization lint: rules R1-R10 check the structure tree, markdown report, exit code 1 on error (CI gate)
│   ├── figma-snapshot.rb           # ★ End-of-round snapshot: metadata + timestamp + git commit → docs/snapshots/
│   └── figma-sync.rb               # ★ Start-of-round comparison: outputs a "Human Modification Report", --deep deep-thinking switch, enforced safety protocol (never overwrite user modifications)
├── test/                           # minitest: 10 files, 103 runs
│   ├── test_url.rb / test_args.rb / test_mcp_client.rb / test_config.rb / test_config_lookup.rb / test_pixel_diff.rb / test_bridge_flow.rb / test_layer_lint.rb / test_session_diff.rb / test_scripts.rb
├── spec/                           # ★ RSpec: 7 files, 105 examples (Phase 3)
│   ├── spec_helper.rb / args_spec.rb / figma_url_spec.rb / layer_lint_spec.rb / session_diff_spec.rb / mcp_client_spec.rb / pixel_diff_spec.rb / config_spec.rb / image_diff_selector_spec.rb / chunky_png_driver_spec.rb / vips_driver_spec.rb
├── docs/research-notes.md          # Research process, CC/Codex fidelity conclusions, pitfall notes
├── docs/sop.md                     # ★ Standard workflow v0.5 (pre-work sampling gate + layer organization spec + 12 iron rules)
├── docs/layer-organization.md      # ★ Layer organization spec (rule source for figma-lint)
├── docs/html-to-figma.md           # ★ html_to_figma pre-render pipeline + layout rules (field-measured)
├── docs/node-ecosystem-borrowing.md # ★ v0.13.0 research log: Framelink/pixelmatch/reg-cli/FigmaToCode comparison & adopted ideas (bilingual)
├── docs/context-orchestration.md   # ★ v0.15–v0.16 research + design: session state, run pipeline, budget (bilingual)
├── docs/execution-report-*.md      # ★ Experience distillation and application execution report (fidelity baseline + layer organization)
├── docs/lint/                      # figma-lint dogfood reports and metadata archive
├── docs/snapshots/                 # ★ Session snapshots (figma-snapshot output) and sync demo report
└── CHANGELOG.md
```

## 4. Usage

**0. Dependencies**: Ruby ≥ 2.6; the pure-Ruby gems `toml-rb` and `chunky_png`
(`gem install --user-install toml-rb chunky_png`; the former parses the TOML config, the latter is the fallback pixel-diff driver);
pixel diff prefers the system **vips CLI** (libvips 8.x, e.g. `/opt/homebrew/bin/vips`, no ruby-vips gem needed) and automatically
falls back to chunky_png when vips is missing — vips is no longer a hard requirement; everything else relies on the standard library only.

**1. Choose a server mode** (set `use_remote` in `config/mcp.toml`):
- Local desktop (recommended, no token needed): open the file in the Figma desktop app → Dev Mode (`Shift+D`) → enable the **desktop MCP server** in the right sidebar (`http://127.0.0.1:3845/mcp`), with `use_remote = false`;
- Remote: `use_remote = true`, and `export FIGMA_OAUTH_TOKEN=...` (equivalent to Codex's `bearer_token_env_var`);
  a Figma **personal access token** (`figd_*`) needs no extra setup — the `figd_` prefix is auto-detected
  and sent via the `X-Figma-Token` header the remote MCP expects; force the style with `auth_header = "bearer" | "x-figma-token" | "none"`;
- Or override directly with `export FIGMA_MCP_URL=https://mcp.figma.com/mcp`.

**Recommended auth strategy (in order)**:
1. **Remote OAuth (the only remote path)**: remote `mcp.figma.com/mcp` accepts **OAuth access tokens only**
   (scope `mcp:connect`). If you already completed Figma remote OAuth via Claude Code
   (`claude mcp add --transport http figma https://mcp.figma.com/mcp` + browser login) or Codex
   (`codex mcp login figma`), reuse that **OAuth access token** (not a PAT): point
   `bearer_token_env_var` at an env var holding it and keep `auth_header = "bearer"` (or `"auto"`).
   Measured 2026-12-21: a `figd_*` PAT returns 401 against the remote MCP **even when sent via
   `X-Figma-Token`** — the `WWW-Authenticate` response explicitly demands OAuth.
2. **Local desktop (zero-token fallback)**: when remote OAuth is unavailable in your client environment,
   enable the desktop MCP server button (Figma desktop → Dev Mode → right sidebar) and use
   `use_remote = false` — normally no token at all, it reuses the desktop app's login session.
3. **`figd_*` PATs**: valid for the Figma **REST API** (verify with `GET /v1/me` + `X-Figma-Token`);
   `auth_header = "x-figma-token"` routes the token that way for endpoints that accept it.

Token hygiene: keep the token in a `chmod 600` file (e.g. `~/.config/ruby-figma-bridge/oauth_token`) and
inject it at call time (`export FIGMA_OAUTH_TOKEN=$(cat ...)`), so it never lands in chat logs or shell history.

**Local Dev Mode MCP vs remote MCP — two different toolsets (complementary, not a priority order)**:

| | Local Dev Mode (`127.0.0.1:3845`) | Remote (`mcp.figma.com/mcp`) |
|---|---|---|
| Tool count | ~10 | 60 |
| Representative tools | `get_design_context`, `get_code`, `get_image`, `get_screenshot`, `get_metadata`, `get_figjam`, `get_variable_defs`, `get_motion_context`, code-connect suite | `whoami`, `use_figma`, `html_to_figma`, `create_new_file`, `save_file_version`, `weave_*` |
| Data scope | the file currently open in the desktop app | any cloud file |
| Auth | `figd_*` PAT via `X-Figma-Token` (verified) or OAuth | OAuth access token only (`mcp:connect`) |
| Rate limit | none from the remote quota | remote per-seat quota (Starter ≈ 20/month) |
| Best for | read-side design-to-code: brief / lint / screenshot / diff | file creation, writes, component building |

So read workflows can run fully locally with a PAT (no remote quota burn); write workflows need the
remote endpoint. The local server is single-session: let the CLI handshake first (don't curl-probe
before it) and check it is up with `lsof -iTCP:3845 -sTCP:LISTEN` (the port disappears when the
desktop app quits or the file closes).

**2. Run commands** (v0.8+ recommends the new CLI `bin/ruby-figma-bridge` with short subcommands; the old `bin/ruby-figma` still works but prints a deprecation warning):
```bash
# New CLI (v0.8+)
./bin/ruby-figma-bridge list                 # List all commands
./bin/ruby-figma-bridge doctor --ping=true   # Environment self-check
./bin/ruby-figma-bridge brief "...?node-id=1-2" --out_dir=brief-out   # ★ Design brief
./bin/ruby-figma-bridge lint "...?node-id=1-2" --out=lint.md          # Layer organization lint
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --out=diff.png  # Pixel diff (auto dual drivers; --driver/--max-pixels available)
./bin/ruby-figma-bridge measure --design=a.png --render=b.png --targets_file=targets.json --json=true  # Batch bbox measurement
./bin/ruby-figma-bridge write "..." --code_file=fix.js --with_kit=1 --confirm=true  # Write operation (confirmation gate)
./bin/ruby-figma-bridge version "..." --title="v2" --description="..."  # Save a version
./bin/ruby-figma-bridge snapshot "...?node-id=1-2"                     # End-of-round snapshot
./bin/ruby-figma-bridge sync "...?node-id=1-2" --deep=true             # Start-of-round diff sync

# Full script names also supported (backward compatibility)
./bin/ruby-figma-bridge figma-doctor --ping=true
./bin/ruby-figma-bridge figma-pages "https://www.figma.com/design/<fileKey>/<name>"

# Legacy entry (deprecated, prints a warning then forwards)
ruby bin/figma figma-doctor --ping=true
```
Argument rules: the first bare argument = url; `--key=value` overrides the ARGS keys in the script (`-` is converted to `_`, values are auto-detected as numbers/booleans/JSON).

**Migrating from bin/figma to bin/ruby-figma-bridge** (v0.8):
| Old usage | New usage |
|---|---|
| `ruby bin/figma figma-doctor` | `./bin/ruby-figma-bridge doctor` |
| `ruby bin/figma figma-brief <url>` | `./bin/ruby-figma-bridge brief <url>` |
| `ruby bin/figma figma-lint <url>` | `./bin/ruby-figma-bridge lint <url>` |
| `ruby bin/figma figma-diff --design=a --render=b` | `./bin/ruby-figma-bridge diff --design=a --render=b` |
| `ruby bin/figma figma-write <url> --confirm=true` | `./bin/ruby-figma-bridge write <url> --confirm=true` |
| `ruby bin/figma figma-version <url>` | `./bin/ruby-figma-bridge version <url>` |
| `ruby bin/figma figma-snapshot <url>` | `./bin/ruby-figma-bridge snapshot <url>` |
| `ruby bin/figma figma-sync <url>` | `./bin/ruby-figma-bridge sync <url>` |
| `ruby bin/figma list` | `./bin/ruby-figma-bridge list` |
Commands without a short-name mapping (e.g. `figma-pages`, `figma-tokens`) can still be invoked by full script name: `./bin/ruby-figma-bridge figma-pages <url>`.

**2.5 Design fidelity loop** (mirrors the Codex loop "screenshot → code → Playwright multi-viewport comparison → iterate"):
```bash
./bin/ruby-figma-bridge brief "...?node-id=1-2" --out_dir=brief-out   # ★ One command produces the dev brief (design.png/asset-urls.txt/brief.json)
# ... implement with project components/tokens per the FIDELITY_CHECKLIST in the brief ...
./bin/ruby-figma-bridge figma-screenshot "...?node-id=1-2" --out=design.png # Save the design screenshot locally
# Run a local server, capture render.png via browser/Playwright (one shot per breakpoint)
./bin/ruby-figma-bridge diff --design=design.png --render=render.png --out=diff.png   # Single-image pixel diff + heatmap (vips preferred, chunky_png fallback)
# Or run multi-breakpoint acceptance in one pass and generate a markdown report:
./bin/ruby-figma-bridge figma-verify "..." --node_ids="1-2,5-6" --renders="desktop.png,mobile.png" --out=verify-report.md
# Fix per the report and heatmap, then rerun until the mismatched-pixel ratio approaches 0
./bin/ruby-figma-bridge write "..." --code_file=fix.js --with_kit=1 --description="修复" --confirm=true  # Modify the design (JS_KIT injected); write operations require the confirmation gate
./bin/ruby-figma-bridge version "..." --title="v2" --description="..."                # Save a version
./bin/ruby-figma-bridge doctor --ping=true                                          # Environment self-check (incl. vips/vipsheader/chunky_png/image_diff/config/MCP handshake)
```
**2.6 Layer organization lint** (the executable form of the `docs/layer-organization.md` spec, added in v0.5):
```bash
./bin/ruby-figma-bridge lint "...?node-id=809-2" --out=lint.md     # Lint the structure tree over MCP (R1-R10)
./bin/ruby-figma-bridge lint --file=meta.xml --out=lint.md         # Offline mode: lint a saved metadata XML
./bin/ruby-figma-bridge lint --file=meta.xml --strict=true         # CI gate: warnings escalated to errors, exit code 1 on any error
# Dogfood report: docs/lint/lint-report-809-2.md
```
**2.6.1 Batch measure and write preflight** (v0.16.6 robustness patch):
```bash
./bin/ruby-figma-bridge measure --design=design.png --render=render.png \
  --targets_json='[{"name":"icon","x":0,"y":0,"w":32,"h":32}]' --json=true
```
- `measure` clips partial bboxes to the canvas and retains `requested_bbox` / `clipped`; fully outside targets are listed in `skipped[]`. If every target is outside, JSON is still emitted but the command exits 1.
- Metadata targets preserve request order, include the root, and fail on missing IDs/geometry. Rotation is rejected only when metadata actually contains a nonzero `rotation`; if the connector omits that attribute, use `--targets_json` with a measured AABB instead of assuming the node is unrotated.
- Recipe schema v1/v2 remain supported. `layoutSizingHorizontal/Vertical` use `FIXED/HUG/FILL`; legacy `AUTO` is accepted only as an alias for `HUG`. `primaryAxisSizingMode/counterAxisSizingMode` separately use `FIXED/AUTO`.
- `use_figma` rejects code over 50,000 UTF-8 characters before connecting; it never truncates silently. Invalid, nonfinite, or out-of-range diff metrics produce `BLOCKED`, and threshold passage is not a claim of pixel-perfect fidelity—visual and fidelity-checklist review is still required.

**2.7 Session snapshot & sync** (v0.6, human-AI collaboration safety model, SOP section 8):
```bash
./bin/ruby-figma-bridge snapshot "...?node-id=809-2"                 # End of round: save a snapshot to docs/snapshots/
./bin/ruby-figma-bridge sync "...?node-id=809-2" --deep=true --out=sync.md  # Start of round: output a "Human Modification Report"
# Safety protocol (mandatory in the report): when a request like "Apply to all relevant pages" is detected, output a report first and let the user decide;
# Before rolling out, always ask "create a new frame (default) or overwrite the original"; write operations are forbidden without confirmation; user modifications are never overwritten
```
The standard SOP lives in `docs/sop.md` (v0.5: pre-work sampling gate + layer organization spec + 12 iron rules + session snapshot sync); the fidelity checklist is in `lib/fidelity.rb`, the layer organization spec in `docs/layer-organization.md`, the distilled experience in `docs/execution-report-*.md`, the research findings in `docs/research-notes.md`, and the hands-on logs in `docs/debug-log-…` and `docs/polish-log-…`.

**3. Tests** (two suites in parallel):
```bash
./run_tests.sh    # minitest suite (system Ruby 2.6.10): 10 files, all green
./run_specs.sh    # RSpec suite (rbenv Ruby 4.0.9)
```
- **minitest** (`test/`): runs on the system Ruby 2.6.10, covering config, pixel diff, script integrity, MCP end-to-end flows, etc.
- **RSpec** (`spec/`): runs on rbenv Ruby 4.0.9 (RSpec 3.13), covering args/figma_url/layer_lint/session_diff/mcp_client/pixel_diff/config plus the image_diff driver suites (selector / vips / chunky_png / consistency); vips-only examples skip when vips is unavailable, chunky examples skip when the gem is missing
- The codebase stays compatible with both Ruby versions (all green on both 2.6.10 and 4.0.9)

**Maintenance notes**:
- `SESSION_TOOLS` in `lib/figma_bridge/figma.rb` is a hard-coded list — when Figma MCP adds new file-scoped tools it must be updated in sync, otherwise those calls will not carry the sessionId automatically;
- `figma-write` has a write-confirmation gate: it only executes with an explicit `--confirm=true` (v0.6 safety model), signifying the user has confirmed this write;
- The protocol version in `lib/figma_bridge/mcp_client.rb` defaults to `2025-06-18` and can be overridden with the `MCP_PROTOCOL_VERSION` environment variable; SSE responses are currently handled as a single JSON-RPC response (see the code comments).

**2.8 v0.13.0 — capabilities borrowed from the Node ecosystem** (research-driven: Framelink / pixelmatch / reg-cli / FigmaToCode):
```bash
# REST direct read — a PAT is enough; no OAuth, no desktop app, no MCP quota consumed
./bin/ruby-figma-bridge fetch "...?node-id=1-2" --what=nodes --output_format=tree   # token-lean (globalVars dedup)
./bin/ruby-figma-bridge fetch "<url>" --what=images --download=true --out_dir=src/assets --scale=2
FIGMA_API_KEY=figd_xxx ruby-figma-bridge fetch --file_key=K --what=meta --depth=2   # file-level queries

# Diff upgrades (chunky_png driver; vips keeps the bandmean baseline)
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --metric=perceptual \
    --diff_style=annotated --out=diff.png          # YIQ perceptual + anti-alias ignoring + red/yellow add-vs-remove
./bin/ruby-figma-bridge diff --actual=shots --expected=baselines --diff_dir=diffs \
    --threshold_rate=0.1 --report=report.html --json_report=reg.json   # batch mode + HTML report (exit 2 on failures)
./bin/ruby-figma-bridge diff --actual=shots --expected=baselines --update_baseline=true  # accept new baselines

# Assets: download straight to disk instead of emitting curl commands
./bin/ruby-figma-bridge brief "<url>" --responsive=true    # groups "Catalog @ 360 / @ 768" responsive frame variants
```
Config additions: `[mcp_servers.figma] proxy = "env" | "none" | "<url>"` (HTTP_PROXY/HTTPS_PROXY/NO_PROXY respected by default);
`[figma] api_key_env` / `api_key` for the REST channel.

**2.9 v0.14.0 — region-aware diff (pixels → text for weak-vision models)**:
```bash
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --json
# top_regions now carries real per-region attribution, e.g.:
#   #1 color   bbox 120,20 50x40  "当前均色 #3CC85A，目标 #F0503C（色差 218.4）" → set_fill
#   #2 offset  bbox 20,20 6x60    "整体右移 6px（渲染相对设计），检查 margin/padding" → move
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --crops=diff-crops   # + per-region design/render/diff crops
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --regions=false      # skip clustering (old behavior)
```
The chunky_png driver records the mismatch mask inside its existing loop (bandmean & perceptual);
connected components are merged/ranked, then classified missing/extra → offset (exact dx,dy) →
color (hex pair) → text_edge. `DiffAttribution`'s previously dead `regions` branch is now live.

**2.10 v0.15.0 — orchestration scaffolding (for models weak at context management)**:
```bash
./bin/ruby-figma-bridge state --init "<url>" --goal="实现登录卡片"   # create .ruby-figma-bridge/session.json
./bin/ruby-figma-bridge state            # where am I: phase + next_action command strings
./bin/ruby-figma-bridge run --render=render.png                     # one round: diff → attribution → recipe draft → phase advance
./bin/ruby-figma-bridge run --render=render.png --refresh=true      # re-pull the design screenshot via MCP before diffing
./bin/ruby-figma-bridge state --distill=true                        # three lines: goal / status / next step
./bin/ruby-figma-bridge fetch "<url>" --output_format=tree --budget=1200   # rank-then-fit context budget
```
Six-phase machine `brief → implement → diff → fix → verify → archive`; `figma-diff`/`figma-brief`
auto-update an existing session; rounds beyond 20 fold into a rule-based `journal_memory`
(goal/progress/todos, no LLM). Recipe drafts use `TODO:bbox(…)` targets — naming is addressing,
the model fills them in; writes still require `--confirm=true`.

**2.11 v0.16.0 — multi-node sessions (per-frame state + index)**:
```bash
./bin/ruby-figma-bridge state --all                    # every frame's progress in one table
./bin/ruby-figma-bridge state --init "<url>?node-id=5-6" --goal="设置页"   # sessions/<file>__5-6.json + index
./bin/ruby-figma-bridge state --node=5-6               # select; URL-carrying commands auto-route
./bin/ruby-figma-bridge state --migrate                # legacy single session → new layout
```
Seven-level `resolve` (explicit > URL > --node > sole > default > legacy > nil); index self-heals
from corrupt backups; `run` round dirs are node-isolated; `brief` refuses cross-node progress writes.
Since v0.16.1: session/index writes are atomic (tmp+rename) and index read-modify-write holds a
flock; `state`/`run` emit `session_resolution` (resolved_by + candidates) and warn in
`--distill`/`next_action` on non-exact hits — no stderr reading required.

## 5. The Full Landscape of Figma's Open Capabilities and How to Exploit Them (added in v0.2)

Beyond reading designs and converting to/from code, Figma MCP also exposes the capabilities below — all wrapped in `lib/figma.rb` with matching scripts:

| Capability | Tool | Script | Notes |
|---|---|---|---|
| Text-to-image into a file | `generate_image` | `figma-gen-image` | Paid, consumes Figma AI credits; passing nodeId replaces the image fill of an existing node |
| Text-to-vector icon/illustration | `generate_vector_illustration` | `figma-gen-icon` | Paid; produces editable vectors; the script auto-calls `get_design_context` to extract the SVG asset and prompts saving it via `figma-assets` |
| Mermaid → FigJam diagram | `generate_diagram` | `figma-diagram` | Needs a board fileKey; `--new=true` auto-creates a FigJam file |
| Keyframe animation → MP4 | `export_video` | `figma-export-video` | Auto-polls the jobId and outputs curl commands to save the result |
| Weave AI workflows/models | 14 `weave_*` tools | `figma-weave` | The account must first be linked at app.weavy.ai/connect/figma; paid runs quote a price first and execute only after `--ack_cost` |
| WebGPU shader library | `create/get/update/list_shaders`, `list_file_shaders` | `figma-shaders` | Inside a file, apply via `figma.importShaderById` |
| Generative plugin library | `create/get/update/list_generative_plugins` | `figma-plugins` | "Runnable tools that can modify the canvas", distinct from shaders |
| Personal Custom Skill | `create_custom_skill`, `edit_custom_skill` | `figma-skill` | Officially requires preview-then-confirm; the script prints a preview by default and saves only with `--yes` |
| Create file/branch/upload assets | `create_new_file`, `create_branch`, `upload_assets` | `figma-new-file`, etc. | planKey defaults to auto-selection from whoami |

**Verified in practice** (demo file `https://www.figma.com/design/eiTf4wWE40s1ob75mWv3WW`, safe to delete):
`use_figma` drew a card → `generate_vector_illustration` generated a rocket vector icon →
`get_design_context` automatically recognized the icon as an SVG asset reference → `get_screenshot` returned an inline base64 screenshot → `save_file_version` saved a version.
Note: that run consumed Figma AI credits.

---

# 中文版

# ruby-figma-bridge —— Figma MCP Ruby 桥接工具

[![Gem Version](https://img.shields.io/gem/v/ruby-figma-bridge?logo=rubygems&label=ruby-figma-bridge)](https://rubygems.org/gems/ruby-figma-bridge)
[![Gem Downloads](https://img.shields.io/gem/dt/ruby-figma-bridge)](https://rubygems.org/gems/ruby-figma-bridge)
[![CI](https://github.com/ixepet/ruby-figma-bridge/actions/workflows/ci.yml/badge.svg)](https://github.com/ixepet/ruby-figma-bridge/actions/workflows/ci.yml)
[![License: BSD-3-Clause](https://img.shields.io/badge/license-BSD--3--Clause-blue.svg)](LICENSE)

> 目标：参考 Claude Code / Codex 操作 Figma 的逻辑与调用方式，在本地用 Ruby 固化成一套可复用脚本，
> 补齐 Figma MCP 在本地 CLI 化、流程固化与还原度验收上的差距——让**视觉与上下文编排偏弱的模型
> 也能交付像素级还原的设计**。

## 安装

### 从 RubyGems 安装

```bash
gem install ruby-figma-bridge
ruby-figma-bridge doctor
```
若用 `gem install --user-install` 安装后找不到命令，把用户级 gem 可执行目录加进 PATH
（RubyGems 通用行为，非本 gem 特有）：
`export PATH="$HOME/.gem/ruby/$(ruby -e 'print RbConfig::CONFIG["ruby_version"]')/bin:$PATH"`

### 从源码安装

```bash
git clone https://github.com/ixepet/ruby-figma-bridge.git
cd ruby-figma-bridge
gem build ruby-figma-bridge.gemspec
gem install --local ./ruby-figma-bridge-*.gem
```

### 从源码直接运行（免安装）

```bash
./bin/ruby-figma-bridge doctor
./bin/ruby-figma-bridge list
```

### 安装 Skill 到 Agent 目录

```bash
ruby-figma-bridge skill export --to=~/.claude/skills/ruby-figma-bridge
# 或
ruby-figma-bridge skill export --to=.agents/skills/ruby-figma-bridge
```

## 快速开始

```bash
# 1. 环境自检（配置、token、vips/chunky_png、MCP 握手）
ruby-figma-bridge doctor --json

# 2. 配置（首次运行会提示创建）
#    项目级: ./.ruby-figma-bridge/mcp.toml
#    用户级: ~/.config/ruby-figma-bridge/mcp.toml
#    参考: config/mcp.example.toml

# 3. 开会话（每 frame 独立状态；一个文件多个 frame 互不串写）
ruby-figma-bridge state --init "https://www.figma.com/design/KEY/F?node-id=1-2" --goal="登录卡片"

# 4. 生成设计 brief（自动入档会话）
ruby-figma-bridge brief "https://www.figma.com/design/KEY/F?node-id=1-2" --out_dir=brief-out --session=true

# 5. 本地实现后跑一轮：diff → 区域归因 → recipe 草案
ruby-figma-bridge run --render=render.png

# 6. 问工具"我在哪、下一步"（弱模型三行摘要）
ruby-figma-bridge state --distill=true

# 图层组织体检（CI 门禁）
ruby-figma-bridge lint "https://www.figma.com/design/KEY/F?node-id=1-2"
```

## 一、竞品怎么操作 Figma（调研结论）

### Claude Code
- **注册 MCP server**（二选一，配置即持久化）
  ```bash
  claude mcp add --transport http figma https://mcp.figma.com/mcp            # 远程（OAuth 浏览器登录）
  claude mcp add --transport http figma-desktop http://127.0.0.1:3845/mcp   # 本地桌面（Dev Mode 里启用 MCP server）
  ```
- **由 Figma 官方 skills 固化流程**：`figma-design-to-code`（调用 `get_design_context` 前必须先加载）、
  `figma-use`（`use_figma` 写操作）、`figma-code-connect`、`figma-create-new-file`。
- **典型 design-to-code 循环**：贴节点链接 → `get_design_context`（参考代码 + 截图 + 资产 URL，默认走 Code Connect）
  + `get_variable_defs`（设计 token）+ `get_code_connect_map`（已映射组件必须复用代码实现）
  → 适配到项目现有组件/tokens → `download_assets` 把资产落到本地项目 → 浏览器里与设计截图视觉对比 → 迭代。
- **硬规则**：自动解析 URL 得 fileKey/nodeId（`node-id=1-2` → `1:2`，branch 链接取 branchKey，`/make/` 链接默认节点 `0:1`）；
  大节点默认只返 metadata，`forceCode` 才返代码；禁止把 Figma 临时资产 URL 写进代码；截图默认不排除。

### Codex
- **注册方式**（`~/.codex/config.toml`，与 Claude 等价）
  ```toml
  [mcp_servers.figma]
  url = "https://mcp.figma.com/mcp"
  bearer_token_env_var = "FIGMA_OAUTH_TOKEN"
  http_headers = { "X-Figma-Region" = "us-east-1" }
  ```
  或 `codex mcp add figma --url https://mcp.figma.com/mcp`，再 `codex mcp login figma` 完成 OAuth。
- 与 Claude Code **共用同一套 Figma MCP 工具和 skills**；另外 Codex↔Figma 有官方双向联动（design-to-code / code-to-design）。
- **Code Connect**：本地写 `.figma.ts` 模板文件，`npx figma connect publish` 发布；agent 侧
  `get_code_connect_suggestions` → **人工确认** → `send_code_connect_mappings` 保存映射。

### 两者的共同操作逻辑（即"他们的方式"）
1. **MCP over HTTP(SSE) 的 JSON-RPC 2.0 调用**，服务注册在配置文件里，一次配置长期使用；
2. **URL 驱动定位**：fileKey + nodeId 精确定位节点（桌面端则跟随当前选中 selection）；
3. **skill 固化调用顺序和校验**（先加载 guidance，再调工具，资产必须落地，实现后要截图对比）；
4. **一次拉齐完整设计上下文**：结构化参考代码 + 截图 + 变量 token + Code Connect 映射 + 资产下载地址 + 交互/动效；
5. **双向闭环**：design→code（上述流程）、code→design（`html_to_figma` / `send_code_to_figma`）、评论走查、版本保存。

## 二、现有操作方式与差距分析

**现状**：Figma MCP 提供 60 个工具，需要逐个手工拼参数调用。

**已有能力（部分已超过竞品的点）**：读写双向 —— `use_figma`（Plugin API 写 Figma）、`html_to_figma`、
`send_code_to_figma`（git/github/上传三种导入）、`generate_figma_design`（网页抓取进 Figma）；
评论读写与 resolve、版本保存 `save_file_version`、分支 `create_branch`、库与 guidelines、
`get_interaction_context` / `get_motion_context`（交互与动效上下文）、weave 工作流、生成式插件与 shader。

**差距（本套件要补的点）**：

| 差距 | 竞品做法 | 本套件对策 |
|---|---|---|
| 每次手动拼工具参数，缺少配置化的 MCP 客户端 | `config.toml` / `.mcp.json` / `claude mcp add` 注册一次 | `config/mcp.toml` + `lib/mcp_client.rb`（标准 MCP Streamable-HTTP 客户端） |
| URL 需手工解析 fileKey/nodeId | 内置解析规则（含 branch/make） | `lib/figma_url.rb`（规则与官方文档一致，含单测） |
| sessionId 需手动贯穿每次调用 | server 侧会话管理 | `FigmaSession` 等价实现：`create_session` 一次，自动注入所有文件类工具（`lib/figma.rb`） |
| 官方返回的临时 URL/截图无法直接落盘 | 本地 CLI 可直接 curl 落盘 | 截图强制 `enableBase64Response` 并解码写本地 PNG；资产脚本把临时 URL 整理成 curl 命令 |
| 调用顺序靠记忆，易漏 token/code-connect/assets | skills 强制流程 | `scripts/*.rb` 每个命令 = 一个 skill 的完整流程（design-to-code 主流程一次拉齐 5 类上下文） |
| 资产难以落到项目目录 | `download_assets` + 本地落盘 | `figma-assets.rb` 收集下载地址生成 curl 批量命令 |

## 三、目录结构

```
figma-bridge/
├── bin/
│   ├── ruby-figma-bridge                # ★ 新 CLI 入口（v0.8+）：ruby-figma-bridge <subcommand> [url] [--key=value ...]
│   └── figma                       # 【已废弃】兼容 shim，转发到 ruby-figma-bridge
├── run_tests.sh                    # minitest 套件（Ruby 2.6.10）
├── run_specs.sh                    # ★ RSpec 套件（rbenv Ruby 4.0.9）
├── Gemfile                         # ★ gem 依赖声明（Phase 4 准备）
├── config/
│   ├── mcp.toml                  # 本地配置（旧版位置，向后兼容；推荐改用 ./.ruby-figma-bridge/mcp.toml）
│   └── mcp.example.toml          # ★ 示例配置（gem 自带，含全部字段说明，不含真实 token）
├── lib/
│   ├── figma_bridge.rb             # 统一入口：require "figma_bridge"
│   └── figma_bridge/
│       ├── version.rb              # gem 版本号
│       ├── cli.rb                  # ★ CLI 子命令分发（短名→脚本映射）
│       ├── config.rb               # ★ 多级配置查找（--config > ENV > ./.ruby-figma-bridge/ > ~/.config/ > 旧版兼容）
│       ├── mcp_client.rb           # MCP Streamable-HTTP 客户端（JSON-RPC + SSE + Mcp-Session-Id + Bearer；支持代理）
│       ├── rest_client.rb          # ★ Figma REST 直读（PAT 走 X-Figma-Token，429 退避、代理、下载沙箱）
│       ├── figma_url.rb            # 官方 URL 解析规则（fileKey/nodeId/branch/make）
│       ├── args.rb                 # 命令行参数解析（裸参=url，--key=value 覆盖 ARGS，值自动 JSON 解析）
│       ├── util.rb                 # 从 MCP 返回捞 base64 / 收集下载 URL / download_file（跟随重定向+目录沙箱）
│       ├── design_format.rb        # ★ 省 token 设计数据输出（json/yaml/tree；CSS 对齐属性名 + globalVars 去重，借鉴 Framelink）
│       ├── fidelity.rb             # ★还原度规则清单 FIDELITY_CHECKLIST（官方 skill + Codex 工作流 + v1-v4 实战蒸馏）
│       ├── layer_lint.rb           # ★图层组织体检引擎（R1-R10 规则，docs/layer-organization.md 的可执行化）
│       ├── session_diff.rb         # ★会话快照差异引擎（人类修改检测，figma-sync 的核心）
│       ├── pixel_diff.rb           # ★像素 diff 兼容门面（双驱动 auto/vips/chunky_png）
│       ├── batch_diff.rb           # ★目录级批量比对 + HTML/JSON 报告 + 基线更新（借鉴 reg-cli）
│       ├── diff_regions.rb         # ★mismatch 掩码连通域切分（8-邻域 BFS + 碎片合并 + 排序）
│       ├── diff_classify.rb        # ★区域→文字归因：missing/extra/offset(dx,dy)/color(#hex→#hex)/text_edge，专为弱视觉模型
│       ├── session_state.rb        # ★会话状态文件（.ruby-figma-bridge/session.json）：六阶段机 + journal 规则化压缩（Spec Kit / LangGraph / OpenHands 思路）
│       ├── image_diff/             # ★diff 驱动：driver/selector/vips_driver/chunky_png_driver（chunky_png 含 perceptual YIQ + 抗锯齿忽略）
│       ├── brief.rb                # brief 生成逻辑
│       ├── js_kit.rb               # ★Figma Plugin API JS 工具包（写操作注入）
│       └── figma.rb                # 高层 client：自动 session + 60 个工具方法 + TOML 配置 + 连接错误提示
├── scripts/                        # 每个脚本 = 官方一个 skill / 一个常用工作流（也可直接 ruby scripts/xxx.rb 改 ARGS 跑）
│   ├── figma-pages.rb              # 列顶层页面（get_metadata 不传 nodeId）
│   ├── figma-inspect.rb            # 节点结构树，钻取子节点
│   ├── figma-design-to-code.rb     # ★主流程：skillNames+sparse补拉+design_context+tokens+code_connect+screenshot → brief（含 checklist）
│   ├── figma-tokens.rb             # 导出设计 token（扁平表，可转 tokens.css/json）
│   ├── figma-assets.rb             # 下载节点资产（导出图/原始位图/SVG），生成 curl 命令或 --download=true 直接落盘
│   ├── figma-fetch.rb              # ★REST 直读（PAT 即可）：nodes/meta/styles/components/variables/images；--output_format=json|yaml|tree；不占 MCP 额度
│   ├── figma-screenshot.rb         # 高清截图（base64→本地 PNG），用于实现后视觉对比
│   ├── figma-comments.rb           # 评论拉取/按节点过滤/标记解决
│   ├── figma-code-connect.rb       # Code Connect：已有映射/建议/保存（对应 figma-code-connect）
│   ├── figma-write.rb              # use_figma 写操作模板（对应 figma-use）
│   ├── figma-sync-code.rb          # 代码→Figma：html_to_figma 自包含 HTML 转图层
│   ├── figma-new-file.rb           # 新建文件（planKey 自动从 whoami 选）
│   ├── figma-gen-image.rb          # ★AI 文生图进文件（消耗 Figma AI credits）
│   ├── figma-gen-icon.rb           # ★AI 文生矢量图标/插画（credits），自动抽 SVG asset
│   ├── figma-diagram.rb            # Mermaid → FigJam 图（可自动新建 board）
│   ├── figma-export-video.rb       # 动画关键帧 → MP4，自动轮询 jobId
│   ├── figma-weave.rb              # ★Weave 全家桶：工具/模型/工作流/报表（付费需 --ack_cost 确认）
│   ├── figma-shaders.rb            # Shader 库管理（fill/effect）
│   ├── figma-plugins.rb            # 生成式插件库管理
│   ├── figma-skill.rb              # 创建个人 Custom Skill（先预览，--yes 确认）
│   ├── figma-diff.rb               # ★像素 diff：单对或目录批量；--json 输出 top_regions 文字归因（--regions/--crops）
│   ├── figma-state.rb              # ★编排外挂记忆：我在哪/下一步干什么（--init/--phase/--reset/--distill）
│   ├── figma-run.rb                # ★一轮式流水线：diff→归因→recipe 草案→阶段自动推进（写操作仍过 --confirm 门禁）
│   ├── figma-verify.rb             # ★还原度验收流水线：多断点截图 + 逐个 diff + markdown 验收报告
│   ├── figma-lint.rb               # ★图层组织体检：R1-R10 规则检查结构树，markdown 报告，error 时退出码 1（CI 门禁）
│   ├── figma-snapshot.rb           # ★轮末快照：metadata + 时间戳 + git commit → docs/snapshots/
│   └── figma-sync.rb               # ★轮初对照：输出«人类修改报告»，--deep 深思考开关，强制安全协议（永不覆盖用户修改）
├── test/                           # minitest：10 个文件，103 runs
│   ├── test_url.rb / test_args.rb / test_mcp_client.rb / test_config.rb / test_config_lookup.rb / test_pixel_diff.rb / test_bridge_flow.rb / test_layer_lint.rb / test_session_diff.rb / test_scripts.rb
├── spec/                           # ★ RSpec：7 个文件，105 examples（Phase 3）
│   ├── spec_helper.rb / args_spec.rb / figma_url_spec.rb / layer_lint_spec.rb / session_diff_spec.rb / mcp_client_spec.rb / pixel_diff_spec.rb / config_spec.rb / image_diff_selector_spec.rb / chunky_png_driver_spec.rb / vips_driver_spec.rb
├── docs/research-notes.md          # 调研过程、CC/Codex 还原度结论、踩坑记录
├── docs/sop.md                     # ★标准工作流 v0.5（动工前采样门禁 + 图层组织规范 + 12 条铁律）
├── docs/layer-organization.md      # ★图层组织规范（figma-lint 的规则出处）
├── docs/html-to-figma.md           # ★html_to_figma 导入预检管线＋排版规则（实测踩坑）
├── docs/node-ecosystem-borrowing.md # ★v0.13.0 调研记录：Framelink/pixelmatch/reg-cli/FigmaToCode 对比与取舍（双语）
├── docs/context-orchestration.md   # ★v0.15–v0.16 调研+设计：会话状态、run 流水线、上下文预算（双语）
├── docs/execution-report-*.md      # ★经验抽象与应用执行报告（还原度底线 + 图层组织）
├── docs/lint/                      # figma-lint 犬食报告与元数据存档
├── docs/snapshots/                 # ★会话快照（figma-snapshot 输出）与 sync 演示报告
└── CHANGELOG.md
```

## 四、使用方法

**0. 依赖**：Ruby ≥ 2.6；纯 Ruby gem `toml-rb` 与 `chunky_png`（`gem install --user-install toml-rb chunky_png`，前者解析 TOML 配置，后者是像素 diff 兜底驱动）；
像素 diff 优先用系统 **vips CLI**（libvips 8.x，如 `/opt/homebrew/bin/vips`，无需 ruby-vips gem），缺失时自动回退 chunky_png，vips 不再是硬要求；其余只用标准库。

**1. 选择 server 模式**（改 `config/mcp.toml` 的 `use_remote`）：
- 本地桌面（推荐，免 token）：Figma 桌面端打开文件 → Dev Mode（`Shift+D`）→ 右侧栏启用 **desktop MCP server**（`http://127.0.0.1:3845/mcp`），`use_remote = false`；
- 远程：`use_remote = true`，并 `export FIGMA_OAUTH_TOKEN=...`（等价 Codex 的 `bearer_token_env_var`）；
  Figma **个人访问令牌**（`figd_*`）无需额外配置——`figd_` 前缀会被自动识别并走远程 MCP 要求的
  `X-Figma-Token` 头；可用 `auth_header = "bearer" | "x-figma-token" | "none"` 强制指定；
- 也可直接 `export FIGMA_MCP_URL=https://mcp.figma.com/mcp` 覆盖。

**推荐鉴权策略（按顺序）**：
1. **远程 OAuth（远程唯一通道）**：远程 `mcp.figma.com/mcp` **只接受 OAuth access token**
   （scope `mcp:connect`）。若已通过 Claude Code（`claude mcp add --transport http figma https://mcp.figma.com/mcp` + 浏览器授权）
   或 Codex（`codex mcp login figma`）完成 Figma 远程 OAuth，复用该 **OAuth access token**（不是 PAT）：
   `bearer_token_env_var` 指向存放它的环境变量，`auth_header` 用 `"bearer"`（或 `"auto"`）。
   2026-12-21 实测：`figd_*` PAT 连远程 MCP 返回 401，**改走 `X-Figma-Token` 也一样**——
   `WWW-Authenticate` 响应头明确要求 OAuth。
2. **本地桌面（零 token 兜底）**：当前客户端环境走不通远程 OAuth 时，启用桌面端 MCP 按钮
   （Figma 桌面端 → Dev Mode → 右侧栏）并 `use_remote = false`——通常完全免 token，直接复用桌面端登录态。
3. **`figd_*` PAT**：对 Figma **REST API** 有效（`GET /v1/me` + `X-Figma-Token` 可验证）；
   `auth_header = "x-figma-token"` 即为此类端点准备。

Token 卫生：令牌放 `chmod 600` 的文件（如 `~/.config/ruby-figma-bridge/oauth_token`），
调用时 `export FIGMA_OAUTH_TOKEN=$(cat ...)` 注入，避免明文进入聊天记录或 shell 历史。

**本地 Dev Mode MCP 与远程 MCP 是两套不同工具集（互补关系，不存在谁优先）**：

| | 本地 Dev Mode（`127.0.0.1:3845`） | 远程（`mcp.figma.com/mcp`） |
|---|---|---|
| 工具数量 | ~10 个 | 60 个 |
| 代表工具 | `get_design_context`、`get_code`、`get_image`、`get_screenshot`、`get_metadata`、`get_figjam`、`get_variable_defs`、`get_motion_context`、code connect 系列 | `whoami`、`use_figma`、`html_to_figma`、`create_new_file`、`save_file_version`、`weave_*` 系列 |
| 数据来源 | 桌面端**当前打开的文件** | 云端任意文件 |
| 鉴权 | `figd_*` PAT 走 `X-Figma-Token`（实测可用）或 OAuth | 仅接受 OAuth access token（`mcp:connect`） |
| 额度 | 不消耗远端额度 | 远端按席位限流（Starter 约 20 次/月） |
| 适用场景 | **读设计稿**做 design-to-code：brief / lint / screenshot / diff | 建文件、写入、组件搭建等文件管理 |

即：读取类工作流可用 PAT 在本地完全闭环（不烧远端额度）；写入类必须走远程。本地服务是**单会话**的：
让 CLI 第一个握手（别先用 curl 探测），并用 `lsof -iTCP:3845 -sTCP:LISTEN` 确认存活
（桌面 App 退出或关闭文件后端口会消失）。

**2. 运行命令**（v0.8+ 推荐新 CLI `bin/ruby-figma-bridge`，短子命令；旧 `bin/ruby-figma` 仍可用但会打印废弃警告）：
```bash
# 新 CLI（v0.8+）
./bin/ruby-figma-bridge list                 # 列出全部命令
./bin/ruby-figma-bridge doctor --ping=true   # 环境自检
./bin/ruby-figma-bridge brief "...?node-id=1-2" --out_dir=brief-out   # ★设计 brief
./bin/ruby-figma-bridge lint "...?node-id=1-2" --out=lint.md          # 图层体检
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --out=diff.png  # 像素 diff（auto 双驱动，可 --driver/--max-pixels）
./bin/ruby-figma-bridge measure --design=a.png --render=b.png --targets_file=targets.json --json=true  # 批量 bbox 区域测量
./bin/ruby-figma-bridge write "..." --code_file=fix.js --with_kit=1 --confirm=true  # 写操作（确认门禁）
./bin/ruby-figma-bridge version "..." --title="v2" --description="..."  # 存档
./bin/ruby-figma-bridge snapshot "...?node-id=1-2"                     # 轮末快照
./bin/ruby-figma-bridge sync "...?node-id=1-2" --deep=true             # 轮初差异同步

# 也兼容完整脚本名（向后兼容）
./bin/ruby-figma-bridge figma-doctor --ping=true
./bin/ruby-figma-bridge figma-pages "https://www.figma.com/design/<fileKey>/<name>"

# 旧入口（已废弃，打印警告后转发）
ruby bin/figma figma-doctor --ping=true
```
参数规则：第一个裸参数 = url；`--key=value` 覆盖脚本里的 ARGS 键（`-` 会转成 `_`，值自动识别为数字/布尔/JSON）。

**从 bin/figma 迁移到 bin/ruby-figma-bridge**（v0.8）：
| 旧用法 | 新用法 |
|---|---|
| `ruby bin/figma figma-doctor` | `./bin/ruby-figma-bridge doctor` |
| `ruby bin/figma figma-brief <url>` | `./bin/ruby-figma-bridge brief <url>` |
| `ruby bin/figma figma-lint <url>` | `./bin/ruby-figma-bridge lint <url>` |
| `ruby bin/figma figma-diff --design=a --render=b` | `./bin/ruby-figma-bridge diff --design=a --render=b` |
| `ruby bin/figma figma-write <url> --confirm=true` | `./bin/ruby-figma-bridge write <url> --confirm=true` |
| `ruby bin/figma figma-version <url>` | `./bin/ruby-figma-bridge version <url>` |
| `ruby bin/figma figma-snapshot <url>` | `./bin/ruby-figma-bridge snapshot <url>` |
| `ruby bin/figma figma-sync <url>` | `./bin/ruby-figma-bridge sync <url>` |
| `ruby bin/figma list` | `./bin/ruby-figma-bridge list` |
未映射短名的命令（如 `figma-pages`、`figma-tokens`）仍可通过完整脚本名调用：`./bin/ruby-figma-bridge figma-pages <url>`。

**2.5 设计还原度闭环**（对标 Codex "截图→代码→Playwright 多 viewport 对比→迭代" 的 loop）：
```bash
./bin/ruby-figma-bridge brief "...?node-id=1-2" --out_dir=brief-out   # ★一条命令出开发 brief（design.png/asset-urls.txt/brief.json）
# ...按 brief 里的 FIDELITY_CHECKLIST 用项目组件/tokens 实现...
./bin/ruby-figma-bridge figma-screenshot "...?node-id=1-2" --out=design.png # 设计截图落地
# 本地起服务，浏览器/Playwright 截渲染图 render.png（多断点各一张）
./bin/ruby-figma-bridge diff --design=design.png --render=render.png --out=diff.png   # 单张像素 diff + 热力图（vips 优先，缺则 chunky_png）
# 或一次性多断点验收，生成 markdown 报告：
./bin/ruby-figma-bridge figma-verify "..." --node_ids="1-2,5-6" --renders="desktop.png,mobile.png" --out=verify-report.md
# 按报告和热力图修复后重跑，直到不一致像素占比趋近 0
./bin/ruby-figma-bridge write "..." --code_file=fix.js --with_kit=1 --description="修复" --confirm=true  # 改图（注入 JS_KIT）；写操作有确认门禁
./bin/ruby-figma-bridge version "..." --title="v2" --description="..."                # 存档
./bin/ruby-figma-bridge doctor --ping=true                                          # 环境自检（含 vips/vipsheader/chunky_png/image_diff/配置/MCP 握手）
```
**2.6 图层组织体检**（`docs/layer-organization.md` 规范的可执行化，v0.5 新增）：
```bash
./bin/ruby-figma-bridge lint "...?node-id=809-2" --out=lint.md     # 连 MCP 体检结构树（R1-R10）
./bin/ruby-figma-bridge lint --file=meta.xml --out=lint.md         # 离线模式：体检已保存的 metadata XML
./bin/ruby-figma-bridge lint --file=meta.xml --strict=true         # CI 门禁：warn 升级 error，有 error 退出码 1
# 犬食报告见 docs/lint/lint-report-809-2.md
```
**2.6.1 批量测量与写入预检**（v0.16.6 稳定性补丁）：
```bash
./bin/ruby-figma-bridge measure --design=design.png --render=render.png \
  --targets_json='[{"name":"icon","x":0,"y":0,"w":32,"h":32}]' --json=true
```
- `measure` 会把部分越界 bbox 裁到画布内，并保留 `requested_bbox`／`clipped`；完全越界目标明确进入 `skipped[]`。若所有目标都不可测量，仍输出 JSON，但命令退出 1。
- metadata 目标保持请求顺序、支持根节点，缺失 ID／几何字段直接报错。只有 metadata 实际包含非零 `rotation` 时才会拒绝旋转节点；若 Connector 省略该属性，不能据此假定节点未旋转，应改用 `--targets_json` 传入实测 AABB。
- Recipe schema v1／v2 继续兼容。`layoutSizingHorizontal/Vertical` 使用 `FIXED/HUG/FILL`，旧值 `AUTO` 仅作为 `HUG` 的别名；`primaryAxisSizingMode/counterAxisSizingMode` 则独立使用 `FIXED/AUTO`。
- `use_figma` 在连接前拒绝超过 50,000 个 UTF-8 字符的代码，不静默截断。非法、非有限或超出 0–100 的 diff 指标会得到 `BLOCKED`；阈值通过不代表逐像素一致，仍须完成截图目检与 fidelity checklist。

**2.7 会话快照与同步**（v0.6，人机协作安全模型，SOP 第 8 节）：
```bash
./bin/ruby-figma-bridge snapshot "...?node-id=809-2"                 # 轮末：存快照到 docs/snapshots/
./bin/ruby-figma-bridge sync "...?node-id=809-2" --deep=true --out=sync.md  # 轮初：输出«人类修改报告»
# 安全协议（报告强制附带）：检测到«应用到所有相关页面»类请求时先出报告请用户判断；
# 铺展前必须询问«新建 frame（默认）还是覆盖原图»；未经确认禁止写操作；用户手动修改永不覆盖
```
标准 SOP 见 `docs/sop.md`（v0.5：动工前采样门禁 + 图层组织规范 + 12 条铁律 + 会话快照同步）；还原度规则清单见 `lib/fidelity.rb`，图层组织规范见 `docs/layer-organization.md`，经验抽象见 `docs/execution-report-*.md`，调研结论见 `docs/research-notes.md`，实战记录见 `docs/debug-log-…` 与 `docs/polish-log-…`。

**3. 测试**（双套件并行）：
```bash
./run_tests.sh    # minitest 套件（系统 Ruby 2.6.10）：10 个文件全绿
./run_specs.sh    # RSpec 套件（rbenv Ruby 4.0.9）
```
- **minitest**（`test/`）：在系统 Ruby 2.6.10 上运行，覆盖配置、像素 diff、脚本完整性、MCP 端到端等
- **RSpec**（`spec/`）：在 rbenv Ruby 4.0.9 上运行（RSpec 3.13），覆盖 args/figma_url/layer_lint/session_diff/mcp_client/pixel_diff/config 与 image_diff 驱动套件（selector/vips/chunky/一致性）；无 vips 时 vips 用例自动 skip，无 chunky_png gem 时 chunky 用例自动 skip
- 两套件代码库双版本兼容（2.6.10 和 4.0.9 均全绿）

**维护注意**：
- `lib/figma_bridge/figma.rb` 的 `SESSION_TOOLS` 是硬编码列表——Figma MCP 新增文件类工具时需同步更新，否则调用不会自动携带 sessionId；
- `figma-write` 有写操作确认门禁：必须显式 `--confirm=true` 才执行（v0.6 安全模型），代表用户已确认本次写操作；
- `lib/figma_bridge/mcp_client.rb` 的协议版本默认 `2025-06-18`，可用环境变量 `MCP_PROTOCOL_VERSION` 覆盖；SSE 响应当前按«单个 JSON-RPC 响应»处理（见代码注释）。

**2.8 v0.13.0 —— 借鉴 Node 生态的新能力**（调研来源：Framelink / pixelmatch / reg-cli / FigmaToCode）：
```bash
# REST 直读：PAT 即可，无需 OAuth、无需开桌面端、不占 MCP 额度
./bin/ruby-figma-bridge fetch "...?node-id=1-2" --what=nodes --output_format=tree   # 省 token（globalVars 去重+位置编码）
./bin/ruby-figma-bridge fetch "<url>" --what=images --download=true --out_dir=src/assets --scale=2
FIGMA_API_KEY=figd_xxx ruby-figma-bridge fetch --file_key=K --what=meta --depth=2   # 文件级查询

# diff 升级（chunky_png 驱动；vips 保持 bandmean 基线不变）
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --metric=perceptual \
    --diff_style=annotated --out=diff.png          # YIQ 感知色差 + 抗锯齿忽略 + 红/黄区分「多了/少了」
./bin/ruby-figma-bridge diff --actual=shots --expected=baselines --diff_dir=diffs \
    --threshold_rate=0.1 --report=report.html --json_report=reg.json   # 目录批量 + HTML 报告（有 failed 退出码 2）
./bin/ruby-figma-bridge diff --actual=shots --expected=baselines --update_baseline=true  # 接受新基线

# 资产直接落盘（不再只生成 curl 命令）
./bin/ruby-figma-bridge assets "<url>" --download=true --out_dir=src/assets
./bin/ruby-figma-bridge brief "<url>" --responsive=true    # 识别 "Catalog @ 360 / @ 768" 响应式 frame 约定并归组
```
配置新增：`[mcp_servers.figma] proxy = "env" | "none" | "<url>"`（默认尊重 HTTP_PROXY/HTTPS_PROXY/NO_PROXY）；
REST 通道用 `[figma] api_key_env` / `api_key`。

**2.9 v0.14.0 —— 区域化感知 diff（像素→文字，专为弱视觉模型）**：
```bash
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --json
# top_regions 现在是真实的逐区域归因，例如：
#   #1 color   bbox 120,20 50x40  "当前均色 #3CC85A，目标 #F0503C（色差 218.4）" → set_fill
#   #2 offset  bbox 20,20 6x60    "整体右移 6px（渲染相对设计），检查 margin/padding" → move
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --crops=diff-crops   # 另存每区域三图裁片
./bin/ruby-figma-bridge diff --design=a.png --render=b.png --regions=false      # 关闭聚类（旧行为）
```
chunky_png 驱动在既有循环内记 mismatch 掩码（bandmean/perceptual 均可）；连通域合并排序后按
missing/extra → offset（精确 dx,dy）→ color（色值对）→ text_edge 短路判定。
`DiffAttribution` 此前无人供数的 `regions` 死分支自此激活。

**2.10 v0.15.0 —— 编排外挂（给上下文管理弱的模型）**：
```bash
./bin/ruby-figma-bridge state --init "<url>" --goal="实现登录卡片"   # 建 .ruby-figma-bridge/session.json
./bin/ruby-figma-bridge state            # 我在哪：phase + next_action（具体命令串）
./bin/ruby-figma-bridge run --render=render.png                     # 一轮：diff→归因→recipe 草案→阶段推进
./bin/ruby-figma-bridge run --render=render.png --refresh=true      # 比对前先经 MCP 重拉设计截图
./bin/ruby-figma-bridge state --distill=true                        # 三行：目标 / 现状 / 下一步
./bin/ruby-figma-bridge fetch "<url>" --output_format=tree --budget=1200   # 排序装预算
```
六阶段机 `brief → implement → diff → fix → verify → archive`；`figma-diff`/`figma-brief` 在 session
存在时自动入档；rounds 超 20 条规则化折叠进 `journal_memory`（目标/进展/待办，无 LLM）。
recipe 草案的 target 是 `TODO:bbox(…)` 占位——命名即地址，由模型补全；写操作仍须 `--confirm=true`。

**2.11 v0.16.0 —— 多节点会话（每 frame 独立状态 + 索引）**：
```bash
./bin/ruby-figma-bridge state --all                    # 一张表看所有 frame 的进度
./bin/ruby-figma-bridge state --init "<url>?node-id=5-6" --goal="设置页"   # sessions/<file>__5-6.json + 索引
./bin/ruby-figma-bridge state --node=5-6               # 选择；带 URL 的命令自动路由
./bin/ruby-figma-bridge state --migrate                # 旧单会话一键迁移新布局
```
七级 resolve（显式 > URL > --node > 唯一 > default > legacy > nil）；索引损坏自动备份重建；
run 轮次目录按节点隔离；brief 拒绝跨节点串写进度。
v0.16.1 起：会话与索引均为原子写（tmp+rename）且索引读改写持 flock；`state`/`run` 输出携带
`session_resolution`（resolved_by + candidates），非精确命中在 `--distill` 与 `next_action` 里
显式警示——不读 stderr 也知道"会话不是精确选出的"。

## 五、Figma 开放能力全景与"巧妙利用"（v0.2 新增）

除设计稿读取/代码互转外，Figma MCP 还开放了以下能力，已全部封装进 `lib/figma.rb` 并配了脚本：

| 能力 | 工具 | 脚本 | 注意 |
|---|---|---|---|
| 文生图进文件 | `generate_image` | `figma-gen-image` | 付费，消耗 Figma AI credits；传 nodeId 可替换已有节点图片 fill |
| 文生矢量图标/插画 | `generate_vector_illustration` | `figma-gen-icon` | 付费；产出可编辑矢量，脚本自动接 `get_design_context` 抽 SVG asset，提示用 `figma-assets` 落地 |
| Mermaid → FigJam 图 | `generate_diagram` | `figma-diagram` | 需 board fileKey，`--new=true` 自动建 FigJam 文件 |
| 关键帧动画 → MP4 | `export_video` | `figma-export-video` | 自动轮询 jobId，输出 curl 落地命令 |
| Weave AI 工作流/模型 | `weave_*` 14 件 | `figma-weave` | 账号需先绑定 app.weavy.ai/connect/figma；付费 run 先报价，`--ack_cost` 确认才执行 |
| WebGPU shader 库 | `create/get/update/list_shaders`, `list_file_shaders` | `figma-shaders` | 文件内可用 `figma.importShaderById` 应用 |
| 生成式插件库 | `create/get/update/list_generative_plugins` | `figma-plugins` | "能改画布的可运行工具"，与 shader 区分 |
| 个人 Custom Skill | `create_custom_skill`, `edit_custom_skill` | `figma-skill` | 官方要求先预览后确认，脚本默认只打印预览，`--yes` 才保存 |
| 建文件/分支/上传资产 | `create_new_file`, `create_branch`, `upload_assets` | `figma-new-file` 等 | planKey 缺省自动从 whoami 选 |

**已实战验证**（演示文件 `https://www.figma.com/design/eiTf4wWE40s1ob75mWv3WW`，可删）：
`use_figma` 画卡片 → `generate_vector_illustration` 生成火箭矢量图标 →
`get_design_context` 自动把图标识别为 SVG asset 引用 → `get_screenshot` base64 内联截图 → `save_file_version` 存档。
注：该次生成调用了 Figma AI credits。
