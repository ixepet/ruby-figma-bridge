#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-comments
# @desc 拉取文件/节点评论（get_comments），可按节点、未读、解决状态过滤；
#       设置 ARGS["resolve_thread_id"] 可把某个评论线程标记为已解决。
# @usage ruby scripts/figma-comments.rb
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName",
  "node_id" => "",            # 可选，覆盖 URL 里的 node-id；只查某个节点上的评论时填 "123:456"
  "unread_only" => false,
  "resolved" => nil,          # true=只看已解决, false=只看未解决, nil=全部
  "resolve_thread_id" => ""   # 填 threadId 后标记解决
}

def main
  p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
  node_id = ARGS["node_id"].to_s.empty? ? p.node_id : ARGS["node_id"].tr("-", ":")
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "读取评论用于设计走查/验收")
  comments = figma.get_comments(node_id: node_id, unread_only: ARGS["unread_only"],
                                resolved: ARGS["resolved"], limit: 50)
  resolved_result = nil
  if ARGS["resolve_thread_id"].to_s != ""
    resolved_result = figma.set_comment_resolved_state(thread_id: ARGS["resolve_thread_id"], resolved: true)
  end
  puts JSON.pretty_generate({ file_key: p.file_key, node_id: node_id,
                             comments: comments, resolved_result: resolved_result })
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
