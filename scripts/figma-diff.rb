#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-diff
# @desc 【像素级还原度对比】比较"Figma 设计截图 vs 本地渲染截图"：自动缩放对齐 → 逐像素相减 →
#       输出热力图 + 不一致像素占比/均值/最大差。双驱动：有 vips 用 vips（快），没有自动回退
#       chunky_png（纯 Ruby，零外部二进制）；--driver 可显式指定。
#       v0.13.0 新增：--metric=perceptual（pixelmatch 感知色差 + 抗锯齿忽略，仅 chunky_png）、
#       --diff_style=annotated（pixelmatch 风格红/黄标注图）、批量模式 --actual/--expected 目录
#       配对比对（reg-cli 风格：added/deleted 检测、图片级阈值、基线更新、JSON/HTML 报告）。
#       v0.14.0 新增：diff 区域化感知（像素→文字归因，仅 chunky_png）——mismatch 掩码切连通域，
#       每区域判定 missing/extra/offset(dx,dy)/color(#hex→#hex)/text_edge 并输出 top_regions；
#       --regions=false 关闭，--crops=DIR 把 top 区域三图裁片存盘。
#       这是 Codex 官方工作流里 "Playwright 截图 vs Figma 参考图" 的本地平替。
# @usage 先跑 figma-screenshot 拿设计图；本地渲染页面截图保存为 render.png
#        ruby bin/ruby-figma figma-diff --design=design.png --render=render.png --out=diff.png --threshold=8
#        ruby bin/ruby-figma figma-diff --design=a.png --render=b.png --driver=chunky_png --max-pixels=8000000
#        ruby bin/ruby-figma figma-diff --design=a.png --render=b.png --driver=chunky_png \
#          --metric=perceptual --threshold=0.1 --diff_style=annotated --include_aa=false
#        ruby bin/ruby-figma figma-diff --design=a.png --render=b.png --driver=chunky_png \
#          --crops=diff-crops   # 区域化感知：JSON 带 regions/top_regions，stderr 打人类可读摘要
#        # 批量：按文件名配对，退出码 0=全过 / 2=存在 failed（CI 门禁）
#        ruby bin/ruby-figma figma-diff --actual=screenshots --expected=baselines --diff_dir=diff_out \
#          --threshold_rate=0.1 --json_report=reg.json --report=report.html
#        ruby bin/ruby-figma figma-diff --actual=screenshots --expected=baselines --diff_dir=diff_out --update_baseline=true
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "design" => "design.png",   # 设计截图（figma-screenshot 产出）
  "render" => "render.png",    # 本地渲染截图
  "out" => "diff.png",        # 热力图输出
  "threshold" => nil,         # bandmean: 灰度差阈值 0-255 默认 8；perceptual: 0-1 默认 0.1
  "driver" => "auto",         # auto | vips | chunky_png
  "max_pixels" => nil,        # chunky_png 大图护栏（默认 4_000_000；vips 驱动忽略）
  "metric" => "bandmean",     # bandmean | perceptual（perceptual 需 --driver=chunky_png）
  "include_aa" => false,      # perceptual: 是否计入抗锯齿像素（默认忽略）
  "diff_style" => "heatmap",  # heatmap | annotated（annotated 仅 perceptual）
  "diff_mask" => false,       # annotated: 背景透明只画差异（pixelmatch diffMask）
  "regions" => true,          # v0.14.0 区域化感知开关（仅 chunky_png 产出；false 关闭）
  "crops" => nil,             # 非空目录：把每个 top 区域从 design/render/diff 三图裁片存盘
  # ---- 批量模式（提供 actual+expected 目录即启用，reg-cli 风格）----
  "actual" => nil,            # 实际截图目录
  "expected" => nil,          # 基线目录
  "diff_dir" => "diff_out",   # 批量 diff 图输出目录
  "threshold_rate" => 0,      # 图片级失败阈值：不一致像素占比 %（默认 0）
  "threshold_pixel" => nil,   # 图片级失败阈值：不一致像素数（优先于 rate）
  "update_baseline" => false, # 把 failed+added 的 actual 复制为 expected 基线
  "json_report" => nil,       # 机器可读汇总 JSON 路径
  "report" => nil,            # 自包含 HTML 报告路径（图片复制到同目录）
  "json" => false,            # v0.16.2：机器消费模式——stdout 仅 JSON，静默 stderr 人类摘要（真实警告保留）
  "session" => nil            # v0.15.0 编排钩子：会话文件位置覆盖；v0.16.0 缺省走 resolve 定位当前节点会话，存在即更新
}

def main
  if ARGS["actual"] && ARGS["expected"]
    return batch_main
  end
  res = RubyFigmaBridge::PixelDiff.compare(
    design: ARGS["design"], render: ARGS["render"],
    out: ARGS["out"], threshold: ARGS["threshold"],
    driver: ARGS["driver"].to_s, max_pixels: ARGS["max_pixels"]&.to_i,
    metric: ARGS["metric"].to_s, include_aa: !!ARGS["include_aa"],
    diff_style: ARGS["diff_style"].to_s, diff_mask: !!ARGS["diff_mask"],
    regions: ARGS["regions"] != false, crops: ARGS["crops"]
  )
  # v0.14.0：区域化感知结果（chunky_png + regions 开启时为真实区域；vips/关闭时走整体兜底）
  top_regions = RubyFigmaBridge::DiffAttribution.analyze(res)
  puts JSON.pretty_generate(res.merge(top_regions: top_regions))
  # v0.16.2：--json 视为机器消费，静默人类摘要行（真实警告如 vips 回退/session 失败仍走 stderr）
  unless ARGS["json"]
    warn "热力图: #{res[:diff_image]}；不一致像素占比 #{res[:mismatch_pct]}%（阈值 #{res[:threshold]}，均值 #{res[:mean]}，最大 #{res[:max]}，驱动 #{res[:driver]}，度量 #{res[:metric]}）"
    warn "忽略抗锯齿像素 #{res[:aa_pixels_ignored]} 个" if res[:aa_pixels_ignored].to_i.positive?
    warn "渲染图尺寸 #{res[:render_size]} 与设计图 #{res[:design_size]} 不一致，已自动缩放对齐（#{res[:resize][:method]}）" if res[:resized]
    top_regions.first(3).each do |r|
      warn "top 区域：##{r[:rank]} #{r[:kind]}#{region_phrase(r)}（bbox #{bbox_text(r[:bbox])}, #{r[:mismatch_pct]}%）"
    end
  end
  # v0.15.0 编排钩子：session.json 存在则静默更新状态（失败只 warn，不影响主输出与退出码）
  update_session(res, top_regions)
end

# 会话状态联动：只在 session 文件已存在时更新（零副作用原则：无 session 的旧用法不受影响）。
# v0.16.0：路径走 SessionState.resolve——--session 显式最高；diff 无 url 参数，
# 由 ④唯一会话 / ⑤default / ⑥legacy 兜底定位当前节点会话
def update_session(res, top_regions)
  sp = RubyFigmaBridge::SessionState.resolve(explicit: ARGS["session"])
  return if sp.nil? || !File.exist?(sp)
  st = RubyFigmaBridge::SessionState.load(sp)
  return unless st
  st.update_diff(res, design: ARGS["design"])
  st.update_regions(top_regions)
  pass = st.data["last_diff"]["pass"]
  st.record(command: "diff",
            summary: "diff mismatch #{res[:mismatch_pct]}% #{pass ? "pass" : "fail"}",
            metrics: { "mismatch_pct" => res[:mismatch_pct], "pass" => pass })
rescue StandardError => e
  warn "figma-diff: session 更新失败（不影响 diff 结果）: #{e.message}"
end

# 区域判定的一句话细节（stderr 人类可读摘要用）
def region_phrase(r)
  d = r[:details] || {}
  case r[:kind]
  when "offset"
    parts = []
    parts << "右移#{d[:dx]}px" if d[:dx].to_i.positive?
    parts << "左移#{-d[:dx]}px" if d[:dx].to_i.negative?
    parts << "下移#{d[:dy]}px" if d[:dy].to_i.positive?
    parts << "上移#{-d[:dy]}px" if d[:dy].to_i.negative?
    " #{parts.join('、')}"
  when "color"
    " #{d[:from]}→#{d[:to]}"
  when "offset+color"
    shift = region_phrase(r.merge(kind: "offset"))
    "#{shift} #{d[:from]}→#{d[:to]}"
  when "missing"
    " 元素缺失"
  when "extra"
    " 多余元素"
  when "text_edge"
    " 细边缘（字体/AA）"
  else
    ""
  end
end

def bbox_text(bb)
  return "全图" unless bb.is_a?(Hash)
  "#{bb[:x]},#{bb[:y]} #{bb[:w]}×#{bb[:h]}"
end

# 批量模式：目录配对比对 + 报告，退出码 0=全过 / 2=存在 failed
def batch_main
  summary = RubyFigmaBridge::BatchDiff.run(
    actual: ARGS["actual"].to_s, expected: ARGS["expected"].to_s, diff_dir: ARGS["diff_dir"].to_s,
    threshold: ARGS["threshold"], driver: ARGS["driver"].to_s, max_pixels: ARGS["max_pixels"]&.to_i,
    metric: ARGS["metric"].to_s, include_aa: !!ARGS["include_aa"],
    diff_style: ARGS["diff_style"].to_s, diff_mask: !!ARGS["diff_mask"],
    threshold_rate: ARGS["threshold_rate"], threshold_pixel: ARGS["threshold_pixel"],
    update_baseline: !!ARGS["update_baseline"],
    json_report: ARGS["json_report"], report: ARGS["report"]
  )
  puts JSON.pretty_generate(summary)
  c = summary[:counts]
  unless ARGS["json"]
    warn "批量比对: 总计 #{c[:total]}，通过 #{c[:passed]}，失败 #{c[:failed]}，新增 #{c[:added]}，删除 #{c[:deleted]}（diff 目录 #{summary[:diff_dir]}）"
    warn "HTML 报告: #{ARGS["report"]}" if ARGS["report"]
  end
  exit(summary[:exit_code])
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
