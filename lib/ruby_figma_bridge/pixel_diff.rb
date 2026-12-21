# lib/ruby_figma_bridge/pixel_diff.rb
# 像素级 diff 的兼容门面：v0.12.4 起底层为双驱动架构（image_diff/）。
#   - 有 vips 用 vips；没有则自动落到 chunky_png（纯 Ruby），输出字段/阈值语义/退出码一致
#   - --driver=auto|vips|chunky_png；显式 vips 而 vips 缺失时报错不降级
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
    # threshold: 判定差异的灰度阈值(0-255，严格大于才计入); driver: auto|vips|chunky_png;
    # max_pixels: chunky_png 大图护栏（默认 4_000_000，vips 驱动忽略）。
    # 返回 Hash：旧字段全部保留，新增 driver / fallback_used / effective_samples / resize。
    def compare(design:, render:, out: "diff.png", threshold: 8, driver: "auto", max_pixels: nil)
      raise DiffError, "设计图不存在: #{design}" unless File.exist?(design)
      raise DiffError, "渲染图不存在: #{render}" unless File.exist?(render)
      threshold = threshold.to_i
      raise DiffError, "threshold 必须为非负整数: #{threshold}" if threshold.negative?

      drv, fallback = ImageDiff::Selector.resolve(driver: driver)
      result = drv.compare(design: design, render: render, out: out, threshold: threshold, max_pixels: max_pixels)
      result.fallback_used = fallback
      result.to_h_compat
    end

    # ---- 向后兼容委托（doctor / 旧测试仍在用）----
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
