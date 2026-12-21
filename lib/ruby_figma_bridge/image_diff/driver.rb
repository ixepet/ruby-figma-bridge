# lib/ruby_figma_bridge/image_diff/driver.rb
# 图像 diff 驱动的公共接口与统一结果结构（vips / chunky_png 双驱动）。
# 约定：驱动只负责算指标与写热力图；fallback_used 由门面（PixelDiff.compare）统一回填。

module RubyFigmaBridge
  module ImageDiff
    METRICS = %w[bandmean perceptual].freeze
    DIFF_STYLES = %w[heatmap annotated].freeze

    # 两套驱动的统一返回结构。resize 为 Hash：
    # { needed:, method:, render_original: {width:, height:}, design: {width:, height:} }
    # 同尺寸时 method 为 nil。
    # v0.13.0 追加感知度量字段（additive，不影响旧键）：
    #   metric: "bandmean"（0-255 灰度带均值）| "perceptual"（pixelmatch YIQ，threshold 为 0-1）
    #   aa_pixels_ignored: perceptual 模式下被抗锯齿检测忽略的像素数（bandmean 恒为 0）
    #   diff_style: "heatmap" | "annotated"
    # v0.14.0 追加 regions（additive）：diff 区域化感知结果，每项含
    #   bbox/pixels/density/kind/likely_cause/suggested_recipe/details/mismatch_pct（见 diff_regions.rb +
    #   diff_classify.rb）。仅 chunky_png 驱动产出；vips 驱动无像素级掩码，恒为 nil。
    Result = Struct.new(
      :mismatch_pct, :mismatch_pixels, :mean, :max, :threshold,
      :design_size, :render_size, :effective_samples,
      :diff_image, :driver, :fallback_used, :resize,
      :metric, :aa_pixels_ignored, :diff_style, :regions,
      keyword_init: true
    ) do
      # 转成兼容旧 PixelDiff.compare 返回值的 Hash（旧键一个不少），并追加新字段。
      # regions: v0.14.0 区域化感知结果；vips 驱动恒为 nil（无像素级掩码），旧调用方按 nil 忽略即可。
      def to_h_compat
        {
          mismatch_pct: mismatch_pct,
          mismatch_pixels: mismatch_pixels,
          mean: mean,
          max: max,
          threshold: threshold,
          sample_count: effective_samples,
          effective_samples: effective_samples,
          design_size: design_size,
          render_size: render_size,
          resized: resize[:needed],
          resize: resize,
          diff_image: diff_image,
          driver: driver,
          fallback_used: fallback_used,
          metric: metric,
          aa_pixels_ignored: aa_pixels_ignored,
          diff_style: diff_style,
          regions: regions
        }
      end
    end

    class Driver
      def name
        raise NotImplementedError
      end

      def available?
        raise NotImplementedError
      end

      # 返回 Result。max_pixels 仅对纯 Ruby 驱动有护栏意义，vips 忽略。
      # metric/include_aa/diff_style/diff_mask 为 v0.13.0 感知度量选项，仅 chunky_png 支持。
      # regions/crops 为 v0.14.0 区域化感知选项，仅 chunky_png 支持（vips 恒 regions=nil）：
      #   regions: 是否做连通域切分+类型判定（默认开）；crops: 非空目录则把 top 区域三图裁片存盘。
      def compare(design:, render:, out:, threshold:, max_pixels: nil,
                  metric: "bandmean", include_aa: false, diff_style: "heatmap", diff_mask: false,
                  regions: true, crops: nil)
        raise NotImplementedError
      end
    end
  end
end
