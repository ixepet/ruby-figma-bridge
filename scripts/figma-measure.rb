#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-measure
# @desc 【批量 bbox 像素偏差量化 v0.16.5】一次性对一组目标矩形做像素级偏差测量——
#       输入参考图 + 当前图 + bbox 数组 → 输出每个 target 的 mismatch_pct / 均值 / 取色 /
#       偏差类型。解决 Agent 在像素对齐时"改一个量一个"反复振荡的问题：先量化全部偏差矩阵，
#       再一次性写入 Figma，不串行循环。
#
#       底层整图加载一次，逐 bbox 在内存里遍历（chunky_png 驱动），无额外 IO。
#       vips 驱动 per-bbox 单独 crop + bandmean（无 perceptual / 无取色）。
#
#       坐标约定：截图像素坐标的 (0,0) 是截图自身左上角。metadata XML 里的节点 x/y
#       是相对于父容器的 local 坐标，需要向上累加 parent 链得到 canvas 绝对坐标。
#       如果截图是从某个 frame 裁出来的（frame 在 canvas 上有偏移），用 --frame_id 指定
#       那个 frame，工具会自动减去 frame 的 canvas 偏移，得到 screenshot-relative 坐标。
#       直接传 targets_json/targets_file 时请自己提供 screenshot-relative 坐标。
#
# @usage 直接传 JSON 字符串（Args.parse 自动 coerce JSON）：
#        ruby bin/ruby-figma figma-measure \
#          --design=design.png --render=current.png \
#          --targets_json='[{"name":"coin_icon","x":120,"y":40,"w":32,"h":32},{"name":"coin_value","x":160,"y":40,"w":40,"h":32}]'
#        或从文件读：
#        ruby bin/ruby-figma figma-measure --design=design.png --render=current.png \
#          --targets_file=targets.json
#
#       也可以接离线 metadata XML，自动解析节点 bbox：
#        ruby bin/ruby-figma figma-measure --design=design.png --render=current.png \
#          --meta_xml=meta.xml --node_ids='["849:186","849:279"]'
#
#       控制阈值/驱动/度量：
#        ruby bin/ruby-figma figma-measure --design=d.png --render=r.png \
#          --targets_file=t.json --driver=chunky_png --metric=perceptual --threshold=0.1
#
# @output stdout 仅 JSON（便于机器消费），stderr 打印摘要（--json 时也静默）
require_relative "../lib/ruby_figma_bridge"
require "json"
require "fileutils"

ARGS = {
  "design" => nil,          # 设计/参考截图
  "render" => nil,          # 当前/渲染截图
  "targets_json" => nil,    # bbox 数组 JSON 字符串
  "targets_file" => nil,    # 同上，但从文件读（换行友好）
  # ---- 从 metadata XML 自动抽 bbox（离线模式）----
  "meta_xml" => nil,        # 已保存的 metadata XML 路径
  "node_ids" => nil,        # 要抽取 bbox 的节点 id 数组 JSON 字符串（或单个字符串）
  "node_ids_file" => nil,   # 同上，但从文件读（JSON 数组，或每行一个 id，换行友好）
  "frame_id" => nil,        # 可选：截图对应的 frame id，自动减去其 canvas 绝对偏移
  # ---- 控制项 ----
  "threshold" => nil,       # bandmean 默认 8；perceptual 默认 0.1
  "driver" => "auto",       # auto | chunky_png | vips
  "metric" => "bandmean",   # bandmean | perceptual（仅 chunky_png）
  "include_aa" => false,    # perceptual：是否计入抗锯齿
  "max_pixels" => nil,      # chunky_png 大图护栏
  "json" => false           # 机器消费模式：stderr 也静默（只留 JSON）
}

def main
  raise ArgumentError, "请提供 --design 和 --render 两张截图" unless ARGS["design"] && File.exist?(ARGS["design"]) && ARGS["render"] && File.exist?(ARGS["render"])

  # 如果走 meta_xml 路径且指定了 frame_id，先算出 frame 的 canvas 偏移
  frame_offset = nil
  if ARGS["meta_xml"] && ARGS["frame_id"]
    frame_offset = frame_canvas_offset(ARGS["meta_xml"], ARGS["frame_id"])
  end

  targets = load_targets(frame_offset)
  raise ArgumentError, "未能解析到任何 targets——请提供 --targets_json / --targets_file / --meta_xml + (--node_ids / --node_ids_file)" if targets.empty?

  res = RubyFigmaBridge::Measure.diff_per_regions(
    design: ARGS["design"],
    render: ARGS["render"],
    targets: targets,
    threshold: ARGS["threshold"],
    driver: ARGS["driver"].to_s,
    metric: ARGS["metric"].to_s,
    include_aa: !!ARGS["include_aa"],
    max_pixels: ARGS["max_pixels"]&.to_i
  )

  puts JSON.pretty_generate(res)

  # 全部目标都不可测量时不是成功验收；仍保留结构化 skipped[] 供调用方诊断。
  if res[:regions].empty? && !(res[:skipped] || []).empty?
    warn "没有可测量的目标，请检查 skipped[] 与坐标系" unless ARGS["json"]
    exit 1
  end

  # stderr 摘要（机器模式静默）
  return if ARGS["json"]
  warn "── 批量 bbox 像素测量 ──"
  warn "驱动 #{res[:driver]}#{res[:fallback_used] ? "（自动回退）" : ""} · 度量 #{res[:metric]} · 目标数 #{res[:regions].length}"
  skipped = res[:skipped] || []
  skipped.each do |item|
    warn "⚠ 跳过 #{item[:name]}：#{item[:reason]}，请求 bbox=#{item[:bbox]}"
  end
  total_samples = 0
  res[:regions].each do |r|
    next unless r
    flag = r[:mismatch_pct].to_f > 0 ? "⚠" : "✓"
    warn "#{flag} #{r[:name]}: mismatch #{r[:mismatch_pct]}% (pixels #{r[:mismatch_pixels]}/#{r[:samples]}) · mean #{r[:mean]} · center #{r[:center_design]} → #{r[:center_render]} · kind #{r[:kind]}"
    total_samples += r[:samples]
  end
  warn "总像素样本 #{total_samples}"
end

def parse_targets_text(text)
  stripped = text.to_s.strip
  return [] if stripped.empty?
  data = JSON.parse(stripped)
  data.is_a?(Array) ? data : [data]
rescue JSON::ParserError
  # 也兼容每行一个 JSON target，以及 # 注释／空行。
  stripped.lines.map(&:strip).reject { |line| line.empty? || line.start_with?("#") }.map do |line|
    JSON.parse(line)
  end
end

def load_targets(frame_offset = nil)
  # 优先级：targets_file > targets_json > meta_xml+node_ids
  if ARGS["targets_file"]
    raise ArgumentError, "--targets_file 不存在: #{ARGS['targets_file']}" unless File.exist?(ARGS["targets_file"])
    return parse_targets_text(File.read(ARGS["targets_file"]))
  end

  if ARGS["targets_json"] && !ARGS["targets_json"].to_s.empty?
    # Args.coerce 已经把 JSON 字符串 parse 成 Array/Hash；是 String 才手动 parse（非 CLI 场景）
    raw = ARGS["targets_json"]
    data = raw.is_a?(String) ? JSON.parse(raw) : raw
    return data.is_a?(Array) ? data : [data]
  end

  if ARGS["meta_xml"]
    node_ids = resolve_node_ids
    return targets_from_meta_xml(ARGS["meta_xml"], node_ids, frame_offset) if node_ids && !node_ids.empty?
  end

  []
end

# ---- node_ids 解析（字符串 / JSON / 文件）----

# 把 --node_ids / --node_ids_file 统一解析成 node id 字符串数组
# 支持三种来源，优先级：--node_ids_file > --node_ids
def resolve_node_ids
  ids_source = nil

  if ARGS["node_ids_file"]
    raise ArgumentError, "--node_ids_file 不存在: #{ARGS['node_ids_file']}" unless File.exist?(ARGS["node_ids_file"])
    ids_source = File.read(ARGS["node_ids_file"])
  elsif ARGS["node_ids"] && !ARGS["node_ids"].to_s.empty?
    ids_source = ARGS["node_ids"]
  end

  return nil unless ids_source

  ids = if ids_source.is_a?(Array)
          # Args.coerce 已经 parse 成 Array
          ids_source.map(&:to_s)
        elsif ids_source.strip.start_with?("[")
          # JSON 数组字符串
          JSON.parse(ids_source).map(&:to_s)
        else
          # 纯文本：逗号分隔 或 每行一个（跳过注释行和空行）
          ids_source.split(/[\n,]/).map(&:strip).reject { |s| s.empty? || s.start_with?("#") }
        end
  ids.reject!(&:empty?)
  ids
end

# ---- frame 偏移辅助 ----

# 在 metadata XML 里找到指定 frame，返回它的 canvas 绝对坐标 [x, y]
# （向上累加 parent 链；如果 frame 本身就是 canvas 根节点，则返回 [0, 0]）
def frame_canvas_offset(xml_path, frame_id)
  xml = File.read(xml_path)
  root = RubyFigmaBridge::LayerLint.parse_tree(RubyFigmaBridge::LayerLint.extract_xml(xml))
  target = root.id.to_s == frame_id.to_s ? root : nil
  root.each_descendant { |n| target ||= n if n.id.to_s == frame_id.to_s }
  raise ArgumentError, "--frame_id=#{frame_id} 在 metadata XML 里找不到" unless target

  ax, ay = absolute_xy(target)
  [ax, ay]
end

# ---- metadata → targets ----

# 从 metadata XML 抽节点 bbox，可选减去 frame 的 canvas 偏移（截图像素坐标对齐）
# node_ids_arg 已由 resolve_node_ids 归一化成字符串数组，直接使用
def targets_from_meta_xml(xml_path, node_ids_arg, frame_offset = nil)
  xml = File.read(xml_path)
  root = RubyFigmaBridge::LayerLint.parse_tree(RubyFigmaBridge::LayerLint.extract_xml(xml))

  ids = node_ids_arg.is_a?(Array) ? node_ids_arg.map(&:to_s) : [node_ids_arg.to_s]
  ids.reject!(&:empty?)
  nodes = [root]
  root.each_descendant { |node| nodes << node }
  by_id = nodes.each_with_object({}) { |node, index| index[node.id.to_s] = node }

  fx = frame_offset ? frame_offset[0] : 0.0
  fy = frame_offset ? frame_offset[1] : 0.0

  # 按请求顺序返回，缺失目标不得静默消失；根节点也可作为测量目标。
  ids.map do |id|
    node = by_id[id]
    raise ArgumentError, "--node_ids 中的节点 #{id} 不在 metadata XML 里" unless node
    attrs = node.raw_attributes || {}
    missing = %w[x y width height].reject { |key| attrs.key?(key) }
    raise ArgumentError, "节点 #{id} 缺少 bbox 属性: #{missing.join(', ')}" unless missing.empty?
    rotation = attrs["rotation"].to_f
    if rotation != 0.0
      raise ArgumentError, "节点 #{id} rotation=#{rotation}，当前 metadata 没有可靠的旋转后绝对边界；请改用 --targets_json 提供实测 AABB"
    end
    raise ArgumentError, "节点 #{id} 的 width/height 必须为正数" unless node.w.positive? && node.h.positive?
    ax, ay = absolute_xy(node)
    {
      "name" => node.name || node.id,
      "x" => (ax - fx).to_i,
      "y" => (ay - fy).to_i,
      "w" => node.w.to_i,
      "h" => node.h.to_i
    }
  end
end

# 向上累加 parent 链的 x/y（metadata 中节点 x/y 是相对于父容器的 local 坐标）
def absolute_xy(node)
  x = node.x.to_f
  y = node.y.to_f
  n = node.parent
  while n
    x += n.x.to_f
    y += n.y.to_f
    n = n.parent
  end
  [x, y]
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
