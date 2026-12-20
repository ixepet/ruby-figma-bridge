#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-doctor
# @desc 环境自检：ruby 版本、toml-rb、vips CLI、TOML 配置、skills 指向的脚本、CLI 命令清单；--ping=1 会真的连一次 MCP 握手。
# @usage ruby bin/figma figma-doctor            # 本地检查
#        ruby bin/figma figma-doctor --ping=true  # 含连通性检查
require_relative "../lib/figma_bridge"
require "json"

ARGS = {
  "ping" => false
}

def main
  root = File.expand_path("..", __dir__)
  checks = []
  ok = lambda do |name, pass, detail = ""|
    checks << { name: name, pass: !!pass, detail: detail }
  end

  ok.call("ruby >= 2.6", RUBY_VERSION >= "2.6", RUBY_VERSION)
  begin
    require "toml-rb"
    ok.call("toml-rb 可加载", true, "TOML 配置可解析")
  rescue LoadError
    ok.call("toml-rb 可加载", false, "gem install --user-install toml-rb")
  end
  ok.call("vips CLI 可用（像素 diff）", FigmaBridge::PixelDiff.vips_available?,
          FigmaBridge::PixelDiff.vips_available? ? FigmaBridge::PixelDiff.vips_bin : "未找到 vips，安装 libvips（如 brew install vips）")
  begin
    bin = FigmaBridge::PixelDiff.vipsheader_bin
    ok.call("vipsheader 可用（尺寸探测）", true, bin)
  rescue FigmaBridge::DiffError => e
    ok.call("vipsheader 可用（尺寸探测）", false, "#{e.message}；安装完整 libvips（如 brew install vips）")
  end
  begin
    cfg = FigmaBridge.load_config
    srv = (cfg["mcp_servers"] || cfg["mcpServers"])["figma"]
    ok.call("config/mcp.toml 可解析", !!srv, "url=#{FigmaBridge.cfg_get(srv, 'url')}")
    missing = (cfg["skills"] || {}).reject { |_, path| File.exist?(File.join(root, path)) }
    ok.call("skills 全部指向真实脚本", missing.empty?, missing.empty? ? "#{cfg['skills'].length} 个" : "缺失: #{missing.keys.join(',')}")
    ok.call("tools 清单 >= 60", (cfg["tools"] || []).length >= 60, "#{(cfg['tools'] || []).length} 个")
  rescue StandardError => e
    ok.call("config/mcp.toml 可解析", false, e.message)
  end
  scripts = Dir[File.join(root, "scripts/*.rb")]
  ok.call("脚本数量", scripts.length >= 20, "#{scripts.length} 个脚本")
  if ARGS["ping"] == true
    begin
      client = FigmaBridge.connect
      client.connect!
      w = FigmaBridge::McpClient.unwrap(client.call_tool("whoami", {}))
      w = w["whoami"] if w.is_a?(Hash) && w["whoami"].is_a?(Hash)
      ok.call("MCP 握手 + whoami", true, (w["email"] || w["handle"]).to_s)
    rescue StandardError => e
      ok.call("MCP 握手 + whoami", false, e.message[0, 120])
    end
  end

  puts JSON.pretty_generate(checks: checks, all_pass: checks.all? { |c| c[:pass] })
  checks.each { |c| warn format("%-4s %-34s %s", c[:pass] ? "PASS" : "FAIL", c[:name], c[:detail]) }
  exit(checks.all? { |c| c[:pass] } ? 0 : 1)
end

if __FILE__ == $PROGRAM_NAME || ENV["FIGMA_BRIDGE_CLI"]
  ARGS.merge!(FigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
