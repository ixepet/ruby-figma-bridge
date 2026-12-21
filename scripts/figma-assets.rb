#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-assets
# @desc 下载节点资产（download_assets）：整节点导出图 + 原始位图 rawImages + 矢量 svgAssets。
#       官方要求：代码里的图片/图标必须落到本地项目目录，不能引用 Figma 临时 URL。
#       脚本会把返回的临时下载地址整理成 curl 命令，直接在有网终端执行即可落地。
# @usage ruby scripts/figma-assets.rb  （下载命令写入 stdout，可重定向到文件执行）
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "format" => "png",   # png | jpg | svg | pdf，留空则用节点上配置的导出设置
  "scale" => 2         # 导出倍率，留空用节点配置或 1
}

def collect_urls(obj, out = [])
  case obj
  when Hash
    obj.each do |k, v|
      if k =~ /url/i && v.is_a?(String) && v.start_with?("http")
        out << v
      else
        collect_urls(v, out)
      end
    end
  when Array
    obj.each { |v| collect_urls(v, out) }
  end
  out.uniq
end

def main
  target = RubyFigmaBridge.resolve_target(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, target[:file_key], description: "下载节点资产到本地项目")
  assets = figma.download_assets(
    node_id: target[:node_id],
    default_format: ARGS["format"].to_s.empty? ? nil : ARGS["format"],
    default_scale: ARGS["scale"]
  )
  urls = collect_urls(assets)
  puts JSON.pretty_generate({ target: target, assets: assets })
  warn "\n# 下载命令（在有网终端执行，按 imageHash/format 存正确扩展名）:"
  urls.each_with_index { |u, i| warn "curl -L -o asset-#{i}.bin '#{u}'" }
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
