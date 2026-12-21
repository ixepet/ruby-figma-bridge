#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-new-file
# @desc 新建空白 Figma 文件（create_new_file）。plan_key 缺省时自动从 whoami 选一个可写 plan。
# @usage ruby bin/ruby-figma figma-new-file --name="我的设计" --editor_type=design
#        ruby bin/ruby-figma figma-new-file --name="白板" --editor_type=figjam
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "name" => "figma-bridge 新文件",
  "editor_type" => "design", # design | figjam | slides | figspec | figmake
  "plan_key" => "",           # 留空自动从 whoami 选择
  "project_id" => ""          # 可选
}

def main
  client = RubyFigmaBridge.connect
  plan_key = ARGS["plan_key"].to_s
  plan_key = RubyFigmaBridge.default_plan_key(client) if plan_key.empty?
  res = RubyFigmaBridge::Figma.new(client, "").create_new_file(
    file_name: ARGS["name"],
    plan_key: plan_key,
    editor_type: ARGS["editor_type"],
    project_id: ARGS["project_id"].to_s.empty? ? nil : ARGS["project_id"]
  )
  puts JSON.pretty_generate({ plan_key: plan_key, result: res })
  url = res["file_url"] || res["fileUrl"] || (res["file_key"] ? "https://www.figma.com/design/#{res['file_key']}" : nil)
  warn "文件已创建: #{url}" if url
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
