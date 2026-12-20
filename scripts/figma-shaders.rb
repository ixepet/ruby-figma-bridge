#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-shaders
# @desc Shader 库管理（WebGPU shader fill/effect，可在文件里用 figma.importShaderById 应用）。
#   子命令：list（账号库，需 planKey，缺省自动选）/ list-file（某文件里用到的）/ get(id) /
#           create(name, kind=fill|effect) / update(id, kind, --main_ts=main.ts 路径, commit_message)
# @usage ruby bin/figma figma-shaders --cmd=list
#        ruby bin/figma figma-shaders --cmd=list-file --url="https://www.figma.com/design/<key>/<name>"
#        ruby bin/figma figma-shaders --cmd=create --name="流体渐变" --kind=fill --desc="…"
#        ruby bin/figma figma-shaders --cmd=update --id=<id> --kind=fill --main_ts=./main.ts --commit_message="…"
require_relative "../lib/figma_bridge"
require "json"

ARGS = {
  "cmd" => "list",            # list | list-file | get | create | update
  "url" => "",
  "plan_key" => "",
  "id" => "",
  "version" => "",
  "name" => "",
  "desc" => "",
  "kind" => "fill",           # fill | effect
  "main_ts" => "",            # update 时 main.ts 文件路径
  "commit_message" => "update shader",
  "animated" => nil,         # true/false
  "mouse" => nil              # true/false
}

def main
  client = FigmaBridge.connect
  cmd = ARGS["cmd"]
  plan_key = ARGS["plan_key"].to_s
  plan_key = FigmaBridge.default_plan_key(client) if plan_key.empty?
  figma = FigmaBridge::Figma.new(client, "")
  res =
    case cmd
    when "list"
      figma.list_shaders(plan_key: plan_key)
    when "list-file"
      p = FigmaBridge.parse_figma_url(ARGS["url"])
      f2 = FigmaBridge::Figma.new(client, p.file_key, description: "查看文件中的 shaders")
      f2.list_file_shaders
    when "get"
      figma.get_shader(id: ARGS["id"], version: ARGS["version"].to_s.empty? ? nil : ARGS["version"], include_source: true)
    when "create"
      figma.create_shader(name: ARGS["name"], description: ARGS["desc"], plan_key: plan_key, kind: ARGS["kind"])
    when "update"
      main_ts = ARGS["main_ts"].to_s.empty? ? nil : File.read(ARGS["main_ts"])
      figma.update_shader(
        id: ARGS["id"], kind: ARGS["kind"], main_ts: main_ts,
        name: ARGS["name"].to_s.empty? ? nil : ARGS["name"],
        description: ARGS["desc"].to_s.empty? ? nil : ARGS["desc"],
        is_animated: ARGS["animated"], uses_mouse: ARGS["mouse"],
        commit_message: ARGS["commit_message"]
      )
    else
      abort "未知子命令: #{cmd}"
    end
  puts JSON.pretty_generate({ plan_key: plan_key, result: res })
end

if __FILE__ == $PROGRAM_NAME || ENV["FIGMA_BRIDGE_CLI"]
  ARGS.merge!(FigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
