#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-inspect
# @desc 查看某节点（或页面）的结构树（get_metadata XML），用于钻取子节点 ID。
#       典型用法：先 inspect 拿子节点，再对子节点跑 figma-design-to-code。
# @usage ruby scripts/figma-inspect.rb
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2"
}

def main
  p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
  raise ArgumentError, "请提供带 ?node-id= 的节点链接" unless p.node_id
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "查看节点结构树")
  meta = figma.get_metadata(node_id: p.node_id)
  puts JSON.pretty_generate({ file_key: p.file_key, node_id: p.node_id, meta: meta })
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
