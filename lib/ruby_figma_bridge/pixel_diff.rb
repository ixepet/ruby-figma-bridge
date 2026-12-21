# lib/ruby_figma_bridge/pixel_diff.rb
# 像素级 diff 的兼容门面：v0.12.4 起底层为双驱动架构（image_diff/）。
#   - 有 vips 用 vips；没有则自动落到 chunky_png（纯 Ruby），输出字段/阈值语义/退出码一致
#   - --driver=auto|vips|chunky_png；显式 vips 而 vips 缺失时报错不降级
# v0.13.0：chunky_png 驱动新增 metric=perceptual（pixelmatch 语义：YIQ 感知色差、
#   抗锯齿忽略、annotated 标注图）；vips 收到这些选项时显式报错，bandmean 基线不变。
# v0.14.0：区域化感知（像素→文字归因）——regions/crops 参数透传驱动，chunky_png 产出
#   Result.regions（连通域 + missing/extra/offset/color/text_edge 判定），vips 恒 nil。
# 旧调用方（figma-diff / figma-verify / doctor / 测试）签名不变。

require_relative "image_diff/driver"
require_relative "image_diff/vips_driver"
require_relative "image_diff/chunky_png_driver"
require_relative "image_diff/selector"

module RubyFigmaBridge
  class DiffError < StandardError; end

  module PixelDiff
    module_function

    # 比较两张图。design: 设计截图路径; render: 渲染截图路径; out: 热力图输出路径;
    # threshold: 判定差异的阈值——bandmean 为 0-255 灰度带均值（默认 8，严格大于才计入），
    #            perceptual 为 pixelmatch 的 0-1（默认 0.1）; driver: auto|vips|chunky_png;
    # max_pixels: chunky_png 大图护栏（默认 4_000_000，vips 驱动忽略）;
    # metric: bandmean|perceptual; include_aa: perceptual 下是否计入抗锯齿像素（默认忽略）;
    # diff_style: heatmap|annotated（annotated 仅 perceptual）; diff_mask: annotated 背景透明（仅 annotated）;
    # regions: v0.14.0 区域化感知开关（默认开，仅 chunky_png 产出，vips 恒 nil）;
    # crops: 非空目录则把 top 区域从 design/render/diff 三图裁片存盘（仅 chunky_png）。
    # 返回 Hash：旧字段全部保留，新增 driver / fallback_used / effective_samples / resize /
    # metric / aa_pixels_ignored / diff_style / regions。
    def compare(design:, render:, out: "diff.png", threshold: nil, driver: "auto", max_pixels: nil,
                metric: "bandmean", include_aa: false, diff_style: "heatmap", diff_mask: false,
                regions: true, crops: nil)
      raise DiffError, "设计图不存在: #{design}" unless File.exist?(design)
      raise DiffError, "渲染图不存在: #{render}" unless File.exist?(render)

      metric = metric.to_s
      diff_style = diff_style.to_s
      unless ImageDiff::METRICS.include?(metric)
        raise DiffError, "未知的 metric: #{metric}（可选 bandmean / perceptual）"
      end
      unless ImageDiff::DIFF_STYLES.include?(diff_style)
        raise DiffError, "未知的 diff_style: #{diff_style}（可选 heatmap / annotated）"
      end
      raise DiffError, "diff_style=annotated 仅支持 metric=perceptual" if diff_style == "annotated" && metric != "perceptual"
      raise DiffError, "diff_mask 仅支持 metric=perceptual + diff_style=annotated" if diff_mask && diff_style != "annotated"

      if metric == "perceptual"
        threshold = threshold.nil? ? 0.1 : threshold.to_f
        raise DiffError, "perceptual 的 threshold 必须在 0-1 之间: #{threshold}" if threshold.negative? || threshold > 1.0
      else
        threshold = threshold.nil? ? 8 : threshold.to_i
        raise DiffError, "threshold 必须为非负整数: #{threshold}" if threshold.negative?
      end

      drv, fallback = ImageDiff::Selector.resolve(driver: driver)
      result = drv.compare(design: design, render: render, out: out, threshold: threshold,
                           max_pixels: max_pixels, metric: metric, include_aa: !!include_aa,
                           diff_style: diff_style, diff_mask: !!diff_mask,
                           regions: regions != false, crops: crops)
      result.fallback_used = fallback
      result.to_h_compat
    end

    # ---- 向后兼容委托（doctor / 旧测试仍在用）----
    # v0.16.2：平台感知的 libvips 安装提示（此前 doctor 在 Linux 上也提示 brew）
    def install_hint
      host = RbConfig::CONFIG["host_os"].to_s
      case host
      when /darwin/ then "brew install vips"
      when /linux/ then "Debian/Ubuntu: sudo apt-get install libvips-tools；Fedora: sudo dnf install vips；Arch: sudo pacman -S vips"
      else "install libvips (macOS: brew install vips; Linux: apt-get install libvips-tools)"
      end
    end

    def vips_available?
      ImageDiff::VipsDriver.available?
    end

    def vips_bin
      ImageDiff::VipsDriver.vips_bin
    end

    def vipsheader_bin
      ImageDiff::VipsDriver.vipsheader_bin
    end

    def dims(path)
      ImageDiff::VipsDriver.dims(path)
    end

    def normalize_rgb(src, dst)
      ImageDiff::VipsDriver.normalize_rgb(src, dst)
    end
  end
end
