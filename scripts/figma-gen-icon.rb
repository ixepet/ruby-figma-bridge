#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-gen-icon
# @desc 文生【矢量】图标/插画（generate_vector_illustration），生成可编辑矢量节点，可放进指定父节点。
#       付费能力：消耗 Figma AI credits。生成后自动跑一次 get_design_context，把产出里的 SVG asset 抽出来，
#       提示下一步用 figma-assets 落地到本地（官方规则：代码里禁止写 Figma 临时资产 URL）。
# @usage ruby bin/ruby-figma figma-gen-icon "https://www.figma.com/design/<fileKey>/<name>" \
#          --prompt="rocket, flat icon, blue" --kind=icon --width=96 --height=96 --parent_node_id="1:2"
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName",
  "prompt" => "a rocket launching, flat vector icon, minimal shapes, blue",
  "kind" => "icon",            # icon | illustration
  "width" => 96,
  "height" => 96,
  "parent_node_id" => "",     # 可选，放进已有节点
  "page_id" => ""             # 可选，目标页面
}

# 从 design_context 文本里抽取资产 URL（assetPathPrefix/xxx.svg 形式）
def extract_asset_urls(text)
  urls = text.to_s.scan(%r{https://www\.figma\.com/api/mcp/asset/[^\s"'`]+}).uniq
  urls += text.to_s.scan(/\$\{assetPathPrefix\}\/([^\s"'`]+)/).flatten.map { |f| "asset-file: #{f}" }
  urls.uniq
end

def main
  p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "AI 矢量图标: #{ARGS['prompt'][0, 40]}")
  warn "⚠️  该调用会消耗 Figma AI credits（付费能力）"
  gen = figma.generate_vector_illustration(
    prompt: ARGS["prompt"],
    kind: ARGS["kind"],
    width: ARGS["width"].to_i,
    height: ARGS["height"].to_i,
    parent_node_id: ARGS["parent_node_id"].to_s.empty? ? nil : ARGS["parent_node_id"].tr("-", ":"),
    current_page_id: ARGS["page_id"].to_s.empty? ? nil : ARGS["page_id"]
  )
  puts JSON.pretty_generate({ generated: gen })
  node_id = gen["nodeId"] || gen["node_id"]
  return unless node_id
  dc = figma.get_design_context(node_id: node_id)
  assets = extract_asset_urls(JSON.generate(dc))
  puts JSON.pretty_generate({ design_context_assets: assets,
                              next_step: "用 figma-assets 把资产下载到本地项目目录（禁止把临时 URL 写进代码）" })
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
