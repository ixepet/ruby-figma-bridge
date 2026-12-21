#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-assets
# @desc 下载节点资产（download_assets）：整节点导出图 + 原始位图 rawImages + 矢量 svgAssets。
#       官方要求：代码里的图片/图标必须落到本地项目目录，不能引用 Figma 临时 URL。
#       脚本会把返回的临时下载地址整理成 curl 命令，直接在有网终端执行即可落地。
# @usage ruby scripts/figma-assets.rb                       （下载命令写入 stdout，可重定向到文件执行）
#        ruby scripts/figma-assets.rb --download=true --out_dir=src/assets   （直接落盘，借鉴 Framelink）
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "format" => "png",   # png | jpg | svg | pdf，留空则用节点上配置的导出设置
  "scale" => 2,        # 导出倍率，留空用节点配置或 1
  "download" => false, # true=用 Net::HTTP 直接把资产写到 out_dir（Figma 临时 URL 会过期，尽快落盘）
  "out_dir" => "."     # download=true 时的目标目录（沙箱：只允许写该目录内）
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

  if ARGS["download"] == true || ARGS["download"].to_s == "true"
    saved = []
    failed = []
    urls.each_with_index do |u, i|
      begin
        path = RubyFigmaBridge::Util.download_file(u, ARGS["out_dir"], format("asset-%03d", i), default_ext: ARGS["format"])
        saved << path
      rescue StandardError => e
        failed << { url: u, error: e.message }
      end
    end
    puts JSON.pretty_generate({ downloaded: saved, failed: failed })
    warn "\n# 已落盘 #{saved.size} 个资产到 #{File.expand_path(ARGS['out_dir'])}#{failed.empty? ? '' : "（失败 #{failed.size} 个，见上）"}"
    exit(failed.empty? ? 0 : 1)
  end

  warn "\n# 下载命令（在有网终端执行，按 imageHash/format 存正确扩展名）:"
  urls.each_with_index { |u, i| warn "curl -L -o asset-#{i}.bin '#{u}'" }
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
