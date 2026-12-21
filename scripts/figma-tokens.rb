#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-tokens
# @desc 导出节点的 Figma Variables / 设计 token（get_variable_defs），
#       输出扁平表 {"collection/name" => value}，可另存为 tokens.json / tokens.css，
#       让代码与设计共用同一套语言（CC/Codex 最佳实践）。
# @usage ruby scripts/figma-tokens.rb
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2"
}

def flatten(obj, prefix = "", out = {})
  return out unless obj.is_a?(Hash)
  obj.each do |k, v|
    if v.is_a?(Hash)
      flatten(v, "#{prefix}#{k}/", out)
    else
      out["#{prefix}#{k}"] = v
    end
  end
  out
end

def main
  target = RubyFigmaBridge.resolve_target(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, target[:file_key], description: "导出设计 token")
  vars = figma.get_variable_defs(node_id: target[:node_id])
  puts JSON.pretty_generate({ target: target, raw: vars, flat: flatten(vars) })
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
