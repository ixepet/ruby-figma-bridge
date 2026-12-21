#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-version
# @desc 保存 Figma 文件版本（save_file_version）——每次阶段性改动后存档留痕。
# @usage ruby bin/ruby-figma figma-version "https://www.figma.com/design/<fileKey>/<name>" --title="v2 打磨完成" --description="…"
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName",
  "title" => "bridge 存档",
  "description" => ""
}

def main
  p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "保存文件版本: #{ARGS['title']}")
  res = figma.save_file_version(title: ARGS["title"], description: ARGS["description"])
  puts JSON.pretty_generate(res)
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
