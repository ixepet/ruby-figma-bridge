#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-verify
# @desc 【还原度验收流水线】对设计节点（支持多断点）分别截图落地，与本地渲染截图逐个做 vips 像素 diff，
#       汇总生成 markdown 验收报告（含官方 fidelity checklist）。对应 Codex "多 viewport/多状态截图对比迭代" 的 loop。
# @usage ruby bin/ruby-figma figma-verify "https://www.figma.com/design/<fileKey>/<name>?node-id=1-2" \
#          --node_ids="1-2,5-6" --renders="shots/desktop.png,shots/mobile.png" --out=verify-report.md
require_relative "../lib/ruby_figma_bridge"
require "json"
require "base64"
require "fileutils"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "node_ids" => "",        # 逗号分隔，覆盖 url 里的 node-id（多断点/多状态）
  "renders" => "",         # 逗号分隔的本地渲染截图，与 node_ids 顺序一一对应
  "max_dimension" => 2048,
  "threshold" => 8,
  "shots_dir" => "verify-shots",
  "out" => "verify-report.md"
}

def build_report(target, rows)
  lines = []
  lines << "# 设计还原度验收报告"
  lines << ""
  lines << "- 文件: `#{target[:file_key]}`"
  lines << "- 生成时间: #{Time.now.utc.strftime('%Y-%m-%d %H:%M UTC')}"
  lines << "- 阈值: 灰度差 > #{ARGS['threshold']} 计为不一致"
  lines << ""
  lines << "| 节点 | 设计截图 | 渲染截图 | 不一致像素占比 | 均值 | 最大差 | 热力图 |"
  lines << "|---|---|---|---|---|---|---|"
  rows.each do |r|
    d = r[:diff]
    lines << if d
               "| `#{r[:node_id]}` | #{r[:design_shot]} | #{r[:render]} | **#{d[:mismatch_pct]}%** | #{d[:mean]} | #{d[:max]} | #{d[:diff_image]} |"
             else
               "| `#{r[:node_id]}` | #{r[:design_shot]} | #{r[:render] || '(未提供)'} | - | - | - | - |"
             end
  end
  lines << ""
  lines << "## 还原度 checklist（来自 Figma 官方 skill + Codex 前端工作流）"
  lines << ""
  RubyFigmaBridge::FIDELITY_CHECKLIST.each_with_index do |item, i|
    lines << "- [ ] #{i + 1}. #{item}"
  end
  lines << ""
  lines << "## 结论"
  with_diff = rows.select { |r| r[:diff] }
  if with_diff.empty?
    lines << "未提供渲染截图，仅落地了设计截图；请用 --renders 提供渲染图后重跑以获得像素数据。"
  else
    worst = with_diff.max_by { |r| r[:diff][:mismatch_pct] }
    avg = (with_diff.sum { |r| r[:diff][:mismatch_pct] } / with_diff.length.to_f).round(2)
    lines << "平均不一致像素占比 **#{avg}%**，最差节点 `#{worst[:node_id]}`（#{worst[:diff][:mismatch_pct]}%）。"
    lines << "首轮 85–90% 属正常，剩余偏差请结合热力图逐项修复后重跑本脚本，直到占比趋近 0。"
  end
  lines.join("\n") + "\n"
end

def main
  p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
  node_ids = ARGS["node_ids"].to_s.empty? ? [p.node_id] : ARGS["node_ids"].split(",").map { |s| s.strip.tr("-", ":") }
  renders = ARGS["renders"].to_s.empty? ? [] : ARGS["renders"].split(",").map(&:strip)
  FileUtils.mkdir_p(ARGS["shots_dir"])

  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "还原度验收：多节点截图 + 像素 diff 报告")

  rows = node_ids.each_with_index.map do |nid, i|
    shot = figma.get_screenshot(node_id: nid, max_dimension: ARGS["max_dimension"].to_i, enable_base64: true)
    b64 = RubyFigmaBridge::Util.find_base64(shot)
    design_path = File.join(ARGS["shots_dir"], "design-#{i}-#{nid.tr(':', '-')}.png")
    File.binwrite(design_path, Base64.decode64(b64)) if b64
    warn "已落地设计截图: #{design_path}"
    { node_id: nid, design_shot: design_path, render: renders[i] }
  end

  rows.each_with_index do |row, i|
    r = renders[i]
    next unless r && File.exist?(design = row[:design_shot]) && File.exist?(r)
    diff_out = File.join(ARGS["shots_dir"], "diff-#{i}-#{row[:node_id].tr(':', '-')}.png")
    row[:diff] = RubyFigmaBridge::PixelDiff.compare(design: design, render: r, out: diff_out, threshold: ARGS["threshold"].to_i)
    row[:render] = r
    warn "diff 完成: #{row[:node_id]} 不一致 #{row[:diff][:mismatch_pct]}% → #{diff_out}"
  end

  report = build_report({ file_key: p.file_key }, rows)
  File.write(ARGS["out"], report)
  puts JSON.pretty_generate({ report: ARGS["out"], rows: rows })
  warn "验收报告已生成: #{ARGS['out']}"
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
