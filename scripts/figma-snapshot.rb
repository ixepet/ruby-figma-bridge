#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-snapshot
# @desc 轮末快照：保存某节点的 metadata XML（+可选截图）+ snapshot.json（时间戳/git commit/节点统计），
#       存到 docs/snapshots/<nodeId>/<timestamp>/，供下一轮 figma-sync 对照«用户手动修改»。
#       安全模型见 lib/session_diff.rb 顶部注释：用户手动修改永不覆盖。
# @usage ruby bin/ruby-figma figma-snapshot "https://www.figma.com/design/KEY/F?node-id=809-2"
#        离线模式：ruby bin/ruby-figma figma-snapshot --file=meta.xml --node_id=809:2
require_relative "../lib/ruby_figma_bridge"
require "json"
require "fileutils"
require "time"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "file" => nil,               # 离线模式：直接用已保存的 metadata XML，不再请求 MCP
  "node_id" => nil,            # 离线模式下可显式指定（默认取 XML 根节点 id）
  "file_key" => nil,           # 离线模式下可显式指定
  "out_dir" => "docs/snapshots",
  "with_screenshot" => false   # 仅在线模式有效：同时保存一张 PNG 截图
}

def main
  xml = nil
  file_key = ARGS["file_key"]
  node_id = ARGS["node_id"]
  source_desc = nil

  if ARGS["file"] && !ARGS["file"].to_s.empty?
    xml = File.read(ARGS["file"])
    source_desc = "离线文件 #{ARGS['file']}"
  else
    url = ARGS["url"].to_s
    raise ArgumentError, "请提供 --url（带 node-id）或 --file 离线存快照" if url.include?("REPLACE_ME") || url.empty?
    p = RubyFigmaBridge.parse_figma_url(url)
    raise ArgumentError, "请提供带 ?node-id= 的节点链接，或用 --file= 离线存快照" unless p.node_id
    file_key = p.file_key
    node_id = p.node_id
    client = RubyFigmaBridge.connect
    figma = RubyFigmaBridge::Figma.new(client, file_key, description: "会话快照 figma-snapshot")
    xml = figma.get_metadata(node_id: node_id)
    source_desc = "在线 get_metadata（#{file_key} ##{node_id}）"
  end

  root = RubyFigmaBridge::LayerLint.parse_tree(RubyFigmaBridge::LayerLint.extract_xml(xml))
  node_id ||= root.id
  node_name = root.name
  nodes = 1
  root.each_descendant { nodes += 1 }

  dir = File.join(ARGS["out_dir"], node_id.to_s.tr(":", "-"), Time.now.strftime("%Y%m%d-%H%M%S"))
  FileUtils.mkdir_p(dir)
  File.write(File.join(dir, "meta.xml"), xml)

  git_commit = begin
    `git rev-parse --short HEAD 2>/dev/null`.strip
  rescue StandardError
    nil
  end
  git_commit = nil if git_commit.to_s.empty?

  snapshot = {
    "node_id" => node_id,
    "node_name" => node_name,
    "file_key" => file_key,
    "captured_at" => Time.now.iso8601,
    "git_commit" => git_commit,
    "source" => source_desc,
    "node_count" => nodes,
    "meta_file" => "meta.xml"
  }
  File.write(File.join(dir, "snapshot.json"), JSON.pretty_generate(snapshot))

  if ARGS["with_screenshot"] == true && !ARGS["file"]
    client = RubyFigmaBridge.connect
    figma = RubyFigmaBridge::Figma.new(client, file_key, description: "快照截图")
    shot = figma.get_screenshot(node_id: node_id, max_dimension: 2048, enable_base64: true)
    b64 = RubyFigmaBridge::Util.find_base64(shot)
    if b64
      require "base64"
      File.binwrite(File.join(dir, "shot.png"), Base64.decode64(b64))
      snapshot["screenshot"] = "shot.png"
      File.write(File.join(dir, "snapshot.json"), JSON.pretty_generate(snapshot))
    else
      warn "截图响应中没有内联 base64，已跳过截图（metadata 快照不受影响）"
    end
  end

  puts "快照已保存：#{dir}"
  puts JSON.pretty_generate(snapshot)
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
