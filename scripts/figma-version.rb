#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-version
# @desc 保存 Figma 文件版本（save_file_version）——每次阶段性改动后存档留痕。
# @usage ruby bin/ruby-figma figma-version "https://www.figma.com/design/<fileKey>/<name>" --title="v2 打磨完成" --description="…"
#        # session 存在时自动入档 versions_saved（v0.15.1），run/state 的进度视图可见
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName",
  "title" => "bridge 存档",
  "description" => "",
  "session" => ""   # 覆盖 session 路径；空=默认位置，存在才入档
}

def main
  p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "保存文件版本: #{ARGS['title']}")
  res = figma.save_file_version(title: ARGS["title"], description: ARGS["description"])
  puts JSON.pretty_generate(res)

  # 会话入档钩子（与 figma-diff 同款约定）：session 不存在零副作用，失败仅 warn。
  # v0.16.0：路径走 resolve——--session 显式 > 本命令 url 精确命中对应节点会话 > 兜底
  sp = RubyFigmaBridge::SessionState.resolve(
    explicit: ARGS["session"].to_s.empty? ? nil : ARGS["session"].to_s,
    url: ARGS["url"]
  )
  begin
    st = sp ? RubyFigmaBridge::SessionState.load(sp) : nil
    if st
      st.note_version("#{ARGS['title']}#{ARGS['description'].to_s.empty? ? '' : " — #{ARGS['description']}"}")
      st.record(command: "version", summary: "存档 #{ARGS['title']}", metrics: {})
      warn "✓ 已入档 session（versions_saved）"
    end
  rescue StandardError => e
    warn "⚠ session 入档失败（不影响存档）: #{e.message[0, 120]}"
  end
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
