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

像素 diff 功能需要 libvips：

```bash
brew install vips
```

缺失时 `diff` 命令不可用，但其他命令不受影响。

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
cp <gem_path>/config/mcp.example.toml ~/.config/figma-bridge/mcp.toml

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
