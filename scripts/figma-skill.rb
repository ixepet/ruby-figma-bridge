#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-skill
# @desc 创建个人 Custom Skill 到 Figma plan（create_custom_skill）。官方要求创建前必须向用户展示完整预览并确认，
#       所以本脚本默认只打印预览；带 --yes 才真正保存。
# @usage ruby bin/ruby-figma figma-skill --cmd=create --name="my-workflow" --desc="…" --body_file=SKILL.md [--yes]
#        ruby bin/ruby-figma figma-skill --cmd=edit --skill_id=123 --name="…" --desc="…" --body_file=SKILL.md [--yes]
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "cmd" => "create",          # create | edit
  "plan_key" => "",
  "skill_id" => "",
  "name" => "",
  "desc" => "",
  "body" => "",
  "body_file" => "",
  "yes" => false
}

def main
  client = RubyFigmaBridge.connect
  plan_key = ARGS["plan_key"].to_s
  plan_key = RubyFigmaBridge.default_plan_key(client) if plan_key.empty? && ARGS["cmd"] == "create"
  body = ARGS["body"].to_s
  body = File.read(ARGS["body_file"]) if ARGS["body_file"].to_s != ""
  abort "缺少 --body 或 --body_file" if body.empty?
  preview = { cmd: ARGS["cmd"], plan_key: plan_key, skill_id: ARGS["skill_id"],
              name: ARGS["name"], description: ARGS["desc"], body_chars: body.length }
  puts JSON.pretty_generate(preview)
  puts "----- 完整指令预览 -----\n#{body}\n------------------------"
  unless ARGS["yes"] == true
    warn "仅预览，未保存。确认后加 --yes 再跑一次。"
    return
  end
  figma = RubyFigmaBridge::Figma.new(client, "")
  res =
    if ARGS["cmd"] == "create"
      figma.create_custom_skill(name: ARGS["name"], description: ARGS["desc"], body: body, plan_key: plan_key)
    else
      figma.edit_custom_skill(skill_id: ARGS["skill_id"], name: ARGS["name"], description: ARGS["desc"], body: body)
    end
  puts JSON.pretty_generate({ saved: res })
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
