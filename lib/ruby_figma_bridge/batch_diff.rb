# lib/ruby_figma_bridge/batch_diff.rb
# v0.13.0 reg-cli 风格批量比对：按文件名配对 expected/actual 两目录的 PNG，
# 复用 PixelDiff.compare 管线逐对出图，分类 passed/failed/added/deleted。
#   - 图片级失败判定：threshold_pixel（不一致像素数，优先）> threshold_rate（不一致占比 %，默认 0）
#   - update_baseline：把 failed + added 的 actual 图复制为 expected 基线
#   - json_report：机器可读汇总（含每对指标）；report：自包含 HTML 报告（图片复制到同目录相对引用）
# 退出码约定：0=全部通过，2=存在 failed（CI 门禁语义），经 summary[:exit_code] 返回。

require "json"
require "fileutils"
require_relative "pixel_diff"

module RubyFigmaBridge
  module BatchDiff
    PNG_RE = /\.png\z/i
    # 状态 → HTML 徽章（pass/fail/new/deleted）
    BADGE = { "passed" => "pass", "failed" => "fail", "added" => "new", "deleted" => "deleted" }.freeze
    ITEM_KEYS = %i[mismatch_pct mismatch_pixels mean max threshold metric aa_pixels_ignored
                   diff_style driver design_size render_size].freeze

    module_function

    # 批量比对入口。threshold 为 nil 时按 metric 取默认（bandmean=8 / perceptual=0.1）。
    # 返回汇总 Hash（含 :counts / :items / :exit_code），json_report/report 非空时同步落盘。
    def run(actual:, expected:, diff_dir:, threshold: nil, driver: "auto", max_pixels: nil,
            metric: "bandmean", include_aa: false, diff_style: "heatmap", diff_mask: false,
            threshold_rate: 0, threshold_pixel: nil, update_baseline: false,
            json_report: nil, report: nil)
      raise DiffError, "actual 目录不存在: #{actual}" unless File.directory?(actual)
      raise DiffError, "expected 目录不存在: #{expected}" unless File.directory?(expected)
      FileUtils.mkdir_p(diff_dir)
      threshold_rate = threshold_rate.to_f
      threshold_pixel = threshold_pixel.nil? ? nil : threshold_pixel.to_i

      a_names = list_png(actual)
      e_names = list_png(expected)
      items = []

      # 同名配对：走完整 compare 管线，diff 图输出到 diff_dir
      (a_names & e_names).sort.each do |name|
        diff_out = File.join(diff_dir, "#{File.basename(name, '.*')}_diff.png")
        res = PixelDiff.compare(design: File.join(expected, name), render: File.join(actual, name),
                                out: diff_out, threshold: threshold, driver: driver, max_pixels: max_pixels,
                                metric: metric, include_aa: include_aa, diff_style: diff_style, diff_mask: diff_mask,
                                # 批量报告（ITEM_KEYS）不消费 regions，关闭聚类省纯 Ruby 开销；单图模式默认开
                                regions: false)
        failed = threshold_pixel ? res[:mismatch_pixels] > threshold_pixel : res[:mismatch_pct] > threshold_rate
        item = { name: name, status: failed ? "failed" : "passed", diff_image: diff_out }
        ITEM_KEYS.each { |k| item[k] = res[k] }
        if failed && update_baseline
          FileUtils.cp(File.join(actual, name), File.join(expected, name))
          item[:baseline_updated] = true
        end
        items << item
      end

      # actual 有 expected 无 → added；反之 → deleted
      (a_names - e_names).sort.each do |name|
        item = { name: name, status: "added", diff_image: nil, mismatch_pct: nil, mismatch_pixels: nil }
        if update_baseline
          FileUtils.cp(File.join(actual, name), File.join(expected, name))
          item[:baseline_updated] = true
        end
        items << item
      end
      (e_names - a_names).sort.each do |name|
        items << { name: name, status: "deleted", diff_image: nil, mismatch_pct: nil, mismatch_pixels: nil }
      end

      counts = { total: items.size, passed: 0, failed: 0, added: 0, deleted: 0 }
      items.each { |it| counts[it[:status].to_sym] += 1 }
      summary = {
        actual_dir: actual, expected_dir: expected, diff_dir: diff_dir,
        options: { threshold: threshold, threshold_rate: threshold_rate, threshold_pixel: threshold_pixel,
                   driver: driver, metric: metric, include_aa: !!include_aa, diff_style: diff_style,
                   diff_mask: !!diff_mask, update_baseline: !!update_baseline },
        counts: counts,
        exit_code: counts[:failed].positive? ? 2 : 0,
        items: items
      }
      File.write(json_report, JSON.pretty_generate(summary)) if json_report
      write_html_report(report, summary, actual, expected) if report
      summary
    end

    # 目录内 PNG 文件名（不递归，忽略子目录）
    def list_png(dir)
      Dir.children(dir).select { |f| f.match?(PNG_RE) && File.file?(File.join(dir, f)) }.sort
    end

    # 自包含 HTML 报告：三列缩略图（expected/actual/diff）复制到报告同目录并按相对路径引用，
    # 内联 CSS，双语标题。
    def write_html_report(path, summary, actual, expected)
      abs_path = File.expand_path(path)
      FileUtils.mkdir_p(File.dirname(abs_path))
      dir = File.dirname(abs_path)
      counts = summary[:counts]
      rows = summary[:items].map { |it| html_row(it, dir, actual, expected) }
      opts = summary[:options]
      html = <<~HTML
        <!doctype html>
        <html lang="zh-CN"><head><meta charset="utf-8">
        <title>像素 Diff 批量报告 / Pixel Diff Batch Report</title>
        <style>
        body{font-family:-apple-system,"Helvetica Neue",Arial,sans-serif;margin:24px;color:#222;background:#fafafa}
        h1{font-size:20px}h1 .en{color:#888;font-size:14px;font-weight:normal}
        .summary{background:#fff;border:1px solid #ddd;border-radius:6px;padding:10px 14px;margin:12px 0;font-size:13px}
        .summary b{margin-right:10px}
        table{border-collapse:collapse;width:100%;background:#fff;font-size:13px}
        th,td{border:1px solid #ddd;padding:6px 8px;text-align:left;vertical-align:top}
        th{background:#f0f0f0}
        img{max-height:160px;max-width:220px;border:1px solid #ccc;background:repeating-conic-gradient(#eee 0% 25%,#fff 0% 50%) 50%/16px 16px}
        .none{color:#aaa}
        .badge{display:inline-block;padding:2px 8px;border-radius:10px;color:#fff;font-size:12px}
        .badge.pass{background:#2e9e5b}.badge.fail{background:#d64545}
        .badge.new{background:#3a76d0}.badge.deleted{background:#8a8a8a}
        </style></head><body>
        <h1>像素 Diff 批量报告 <span class="en">Pixel Diff Batch Report</span></h1>
        <div class="summary">
          <b>总计 Total: #{counts[:total]}</b><b>通过 Passed: #{counts[:passed]}</b>
          <b>失败 Failed: #{counts[:failed]}</b><b>新增 Added: #{counts[:added]}</b>
          <b>删除 Deleted: #{counts[:deleted]}</b><br>
          判定 Threshold: rate #{opts[:threshold_rate]}% / pixel #{opts[:threshold_pixel] || "-"} ·
          度量 Metric: #{opts[:metric]} (#{opts[:threshold] || "默认 #{opts[:metric] == "perceptual" ? 0.1 : 8}"}) ·
          驱动 Driver: #{opts[:driver]} · diff_style: #{opts[:diff_style]} · include_aa: #{opts[:include_aa]}
        </div>
        <table>
        <thead><tr><th>文件 / File</th><th>状态 / Status</th><th>不一致% / Mismatch</th>
        <th>期望 / Expected</th><th>实际 / Actual</th><th>差异 / Diff</th></tr></thead>
        <tbody>
        #{rows.join("\n")}
        </tbody></table>
        </body></html>
      HTML
      File.write(abs_path, html)
      abs_path
    end

    # 单行：文件名 / 徽章 / 不一致% / 三列缩略图（图片复制到报告目录，src 为相对文件名）
    def html_row(item, report_dir, actual_dir, expected_dir)
      base = File.basename(item[:name], ".*")
      cells = {}
      { "expected" => File.join(expected_dir, item[:name]),
        "actual" => File.join(actual_dir, item[:name]),
        "diff" => item[:diff_image] }.each do |kind, src|
        next unless src && File.exist?(src)
        dst = "#{base}.#{kind}.png"
        FileUtils.cp(src, File.join(report_dir, dst))
        cells[kind] = "<img src=\"#{esc(dst)}\" alt=\"#{esc(kind)}\">"
      end
      pct = item[:mismatch_pct].nil? ? '<span class="none">—</span>' : format("%.3f%%", item[:mismatch_pct])
      badge = BADGE.fetch(item[:status], item[:status])
      "<tr><td>#{esc(item[:name])}</td>" \
        "<td><span class=\"badge #{badge}\">#{badge}</span></td>" \
        "<td>#{pct}</td>" \
        "<td>#{cells["expected"] || '<span class="none">—</span>'}</td>" \
        "<td>#{cells["actual"] || '<span class="none">—</span>'}</td>" \
        "<td>#{cells["diff"] || '<span class="none">—</span>'}</td></tr>"
    end

    def esc(s)
      s.to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;").gsub('"', "&quot;")
    end
  end
end
