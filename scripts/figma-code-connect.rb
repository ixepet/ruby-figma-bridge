#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-code-connect
# @desc 【双向桥】对应官方 skill `figma-code-connect`（CC/Codex 建立 Figma↔代码组件映射的标准流程）：
#   1. get_code_connect_map          查看已有映射
#   2. get_code_connect_suggestions    AI 建议未映射组件的映射
#   3. get_context_for_code_connect    组件属性/变体结构（写 .figma.ts 模板用）
#   4. ARGS["mappings"] 非空时 → send_code_connect_mappings 批量保存（务必先人工确认建议）
#   本地仓库侧的 .figma.ts 模板文件用官方 CLI 发布：npx figma connect publish
# @usage ruby scripts/figma-code-connect.rb
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "mappings" => [] # 确认后填入: [{"nodeId"=>"1:2","componentName"=>"Button/Primary","source"=>"src/components/Button.tsx","label"=>"React"}]
}

def main
  target = RubyFigmaBridge.resolve_target(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, target[:file_key],
                                  description: "Code Connect：读取/建议/保存 Figma-代码映射")
  existing = figma.get_code_connect_map(node_id: target[:node_id])
  suggestions = figma.get_code_connect_suggestions(node_id: target[:node_id])
  structure = begin
    figma.get_context_for_code_connect(node_id: target[:node_id])
  rescue RubyFigmaBridge::McpError => e
    { "skipped" => e.message }
  end
  saved = nil
  if ARGS["mappings"].is_a?(Array) && !ARGS["mappings"].empty?
    saved = figma.send_code_connect_mappings(node_id: target[:node_id], mappings: ARGS["mappings"])
  end
  puts JSON.pretty_generate({
    target: target,
    existing_map: existing,
    suggestions: suggestions,
    component_structure: structure,
    saved_mappings: saved,
    next_step: ARGS["mappings"].empty? ?
      "人工确认 suggestions 后，把确认的映射填入 ARGS['mappings'] 再跑一次即可保存；本地仓库执行 npx figma connect publish 发布 .figma 模板" :
      "映射已保存"
  })
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
