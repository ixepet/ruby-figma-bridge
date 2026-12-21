#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-plugins
# @desc 生成式插件（generative plugin）账号库管理：list / get / create / update。
#       生成式插件是"能修改画布的可运行工具"（区别于 shader）。脚手架创建后用 update 替换 code.ts/ui.html。
# @usage ruby bin/ruby-figma figma-plugins --cmd=list
#        ruby bin/ruby-figma figma-plugins --cmd=create --name="批量重命名" --desc="…"
#        ruby bin/ruby-figma figma-plugins --cmd=update --id=<id> --code_ts=./code.ts --commit_message="…"
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "cmd" => "list",            # list | get | create | update
  "plan_key" => "",
  "id" => "",
  "name" => "",
  "desc" => "",
  "code_ts" => "",            # update: code.ts 路径
  "ui_html" => "",            # update: ui.html 路径
  "commit_message" => "update plugin"
}

def main
  client = RubyFigmaBridge.connect
  plan_key = ARGS["plan_key"].to_s
  plan_key = RubyFigmaBridge.default_plan_key(client) if plan_key.empty?
  figma = RubyFigmaBridge::Figma.new(client, "")
  res =
    case ARGS["cmd"]
    when "list"   then figma.list_generative_plugins(plan_key: plan_key)
    when "get"    then figma.get_generative_plugin(id: ARGS["id"], include_source: true)
    when "create" then figma.create_generative_plugin(name: ARGS["name"], description: ARGS["desc"], plan_key: plan_key)
    when "update"
      files = []
      files << { "path" => "code.ts", "content" => File.read(ARGS["code_ts"]) } if ARGS["code_ts"].to_s != ""
      files << { "path" => "ui.html", "content" => File.read(ARGS["ui_html"]) } if ARGS["ui_html"].to_s != ""
      figma.update_generative_plugin(id: ARGS["id"], commit_message: ARGS["commit_message"], files: files,
                                     name: ARGS["name"].to_s.empty? ? nil : ARGS["name"],
                                     description: ARGS["desc"].to_s.empty? ? nil : ARGS["desc"])
    else abort "未知子命令: #{ARGS['cmd']}"
    end
  puts JSON.pretty_generate({ plan_key: plan_key, result: res })
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
