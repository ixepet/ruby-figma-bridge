#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-lint
# @desc 图层组织体检：按 docs/layer-organization.md 的规范检查结构树
#       （分区前缀/默认名可寻址性/浮层 z 序/弹窗背景克隆帧/toast 置顶等 R1-R10），
#       输出 markdown 报告；存在 error 级问题时进程退出码为 1（可作 CI 门禁）。
#       规范全文见 docs/layer-organization.md，经验出处见 docs/execution-report-还原度与图层组织-2026-12.md。
# @usage ruby bin/ruby-figma figma-lint "https://www.figma.com/design/KEY/F?node-id=809-2" --out=lint.md
#        离线模式（不连 MCP，直接体检已保存的 metadata XML）：
#        ruby bin/ruby-figma figma-lint --file=meta.xml --out=lint.md
#        CI 门禁（warn 升级为 error）：--strict=true
require_relative "../lib/ruby_figma_bridge"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "file" => nil,   # 离线模式：直接读取已保存的 get_metadata XML 文件
  "out" => nil,    # 报告输出路径（同时打印到 stdout）
  "strict" => false
}

def main
  strict = ARGS["strict"] == true || %w[1 true yes].include?(ARGS["strict"].to_s.downcase)
  if ARGS["file"] && !ARGS["file"].to_s.empty?
    report = RubyFigmaBridge::LayerLint.lint_file(ARGS["file"], strict: strict)
    title = "figma-lint 报告（离线文件 #{ARGS["file"]}）"
  else
    p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
    raise ArgumentError, "请提供带 ?node-id= 的节点链接，或用 --file= 离线体检" unless p.node_id
    client = RubyFigmaBridge.connect
    figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "图层组织体检 figma-lint")
    meta = figma.get_metadata(node_id: p.node_id)
    report = RubyFigmaBridge::LayerLint.lint_metadata(meta, strict: strict)
    title = "figma-lint 报告 #{p.file_key} ##{p.node_id}"
  end

  md = RubyFigmaBridge::LayerLint.format_markdown(report, title: title)
  if ARGS["out"] && !ARGS["out"].to_s.empty?
    File.write(ARGS["out"], md)
    puts "报告已写入 #{ARGS["out"]}"
  end
  puts md

  errors = report[:issues].count { |i| i.severity == "error" }
  if errors > 0
    warn "figma-lint: 存在 #{errors} 个 error 级问题（R5 浮层 z 序 / strict 模式下的 warn）"
    exit 1
  end
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
