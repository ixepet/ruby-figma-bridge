#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-diff
# @desc 【像素级还原度对比】用系统 vips CLI 比较"Figma 设计截图 vs 本地渲染截图"：
#       自动把渲染图缩放到设计图尺寸 → 逐像素相减 → 输出热力图 + 不一致像素占比/均值/最大差。
#       这是 Codex 官方工作流里 "Playwright 截图 vs Figma 参考图" 的本地平替。
# @usage 先跑 figma-screenshot 拿设计图；本地渲染页面截图保存为 render.png
#        ruby bin/ruby-figma figma-diff --design=design.png --render=render.png --out=diff.png --threshold=8
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "design" => "design.png",   # 设计截图（figma-screenshot 产出）
  "render" => "render.png",    # 本地渲染截图
  "out" => "diff.png",        # 热力图输出
  "threshold" => 8            # 灰度差阈值 0-255，超过才计入不一致像素
}

def main
  res = RubyFigmaBridge::PixelDiff.compare(
    design: ARGS["design"], render: ARGS["render"],
    out: ARGS["out"], threshold: ARGS["threshold"].to_i
  )
  puts JSON.pretty_generate(res)
  warn "热力图: #{res[:diff_image]}；不一致像素占比 #{res[:mismatch_pct]}%（阈值 #{res[:threshold]}，均值 #{res[:mean]}，最大 #{res[:max]}）"
  warn "渲染图尺寸 #{res[:render_size]} 与设计图 #{res[:design_size]} 不一致，已自动缩放对齐" if res[:resized]
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
