#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-screenshot
# @desc 高清截图某节点（get_screenshot），用于"实现后 vs 设计稿"的视觉对比闭环。
#       默认 enableBase64Response=true：把 base64 写入本地 PNG 文件（沙箱/无 curl 场景直接可用）。
# @usage ruby scripts/figma-screenshot.rb
require_relative "../lib/ruby_figma_bridge"
require "json"
require "base64"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "max_dimension" => 2048,
  "contents_only" => false,
  "out" => "screenshot.png"
}

def find_base64(obj)
  case obj
  when Hash
    obj.each do |k, v|
      return v if k =~ /base64/i && v.is_a?(String) && v.length > 100
      r = find_base64(v)
      return r if r
    end
  when Array
    obj.each { |v| r = find_base64(v); return r if r }
  end
  nil
end

def main
  target = RubyFigmaBridge.resolve_target(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, target[:file_key], description: "截取节点高清图用于视觉对比")
  shot = figma.get_screenshot(node_id: target[:node_id],
                              max_dimension: ARGS["max_dimension"],
                              contents_only: ARGS["contents_only"],
                              enable_base64: true)
  b64 = find_base64(shot)
  if b64
    File.binwrite(ARGS["out"], Base64.decode64(b64))
    warn "已写入 #{ARGS['out']}（#{(File.size(ARGS['out']) / 1024.0).round(1)} KB）"
  else
    warn "响应中没有内联 base64，原始返回如下："
  end
  puts JSON.pretty_generate({ target: target, screenshot: shot })
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
