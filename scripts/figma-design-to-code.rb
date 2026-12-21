#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-design-to-code
# @desc 【主流程】对应官方 skill `figma-design-to-code`（Claude Code / Codex 实现 Figma 页面的标准姿势）：
#   1. 解析 URL → fileKey + nodeId
#   2. get_design_context   参考代码 + 截图 + 资产 URL（默认走 Code Connect）
#   3. get_variable_defs    设计 token
#   4. get_code_connect_map 已映射组件 → 必须复用代码库已有组件
#   5. get_screenshot       高清截图（base64 内联，便于和实现结果视觉对比）
#   6. get_interaction_context / get_motion_context（可选）原型交互与动效
#   输出一份"实现 brief"；资产落地用 figma-assets。
# @usage 修改 ARGS 后: ruby scripts/figma-design-to-code.rb
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "languages" => "typescript",
  "frameworks" => "react",
  "with_motion" => false
}

def main
  target = RubyFigmaBridge.resolve_target(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, target[:file_key],
                                  description: "design-to-code: 读取节点设计上下文，生成实现 brief")

  # 官方 skill 要求：调用 get_design_context 时带上 skillNames="figma-design-to-code"
  design = figma.get_design_context(node_id: target[:node_id],
                                   clientLanguages: ARGS["languages"],
                                   clientFrameworks: ARGS["frameworks"],
                                   skillNames: "figma-design-to-code")

  # sparse 响应不能直接实现：用 metadata 拿子节点 ID，批量补拉高保真上下文（官方 skill 原文）
  if JSON.generate(design).include?("sparse")
    meta = figma.get_metadata(node_id: target[:node_id])
    child_ids = meta.to_s.scan(/id="([^"]+)"/).flatten.uniq.reject { |x| x == target[:node_id] }
    extra = child_ids.first(20).map do |cid|
      begin
        figma.get_design_context(node_id: cid, skillNames: "figma-design-to-code")
      rescue StandardError
        nil
      end
    end.compact
    design = { parent: design, sparse_children_batch: extra,
               hint: "父节点响应 sparse，已按子节点批量补拉 #{extra.length} 个高保真响应" }
  end

  variables = begin
    figma.get_variable_defs(node_id: target[:node_id])
  rescue RubyFigmaBridge::McpError => e
    { "skipped" => e.message }
  end
  code_connect = begin
    figma.get_code_connect_map(node_id: target[:node_id])
  rescue RubyFigmaBridge::McpError => e
    { "skipped" => e.message }
  end
  screenshot = figma.get_screenshot(node_id: target[:node_id], max_dimension: 2048)
  interactions = begin
    figma.get_interaction_context(node_id: target[:node_id], mode: "overview")
  rescue RubyFigmaBridge::McpError
    nil
  end
  motion = ARGS["with_motion"] ? (figma.get_motion_context(node_id: target[:node_id], recursive: true) rescue nil) : nil

  brief = {
    target: target,
    design_context: design,
    design_tokens: variables,
    code_connect_map: code_connect,
    interactions: interactions,
    motion: motion,
    screenshot: screenshot,
    notes: [
      "design_context 里的参考代码必须适配到当前项目的组件/约定，不要原样粘贴",
      "code_connect_map 命中的节点必须复用代码库已有组件，禁止新建原语",
      "图片/图标资产用 figma-assets 下载到本地，禁止在代码里写 Figma 临时 URL",
      "实现完成后用 figma-verify（多断点截图 + vips 像素 diff）做还原度验收，迭代到趋近 0"
    ] + RubyFigmaBridge::FIDELITY_CHECKLIST
  }
  puts JSON.pretty_generate(brief)
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
