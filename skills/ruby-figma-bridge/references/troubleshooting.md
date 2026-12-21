# Troubleshooting — Common Issue Troubleshooting

> This file is `skills/ruby-figma-bridge/references/troubleshooting.md`.

## Installation & Environment

### `figma-bridge: command not found`

After gem installation, the executable lives in `~/.gem/ruby/X.X.0/bin/` and must be added to PATH:

```bash
export PATH="$HOME/.gem/ruby/2.6.0/bin:$PATH"
# Or add it to ~/.zshrc / ~/.bashrc
```

### `doctor` reports `toml-rb` missing

```bash
gem install --user-install toml-rb
```

### `doctor` reports `vips` missing (warn)

Pixel diff is dual-driver: with vips present it uses vips; without it, `diff` automatically falls
back to the pure-Ruby `chunky_png` driver (slower on large images). To get the fast path:

```bash
brew install vips
```

If `diff --driver=vips` exits 1, vips is missing while explicitly requested — drop `--driver`
(default `auto`) or install libvips. If the chunky_png driver reports the image exceeds
`max_pixels`, install libvips, shrink the screenshots, or pass a larger `--max-pixels=N`.
`diff --json` exposes `driver` / `fallback_used` / `resize.method` for programmatic decisions.

### `doctor` reports `node`/`playwright` missing (warn)

Render acceptance requires:

```bash
brew install node
npm install -g playwright
```

## Configuration Issues

### `未找到 ruby-figma-bridge 配置文件` (config file not found)

Create the configuration in one of the following ways:

```bash
# Option 1: project-level (recommended)
mkdir -p .ruby-figma-bridge
cp $(gem which ruby-figma-bridge | xargs dirname | xargs dirname)/config/mcp.example.toml .ruby-figma-bridge/mcp.toml

# Option 2: user-level
mkdir -p ~/.config/ruby-figma-bridge
cp <gem_path>/config/mcp.example.toml ~/.config/ruby-figma-bridge/mcp.toml

# Option 3: specify explicitly
ruby-figma-bridge doctor --config=/path/to/mcp.toml
```

### `MCP 握手失败` / `连不上 127.0.0.1:3845` (MCP handshake failure / cannot connect to 127.0.0.1:3845)

Local desktop mode:
1. Open the file in the Figma desktop app
2. Dev Mode (`Shift+D`)
3. Enable the **desktop MCP server** in the right sidebar

Remote mode:
```toml
# mcp.toml
[mcp_servers.figma]
use_remote = true
bearer_token_env_var = "FIGMA_OAUTH_TOKEN"
```
```bash
export FIGMA_OAUTH_TOKEN=your_token
```

### 401 when a `figd_*` PAT is used against the remote MCP server

Measured 2026-12-21: remote `mcp.figma.com/mcp` accepts **OAuth access tokens only** (scope `mcp:connect`).
A `figd_*` personal access token returns 401 there even when sent via `X-Figma-Token` — the
`WWW-Authenticate` response explicitly demands OAuth. This is not a header-routing bug: no `auth_header`
value makes a PAT work against the remote endpoint.

Options:
1. **Reuse an OAuth session**: complete remote OAuth in Claude Code or Codex (`codex mcp login figma`),
   export the OAuth **access token** and point `bearer_token_env_var` at it.
2. **Local desktop mode**: enable the desktop MCP server (Figma desktop → Dev Mode → right sidebar),
   `use_remote = false` — zero token, reuses the desktop login.

Sanity checks:
- Is the PAT itself alive? `curl -H "X-Figma-Token: figd_xxx" https://api.figma.com/v1/me` → 200 means
  the token is valid for the REST API; a remote-MCP 401 with a REST 200 is expected behavior, not corruption.
- `auth_header = "x-figma-token"` (or default `auto` for `figd_*`) routes the token to the `X-Figma-Token`
  header — useful for REST-style endpoints and any MCP endpoint that accepts PATs; keep `"bearer"` for OAuth.

Token hygiene: store the token in a `chmod 600` file (e.g. `~/.config/ruby-figma-bridge/oauth_token`) and
inject via `export FIGMA_OAUTH_TOKEN=$(cat ...)` — never paste it into chats, configs or shell history.

### Where to get a token / recommended connection order

1. **Reuse an existing remote OAuth session (the only remote path)**: remote MCP accepts OAuth access
   tokens only (`mcp:connect`). If Claude Code or Codex CLI has already completed Figma remote OAuth
   (`claude mcp add --transport http figma https://mcp.figma.com/mcp` + browser login, or
   `codex mcp login figma`), reuse that **OAuth access token** — export it and point
   `bearer_token_env_var` at it. See the respective client's docs for where it stores the credential.
2. **Figma personal access token (`figd_*`)**: works for the Figma REST API (verify via `GET /v1/me`)
   and for the **local Dev Mode MCP** (`X-Figma-Token`, verified); it does **not** authenticate against
   the remote MCP server (measured 401, both headers).
3. **Local desktop fallback (no token)**: when remote auth is unavailable in your environment, enable the
   desktop MCP server in Figma desktop (Dev Mode → right sidebar) and set `use_remote = false` —
   it reuses the desktop login session, no token handling at all.

`ruby-figma-bridge doctor` shows which token env var the config expects, whether it is set, and the
effective auth style.

### `配置里缺少 [mcp_servers.figma]` (missing [mcp_servers.figma] in config)

The configuration file must contain:

```toml
[mcp_servers.figma]
url = "http://127.0.0.1:3845/mcp"
```

### `Server already initialized` (HTTP 400) on local Dev Mode MCP

The local Dev Mode MCP server is single-session: it accepts exactly one `initialize`.
- Fixed in v0.12.7: `RubyFigmaBridge.connect` already handshakes and `doctor --ping` no longer
  re-calls `connect!`; the ping check also adapts to the smaller local toolset (no `whoami` →
  reports server name/version and tool count instead).
- If you probed the endpoint manually (curl `initialize`) before running the CLI, the session slot
  is consumed — restart the desktop MCP server, or simply let the CLI handshake first.
- Connection refused: port 3845 disappears when the desktop app quits or the file closes.
  Check with `lsof -iTCP:3845 -sTCP:LISTEN` and re-enable Dev Mode → MCP server in the right sidebar.
- The local server exposes ~10 read-oriented tools (no `whoami`/`use_figma`/`html_to_figma`) —
  a toolset difference, not a failure. Writes/file management need the remote endpoint
  (see the Local vs Remote table in README; local reads cost no remote quota and accept `figd_*` PATs).

## Usage Issues

### `write` command refused to execute

Write operations have a confirmation gate; explicit `--confirm=true` is required:

```bash
ruby-figma-bridge write "<url>" --code_file=fix.js --confirm=true
```

### `lint` exit code 2

Error-level findings exist. Check the report to locate them:

```bash
ruby-figma-bridge lint "<url>" --out=lint.md
cat lint.md
```

### `diff` results inaccurate

Pixel diff is sensitive to the environment:
- Ensure the design image and the render image have consistent size ratios
- Font rendering differences cause false positives
- Use `--threshold` to adjust sensitivity (default 8)

### CLI and Skill version mismatch

```bash
ruby-figma-bridge --version
# Compare against the "requires: ruby-figma-bridge >= X, < Y" header in SKILL.md
```

Upgrade the CLI:
```bash
gem install ruby-figma-bridge --version "~> 0.8"
```

## Safety-Related

### How do I confirm the current write operation is safe?

1. First run `ruby-figma-bridge snapshot <url>` to save a snapshot
2. After the write, run `ruby-figma-bridge sync <url>` to compare the differences
3. Confirm the differences match expectations, then run `ruby-figma-bridge version` to archive

### How do I recover from a mistaken operation?

Figma has version history. After archiving with `ruby-figma-bridge version`, you can roll back to any historical version in the Figma UI.

---

# 中文版

# Troubleshooting — 常见问题排查

> 本文件是 `skills/ruby-figma-bridge/references/troubleshooting.md`。

## 安装与环境

### `figma-bridge: command not found`

gem 安装后 executable 在 `~/.gem/ruby/X.X.0/bin/`，需加入 PATH：

```bash
export PATH="$HOME/.gem/ruby/2.6.0/bin:$PATH"
# 或添加到 ~/.zshrc / ~/.bashrc
```

### `doctor` 显示 `toml-rb` 缺失

```bash
gem install --user-install toml-rb
```

### `doctor` 显示 `vips` 缺失（warn）

像素 diff 为双驱动：有 vips 用 vips；没有则自动回退纯 Ruby 的 `chunky_png` 驱动（大图更慢）。
想要快路径：

```bash
brew install vips
```

`diff --driver=vips` 退出码 1 表示显式要求 vips 但系统没有——去掉 `--driver`（默认 `auto`）
或安装 libvips。chunky_png 驱动报超过 `max_pixels` 时，安装 libvips、缩小截图或显式传更大的
`--max-pixels=N`。`diff --json` 提供 `driver` / `fallback_used` / `resize.method` 字段供程序化判断。

### `doctor` 显示 `node`/`playwright` 缺失（warn）

渲染验收需要：

```bash
brew install node
npm install -g playwright
```

## 配置问题

### `未找到 ruby-figma-bridge 配置文件`

按以下任一方式创建配置：

```bash
# 方式 1：项目级（推荐）
mkdir -p .ruby-figma-bridge
cp $(gem which ruby-figma-bridge | xargs dirname | xargs dirname)/config/mcp.example.toml .ruby-figma-bridge/mcp.toml

# 方式 2：用户级
mkdir -p ~/.config/ruby-figma-bridge
cp <gem_path>/config/mcp.example.toml ~/.config/ruby-figma-bridge/mcp.toml

# 方式 3：显式指定
ruby-figma-bridge doctor --config=/path/to/mcp.toml
```

### `MCP 握手失败` / `连不上 127.0.0.1:3845`

本地桌面模式：
1. Figma 桌面端打开文件
2. Dev Mode（`Shift+D`）
3. 右侧栏启用 **desktop MCP server**

远程模式：
```toml
# mcp.toml
[mcp_servers.figma]
use_remote = true
bearer_token_env_var = "FIGMA_OAUTH_TOKEN"
```
```bash
export FIGMA_OAUTH_TOKEN=your_token
```

### 用 `figd_*` 个人访问令牌连远程 MCP 返回 401

2026-12-21 实测：远程 `mcp.figma.com/mcp` **只接受 OAuth access token**（scope `mcp:connect`）。
`figd_*` 个人访问令牌即使改走 `X-Figma-Token` 头也返回 401——`WWW-Authenticate` 响应头明确要求
OAuth。这不是请求头路由问题：任何 `auth_header` 取值都无法让 PAT 通过远程端点。

可选路径：
1. **复用 OAuth 会话**：在 Claude Code 或 Codex（`codex mcp login figma`）完成远程 OAuth，
   导出 OAuth **access token** 并让 `bearer_token_env_var` 指向它。
2. **本地桌面模式**：启用桌面 MCP server（Figma 桌面端 → Dev Mode → 右侧栏），`use_remote = false`
   ——零 token，复用桌面端登录态。

自查手段：
- PAT 本身是否有效？`curl -H "X-Figma-Token: figd_xxx" https://api.figma.com/v1/me` 返回 200
  说明令牌对 REST API 有效；「REST 200 但远程 MCP 401」是预期行为，不是配置损坏。
- `auth_header = "x-figma-token"`（或默认 `auto` 对 `figd_` 前缀）会把令牌放到 `X-Figma-Token` 头
  ——适用于 REST 类端点及任何接受 PAT 的 MCP 端点；OAuth 令牌保持 `"bearer"`。

Token 卫生：令牌放 `chmod 600` 文件（如 `~/.config/ruby-figma-bridge/oauth_token`），用
`export FIGMA_OAUTH_TOKEN=$(cat ...)` 注入——不要明文粘贴进聊天、配置或 shell 历史。

### 令牌从哪来 / 推荐连接顺序

1. **复用已有远程 OAuth（远程唯一通道）**：远程 MCP 只接受 OAuth access token（scope `mcp:connect`）。
   若 Claude Code 或 Codex CLI 已完成 Figma 远程 OAuth（`claude mcp add --transport http figma https://mcp.figma.com/mcp` +
   浏览器授权，或 `codex mcp login figma`），复用那个 **OAuth access token**——导出后让
   `bearer_token_env_var` 指向它；凭据存放位置见对应客户端文档。
2. **Figma 个人访问令牌（`figd_*`）**：对 Figma REST API 有效（`GET /v1/me` 验证），对**本地 Dev Mode
   MCP** 也有效（`X-Figma-Token`，实测通过）；但**不能**通过远程 MCP 鉴权（实测 401，两种请求头均不行）。
3. **本地桌面兜底（免 token）**：当前环境远程鉴权走不通时，在 Figma 桌面端启用 desktop MCP server
   （Dev Mode → 右侧栏）并设 `use_remote = false`——复用桌面端登录态，读取类工作流本地闭环。

`ruby-figma-bridge doctor` 会显示配置期望的 token 环境变量、是否已设置、以及实际生效的鉴权样式。

### `配置里缺少 [mcp_servers.figma]`

配置文件必须包含：

```toml
[mcp_servers.figma]
url = "http://127.0.0.1:3845/mcp"
```

### 本地 Dev Mode MCP 报 `Server already initialized`（HTTP 400）

本地 Dev Mode MCP 服务是**单会话**的：只接受一次 `initialize`。
- v0.12.7 已修复：`RubyFigmaBridge.connect` 内部已握手，`doctor --ping` 不再重复 `connect!`；
  存活检查同时自适应小工具集（无 `whoami` → 改报服务名/版本/工具数）。
- 若你在跑 CLI 之前先用 curl `initialize` 手工探测过，会话槽已被占用——重启桌面 MCP 服务，
  或干脆让 CLI 第一个握手。
- 连接被拒：桌面 App 退出或关闭文件后 3845 端口会消失。先 `lsof -iTCP:3845 -sTCP:LISTEN`
  确认，再到 Dev Mode → 右侧栏重新启用。
- 本地服务只有约 10 个读取类工具（没有 `whoami`/`use_figma`/`html_to_figma`）——这是**工具集差异**
  不是故障；写入/文件管理需走远程（见 README 本地 vs 远程对照表；本地读取不烧远端额度，
  `figd_*` PAT 实测可用）。

## 使用问题

### `write` 命令被拒绝执行

写操作有确认门禁，必须显式 `--confirm=true`：

```bash
ruby-figma-bridge write "<url>" --code_file=fix.js --confirm=true
```

### `lint` 退出码 2

存在 error 级问题。查看报告定位：

```bash
ruby-figma-bridge lint "<url>" --out=lint.md
cat lint.md
```

### `diff` 结果不准确

像素 diff 对环境敏感：
- 确保设计图和渲染图尺寸比例一致
- 字体渲染差异会导致误报
- 使用 `--threshold` 调整灵敏度（默认 8）

### CLI 与 Skill 版本不匹配

```bash
ruby-figma-bridge --version
# 对照 SKILL.md 头部的 requires: ruby-figma-bridge >= X, < Y
```

升级 CLI：
```bash
gem install ruby-figma-bridge --version "~> 0.8"
```

## 安全相关

### 如何确认本次写操作是安全的？

1. 先 `ruby-figma-bridge snapshot <url>` 存快照
2. 写操作后 `ruby-figma-bridge sync <url>` 对比差异
3. 确认差异符合预期后再 `ruby-figma-bridge version` 存档

### 如何恢复误操作？

Figma 有版本历史。用 `ruby-figma-bridge version` 存档后可在 Figma 界面回滚到任意历史版本。
