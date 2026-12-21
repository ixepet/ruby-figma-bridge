#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-pages
# @desc 列出 Figma 文件的顶层页面（get_metadata 不传 nodeId）。
#       对应 Claude Code 里直接说 "列出这个文件的页面"。
# @usage 修改 ARGS["url"] 后: ruby scripts/figma-pages.rb
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName"
}

def main
  p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "列出文件顶层页面")
  pages = figma.get_metadata
  puts JSON.pretty_generate({ file_key: p.file_key, pages: pages })
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
