#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-doctor
# @desc 环境自检（Phase 2 重写）：
#       - 检查项：ruby/toml-rb/rexml、vips/vipsheader/node/playwright、config 多级查找、MCP 握手
#       - 缺失的外部依赖（vips/node/playwright）给修复 hint，不直接失败（warn 状态）
#       - --json 输出稳定结构 {ok, checks:[{name,status,detail,hint}]}，供 Agent 程序化决策
#       - 打印当前命中的配置文件路径及来源
# @usage figma-bridge doctor              # 本地检查（human 可读输出）
#        figma-bridge doctor --json       # 稳定 JSON 输出
#        figma-bridge doctor --ping=true  # 含 MCP 握手 + whoami
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "ping" => false,
  "json" => false,
  "config" => nil
}

def main
  root = File.expand_path("..", __dir__)
  checks = []

  # status: "pass" | "warn" | "fail"
  # fail  → 关键问题，exit 1
  # warn  → 缺失可选依赖，给 hint 但不失败
  # pass  → 一切正常
  add = lambda do |name, status, detail = "", hint = ""|
    checks << { name: name, status: status, detail: detail, hint: hint }
  end

  # --- Ruby 环境 ---
  if RUBY_VERSION >= "2.6"
    add.call("ruby", "pass", RUBY_VERSION)
  else
    add.call("ruby", "fail", RUBY_VERSION, "需要 Ruby >= 2.6，请升级")
  end

  # --- toml-rb ---
  begin
    require "toml-rb"
    add.call("toml-rb", "pass", "TOML 配置可解析")
  rescue LoadError
    add.call("toml-rb", "fail", "未安装", "gem install --user-install toml-rb")
  end

  # --- rexml ---
  begin
    require "rexml/document"
    add.call("rexml", "pass", REXML::VERSION)
  rescue LoadError
    add.call("rexml", "fail", "未安装", "gem install --user-install rexml")
  end

  # --- vips（可选，缺失 warn 不 fail；chunky_png 驱动可兜底）---
  img_status = RubyFigmaBridge::ImageDiff::Selector.status
  if img_status[:vips_available]
    add.call("vips", "pass", img_status[:vips_path])
  else
    add.call("vips", "warn", "未找到", "#{RubyFigmaBridge::PixelDiff.install_hint}（更快；缺失时 diff 自动回退 chunky_png）")
  end

  # --- chunky_png 驱动（纯 Ruby 兜底）---
  if img_status[:chunky_available]
    require "chunky_png"
    add.call("chunky_png", "pass", ChunkyPNG::VERSION)
  else
    add.call("chunky_png", "warn", "未安装", "gem install chunky_png（无 vips 机器的像素 diff 兜底）")
  end

  # --- vipsheader（可选，缺失 warn 不 fail）---
  begin
    bin = RubyFigmaBridge::PixelDiff.vipsheader_bin
    add.call("vipsheader", "pass", bin)
  rescue RubyFigmaBridge::DiffError => e
    add.call("vipsheader", "warn", e.message[0, 80], "#{RubyFigmaBridge::PixelDiff.install_hint}（包含 vipsheader）")
  end

  # --- node（可选，缺失 warn 不 fail）---
  node_path = `which node 2>/dev/null`.strip
  if !node_path.empty?
    node_version = `node --version 2>/dev/null`.strip
    add.call("node", "pass", node_version.empty? ? node_path : "#{node_version} (#{node_path})")
  else
    add.call("node", "warn", "未找到", "brew install node（Playwright 渲染验收需要）")
  end

  # --- playwright（可选，缺失 warn 不 fail）---
  pw_path = `which playwright 2>/dev/null`.strip
  if !pw_path.empty?
    add.call("playwright", "pass", pw_path)
  elsif !node_path.empty?
    # node 在但 playwright 不在，检查 npx playwright
    npx_pw = `npx playwright --version 2>/dev/null`.strip
    if !npx_pw.empty?
      add.call("playwright", "pass", "npx: #{npx_pw}")
    else
      add.call("playwright", "warn", "未找到", "npm install -g playwright 或 npm i -D playwright")
    end
  else
    add.call("playwright", "warn", "未找到", "先安装 node，再 npm install -g playwright")
  end

  # --- config 多级查找 ---
  config_path = ARGS["config"]
  begin
    cfg, found_path, source = RubyFigmaBridge::Config.load_with_source(config_path)
    source_label = {
      explicit: "--config 指定",
      env: "ENV[RUBY_FIGMA_BRIDGE_CONFIG]",
      project: "项目级 .ruby-figma-bridge/mcp.toml",
      user: "用户级 ~/.config/ruby-figma-bridge/mcp.toml",
      legacy_user: "旧版用户级 ~/.config/figma-bridge/mcp.toml",
      legacy_project: "旧版项目级 config/mcp.toml",
      example: "gem 示例配置（仅提示）"
    }[source] || source.to_s

    if source == :example
      add.call("config", "warn", "命中示例配置: #{found_path}",
               "请创建 ./.ruby-figma-bridge/mcp.toml 或 ~/.config/ruby-figma-bridge/mcp.toml")
    else
      add.call("config", "pass", "#{source_label}: #{found_path}")
    end

    # 检查关键字段
    srv = (cfg["mcp_servers"] || cfg["mcpServers"])["figma"]
    if srv.is_a?(Hash)
      url = RubyFigmaBridge::Config.cfg_get(srv, "url")
      add.call("config [mcp_servers.figma]", "pass", "url=#{url}")

      # 鉴权模式诊断：token 环境变量是否配置/已设置、auto 下实际生效的鉴权头
      token_env = RubyFigmaBridge::Config.cfg_get(srv, "bearer_token_env_var", "bearerTokenEnvVar").to_s
      auth_cfg = RubyFigmaBridge::Config.cfg_get(srv, "auth_header", "authHeader").to_s
      auth_cfg = "auto" if auth_cfg.empty?
      if token_env.empty?
        add.call("auth token", "warn", "未配置 bearer_token_env_var",
                 "本地桌面模式可免 token；远程 MCP 只接受 OAuth access token（获取顺序：claude/codex 登录复用 > 本地桌面兜底；figd_ PAT 仅限 REST API）")
      else
        token = ENV[token_env].to_s
        if token.empty?
          add.call("auth token", "warn", "#{token_env} 未设置",
                   "export #{token_env}=<OAuth access token>（远程 MCP 只接受 OAuth，figd_ PAT 实测 401；可复用 claude/codex 登录）；远程走不通就用本地桌面模式（免 token）")
        else
          style = auth_cfg == "auto" ? (token.start_with?("figd_") ? "X-Figma-Token" : "Bearer") : auth_cfg
          add.call("auth token", "pass", "#{token_env} 已设置（auth_header=#{auth_cfg} → #{style}）")
        end
      end
    else
      add.call("config [mcp_servers.figma]", "fail", "缺失", "配置中需要 [mcp_servers.figma] 段")
    end

    # skills 检查（仅旧版项目级配置有此字段）
    if cfg["skills"]
      missing = (cfg["skills"] || {}).reject { |_, path| File.exist?(File.join(root, path)) }
      if missing.empty?
        add.call("skills脚本指向", "pass", "#{cfg['skills'].length} 个")
      else
        add.call("skills脚本指向", "warn", "缺失: #{missing.keys.join(',')}", "检查 scripts/ 目录")
      end
    end

    # tools 清单检查
    tools_count = (cfg["tools"] || []).length
    if tools_count >= 60
      add.call("tools 清单", "pass", "#{tools_count} 个")
    else
      add.call("tools 清单", "warn", "#{tools_count} 个（期望 >= 60）", "参考 config/mcp.example.toml 补全")
    end
  rescue RubyFigmaBridge::McpError => e
    add.call("config", "fail", e.message[0, 120], "参考 config/mcp.example.toml 创建配置")
  end

  # --- 脚本完整性 ---
  scripts = Dir[File.join(root, "scripts/*.rb")]
  if scripts.length >= 20
    add.call("scripts", "pass", "#{scripts.length} 个脚本")
  else
    add.call("scripts", "warn", "#{scripts.length} 个（期望 >= 20）")
  end

  # --- MCP 握手（仅 --ping=true）---
  if ARGS["ping"] == true
    begin
      client = RubyFigmaBridge.connect(config_path)
      # 注意：RubyFigmaBridge.connect 内部已执行 connect!，此处禁止重复握手，
      # 否则本地 Dev Mode 服务会返回 "Server already initialized"（0.12.7 修复）
      tools = client.list_tools
      names = tools.map { |t| t["name"].to_s }
      si = client.server_info || {}
      if names.include?("whoami")
        w = RubyFigmaBridge::McpClient.unwrap(client.call_tool("whoami", {}))
        w = w["whoami"] if w.is_a?(Hash) && w["whoami"].is_a?(Hash)
        email = (w["email"] || w["handle"]).to_s
        add.call("MCP 握手 + whoami", "pass", email)

        # planKey 检查
        plan_key = w["planKey"] || w["plan_key"] || (w["plans"] && w["plans"].first)
        if plan_key
          add.call("planKey", "pass", plan_key.to_s)
        else
          add.call("planKey", "warn", "whoami 未返回 planKey")
        end
      else
        add.call("MCP 握手 + tools/list", "pass",
                 "#{si["name"] || "Figma MCP"} #{si["version"]}，#{tools.length} 个工具（当前服务无 whoami：本地 Dev Mode 服务工具集较小，属正常）")
      end
    rescue StandardError => e
      add.call("MCP 握手", "fail", e.message[0, 120],
               "检查 config 中的 url 是否正确，或 Figma Desktop Dev Mode 是否启用")
    end
  end

  # --- 输出 ---
  has_fail = checks.any? { |c| c[:status] == "fail" }
  has_warn = checks.any? { |c| c[:status] == "warn" }
  ok = !has_fail

  if ARGS["json"] == true
    # 稳定 JSON 结构：{ok, checks:[{name,status,detail,hint}], image_diff:{...}}
    puts JSON.pretty_generate({
      ok: ok,
      checks: checks.map { |c| { name: c[:name], status: c[:status], detail: c[:detail], hint: c[:hint] } },
      image_diff: {
        requested_driver: img_status[:requested_driver],
        effective_driver: img_status[:effective_driver],
        fallback_used: img_status[:fallback_used],
        vips: {
          available: img_status[:vips_available],
          path: img_status[:vips_path],
          hint: RubyFigmaBridge::ImageDiff::Selector::INSTALL_HINT
        },
        chunky_png: {
          available: img_status[:chunky_available],
          version: (defined?(ChunkyPNG::VERSION) ? ChunkyPNG::VERSION : nil)
        }
      }
    })
  else
    # Human 可读输出
    puts "figma-bridge doctor — 环境自检"
    puts ""
    checks.each do |c|
      icon = { "pass" => "PASS", "warn" => "WARN", "fail" => "FAIL" }[c[:status]]
      line = format("%-4s %-28s %s", icon, c[:name], c[:detail])
      line += "  → #{c[:hint]}" if c[:hint] && !c[:hint].empty? && c[:status] != "pass"
      puts line
    end
    puts ""
    if img_status[:effective_driver] == "vips"
      puts "image diff: vips (#{img_status[:vips_path]})"
    else
      puts "image diff: chunky_png (vips missing; install libvips for faster diff)"
    end
    puts "配置查找顺序："
    RubyFigmaBridge::Config.search_order_description.each { |s| puts "  #{s}" }
    puts ""
    if has_fail
      puts "结果: 存在关键问题（FAIL），请按 hint 修复后重试。"
    elsif has_warn
      puts "结果: 核心功能可用，部分可选依赖缺失（WARN），按 hint 安装可启用完整功能。"
    else
      puts "结果: 全部通过。"
    end
  end

  exit(ok ? 0 : 1)
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
