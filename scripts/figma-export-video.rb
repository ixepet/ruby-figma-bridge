#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-export-video
# @desc 把节点的关键帧动画导出为 MP4（export_video），自动轮询 jobId，拿到下载地址后生成 curl 落地命令。
#       node_id 必须是页面/section 下的顶层 frame（拥有 timeline 的那个）。
# @usage ruby bin/ruby-figma figma-export-video "https://www.figma.com/design/<fileKey>/<name>?node-id=1-2" \
#          --fps=30 --quality=medium --out=demo.mp4
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "fps" => 30,
  "quality" => "medium",      # low | medium | high
  "scale" => 0,              # >0 时按倍率导出（如 2）
  "ttl_seconds" => 3600,
  "out" => "export.mp4"
}

def main
  target = RubyFigmaBridge.resolve_target(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, target[:file_key], description: "导出动画为 MP4: node #{target[:node_id]}")
  constraint = ARGS["scale"].to_i > 0 ? { "type" => "SCALE", "value" => ARGS["scale"].to_i } : nil
  res = figma.export_video(node_id: target[:node_id], fps: ARGS["fps"].to_i,
                           quality: ARGS["quality"], constraint: constraint, ttl_seconds: ARGS["ttl_seconds"].to_i)
  job_id = res["jobId"] || res["job_id"]
  if job_id && !(res["downloadUrl"] || res["download_url"] || res["url"])
    warn "渲染任务已提交 (jobId=#{job_id})，开始轮询…"
    res = figma.poll_video(job_id: job_id)
  end
  puts JSON.pretty_generate(res)
  url = res["downloadUrl"] || res["download_url"] || res["url"]
  if url
    warn "下载: curl -fL -o #{ARGS['out']} '#{url}'"
  else
    warn "未拿到下载地址，原始响应见上方 JSON（可能仍在渲染，稍后用 jobId 再查）"
  end
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
