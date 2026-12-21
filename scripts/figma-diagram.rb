#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-diagram
# @desc Mermaid 代码 → FigJam 图（generate_diagram）。fileKey 必须是 board 文件；
#       传 --new=true 会自动新建一个 FigJam 文件。返回链接会以 markdown 形式打印（官方要求展示给用户）。
# @usage ruby bin/ruby-figma figma-diagram --name="登录流程" --mermaid_file=flow.mmd
#        ruby bin/ruby-figma figma-diagram --url="https://www.figma.com/board/<key>/<name>" --name="架构图" \
#          --mermaid="flowchart LR; A[客户端] --> B[网关]; B --> C[服务];"
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "",                # FigJam board 链接；留空或 --new=true 时自动新建
  "new" => false,             # true=自动新建 FigJam 文件
  "name" => "diagram",
  "mermaid" => "flowchart LR; A[\"开始\"] --> B[\"处理\"]; B --> C[\"结束\"];",
  "mermaid_file" => ""         # 可选，从 .mmd 文件读
}

def main
  client = RubyFigmaBridge.connect
  board_key = nil
  if ARGS["new"] == true || ARGS["url"].to_s.empty?
    plan_key = RubyFigmaBridge.default_plan_key(client)
    f = RubyFigmaBridge::Figma.new(client, "").create_new_file(file_name: "#{ARGS['name']} (FigJam)", plan_key: plan_key, editor_type: "figjam")
    board_key = f["file_key"] || f["fileKey"]
    warn "已新建 FigJam 文件: #{f['file_url'] || f['fileUrl']}"
  else
    p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
    raise ArgumentError, "generate_diagram 需要 FigJam board 链接（/board/），当前是 /#{p.kind}/" unless p.kind == "board"
    board_key = p.file_key
  end
  mermaid = ARGS["mermaid"].to_s
  if ARGS["mermaid_file"].to_s != ""
    mermaid = File.read(ARGS["mermaid_file"])
  end
  figma = RubyFigmaBridge::Figma.new(client, board_key, description: "Mermaid 生成图: #{ARGS['name']}")
  res = figma.generate_diagram(board_file_key: board_key, name: ARGS["name"], mermaid_syntax: mermaid)
  puts JSON.pretty_generate(res)
  url = res["url"] || res["file_url"] || res["fileUrl"]
  warn "🔗 图已生成，打开编辑: [#{ARGS['name']}](#{url})" if url
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
