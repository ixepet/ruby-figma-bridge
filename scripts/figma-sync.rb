#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-sync
# @desc 轮初对照：比较«上一轮快照»与«当前状态»， 输出«人类修改报告»（新增/删除/修改/重建）。
#       --deep=true 开启深思考开关：报告附加«意图分析提示块»，提示 AI 逐条判断修改意图并列出铺展候选。
#       安全协议（强制输出在报告末尾）：检测到«应用到所有相关页面»类请求时先出报告请用户判断；
#       铺展前必须询问«新建 frame（默认）还是覆盖原图»；未经确认禁止写操作；用户手动修改永不覆盖。
# @usage ruby bin/ruby-figma figma-sync "https://www.figma.com/design/KEY/F?node-id=809-2" --deep=true --out=sync.md
#        离线模式：ruby bin/ruby-figma figma-sync --old=docs/snapshots/809-2/<ts>/meta.xml --file=current.xml --deep=true
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "old" => nil,                 # 基准快照 meta.xml；默认取 docs/snapshots/<nodeId>/ 下最新一份
  "file" => nil,                # 离线模式：当前状态 metadata XML（不请求 MCP）
  "deep" => false,              # 深思考开关
  "out" => nil,                 # 报告输出路径（同时打印到 stdout）
  "snapshots_dir" => "docs/snapshots"
}

def latest_snapshot_meta(snapshots_dir, node_id)
  dir = File.join(snapshots_dir, node_id.to_s.tr(":", "-"))
  return nil unless Dir.exist?(dir)
  candidates = Dir.glob(File.join(dir, "*", "meta.xml")).sort
  candidates.last
end

def load_snapshot_json(meta_path)
  json_path = File.join(File.dirname(meta_path), "snapshot.json")
  File.exist?(json_path) ? JSON.parse(File.read(json_path)) : {}
rescue JSON::ParserError
  {}
end

def main
  deep = ARGS["deep"] == true || %w[1 true yes].include?(ARGS["deep"].to_s.downcase)

  # 1) 确定 node_id 与基准快照（忽略占位默认 URL）
  node_id = nil
  file_key = nil
  url = ARGS["url"].to_s
  if url.include?("figma.com") && !url.include?("REPLACE_ME")
    p = RubyFigmaBridge.parse_figma_url(url)
    node_id = p.node_id
    file_key = p.file_key
  end

  old_path = ARGS["old"]
  if old_path.nil? || old_path.to_s.empty?
    raise ArgumentError, "请提供 --url（带 node-id）或 --old 指定基准快照" if node_id.nil?
    old_path = latest_snapshot_meta(ARGS["snapshots_dir"], node_id)
    raise ArgumentError, "没有找到 #{node_id} 的历史快照，请先跑 figma-snapshot" if old_path.nil?
  end
  old_xml = File.read(old_path)
  old_root = RubyFigmaBridge::LayerLint.parse_tree(RubyFigmaBridge::LayerLint.extract_xml(old_xml))
  node_id ||= old_root.id
  snap_json = load_snapshot_json(old_path)

  # 2) 加载当前状态
  if ARGS["file"] && !ARGS["file"].to_s.empty?
    new_xml = File.read(ARGS["file"])
    current_desc = "离线文件 #{ARGS['file']}"
  else
    raise ArgumentError, "在线模式需要 --url（带 node-id）" if node_id.nil? || file_key.nil?
    client = RubyFigmaBridge.connect
    figma = RubyFigmaBridge::Figma.new(client, file_key, description: "会话对照 figma-sync")
    new_xml = figma.get_metadata(node_id: node_id)
    current_desc = "在线 get_metadata（#{file_key} ##{node_id}）"
  end

  # 3) diff + 报告
  result = RubyFigmaBridge::SessionDiff.diff(old_xml, new_xml)
  new_root = RubyFigmaBridge::LayerLint.parse_tree(RubyFigmaBridge::LayerLint.extract_xml(new_xml))
  snapshot_desc = old_path.dup
  if snap_json["captured_at"]
    snapshot_desc += "（#{snap_json['captured_at']}"
    snapshot_desc += "，git #{snap_json['git_commit']}" if snap_json["git_commit"]
    snapshot_desc += "）"
  end

  md = RubyFigmaBridge::SessionDiff.format_markdown(result,
    meta: {
      node_id: node_id,
      node_name: new_root.name,
      snapshot_desc: snapshot_desc,
      current_desc: current_desc,
      deep: deep
    })

  if ARGS["out"] && !ARGS["out"].to_s.empty?
    File.write(ARGS["out"], md)
    puts "报告已写入 #{ARGS['out']}"
  end
  puts md

  s = result.stats
  changes = s[:added] + s[:removed] + s[:modified] + s[:rebuilt]
  if changes > 0
    warn "figma-sync: 检测到 #{changes} 处变化 —— 若用户请求«应用到所有相关页面»， 必须先展示本报告并询问«新建 frame 还是覆盖原图»"
  end
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
