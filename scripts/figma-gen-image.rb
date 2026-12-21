#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-gen-image
# @desc 文生图，直接生成到 Figma 文件里（generate_image）。付费能力：每次调用消耗 Figma AI credits。
#       不传 --node_id 时新建图片 frame；传了则替换该节点的图片 fill（不改变尺寸）。
# @usage ruby bin/ruby-figma figma-gen-image "https://www.figma.com/design/<fileKey>/<name>" \
#          --prompt="星空下的山间小屋，电影感光影" --width=1024 --height=1024
#        ruby bin/ruby-figma figma-gen-image "..." --prompt="新背景" --node_id="12:34" --model="gemini-3.1-flash-image"
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName",
  "prompt" => "a rocket launching over mountains, flat illustration, blue palette",
  "model" => "",              # gpt-image-2.5-flare(默认) | gpt-image-2.5-sunburst | gemini-3.1-flash-image | gemini-3.1-flash-lite-image
  "width" => 1024,
  "height" => 1024,
  "node_id" => ""             # 替换已有节点的图片 fill
}

def main
  p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "AI 文生图进文件: #{ARGS['prompt'][0, 40]}")
  warn "⚠️  该调用会消耗 Figma AI credits（付费能力）"
  res = figma.generate_image(
    prompt: ARGS["prompt"],
    model: ARGS["model"].to_s.empty? ? nil : ARGS["model"],
    width: ARGS["width"].to_i,
    height: ARGS["height"].to_i,
    node_id: ARGS["node_id"].to_s.empty? ? nil : ARGS["node_id"].tr("-", ":")
  )
  puts JSON.pretty_generate(res)
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
