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

### 401 / auth failure when using a `figd_*` personal access token

`figd_*` tokens are Figma personal access tokens — the remote MCP server expects them in the
`X-Figma-Token` header, not `Authorization: Bearer`. Since v0.12.7 this is handled automatically:
the default `auth_header = "auto"` sends any `figd_`-prefixed token via `X-Figma-Token`.
Only force a style explicitly when needed:

```toml
[mcp_servers.figma]
use_remote = true
bearer_token_env_var = "FIGMA_ACCESS_TOKEN"
auth_header = "x-figma-token"   # or "bearer" / "none" to force
```
```bash
export FIGMA_ACCESS_TOKEN=figd_xxx
```

`auth_header` accepts `auto` (default) / `bearer` / `x-figma-token` / `none`.

### Where to get a token / recommended connection order

1. **Reuse an existing remote OAuth session (preferred)**: if Claude Code or Codex CLI has already
   completed Figma remote OAuth (`claude mcp add --transport http figma https://mcp.figma.com/mcp` +
   browser login, or `codex mcp login figma`), reuse that **OAuth access token** (not a PAT) —
   export it and point `bearer_token_env_var` at it. See the respective client's docs for where it
   stores the credential.
2. **Figma personal access token (`figd_*`)**: create one in Figma account settings; with the default
   `auth_header = "auto"` it is automatically sent via `X-Figma-Token`.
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

### 用 `figd_*` 个人访问令牌时 401 / 鉴权失败

`figd_*` 是 Figma 个人访问令牌——远程 MCP server 要求它走 `X-Figma-Token` 头，而不是
`Authorization: Bearer`。v0.12.7 起自动处理：默认 `auth_header = "auto"` 会把 `figd_` 开头的
令牌自动改走 `X-Figma-Token`。仅在需要强制时才显式指定：

```toml
[mcp_servers.figma]
use_remote = true
bearer_token_env_var = "FIGMA_ACCESS_TOKEN"
auth_header = "x-figma-token"   # 或 "bearer" / "none" 强制
```
```bash
export FIGMA_ACCESS_TOKEN=figd_xxx
```

`auth_header` 可选 `auto`（默认）/ `bearer` / `x-figma-token` / `none`。

### 令牌从哪来 / 推荐连接顺序

1. **复用已有远程 OAuth（优先）**：若 Claude Code 或 Codex CLI 已完成 Figma 远程 OAuth
   （`claude mcp add --transport http figma https://mcp.figma.com/mcp` + 浏览器授权，或
   `codex mcp login figma`），可复用那个 **OAuth access token**（注意不是 PAT）——导出后让
   `bearer_token_env_var` 指向它；凭据存放位置见对应客户端文档。
2. **Figma 个人访问令牌（`figd_*`）**：在 Figma 账号设置里创建；默认 `auth_header = "auto"`
   会自动改走 `X-Figma-Token`。
3. **本地桌面兜底（免 token）**：当前环境远程鉴权走不通时，在 Figma 桌面端启用 desktop MCP server
   （Dev Mode → 右侧栏）并设 `use_remote = false`——直接复用桌面端登录态，完全不碰 token。

`ruby-figma-bridge doctor` 会显示配置期望的 token 环境变量、是否已设置、以及实际生效的鉴权样式。

### `配置里缺少 [mcp_servers.figma]`

配置文件必须包含：

```toml
[mcp_servers.figma]
url = "http://127.0.0.1:3845/mcp"
```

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
