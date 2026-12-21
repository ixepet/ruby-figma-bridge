# lib/ruby_figma_bridge/image_diff/chunky_png_driver.rb
# 纯 Ruby 驱动（chunky_png）：零外部二进制，vips 缺失时的自动回退。
# 归一化/阈值/舍入口径按 docs/reports/2026-12-21-image-diff-baseline.md 的实测基线对齐：
#   - 灰度 → R=G=B 精确复制（无 gamma）；chunky_png 读入时天然满足
#   - RGBA → 黑底合成 out = rgb * a / 255（整除截断，与 vips flatten 实测差 ≤1）
#   - 不一致判定为严格大于 threshold（bandmean 恰等于阈值不计入）
# chunky_png 延迟 require：vips 路径完全不加载。

module RubyFigmaBridge
  module ImageDiff
    class ChunkyPngDriver < Driver
      DEFAULT_MAX_PIXELS = 4_000_000 # ≈2000×2000，纯 Ruby 逐像素的性能护栏

      def name
        "chunky_png"
      end

      def self.chunky_available?
        return @chunky_available unless @chunky_available.nil?
        @chunky_available = begin
          require "chunky_png"
          true
        rescue LoadError
          false
        end
      end

      def available?
        self.class.chunky_available?
      end

      def compare(design:, render:, out: "diff.png", threshold: 8, max_pixels: nil)
        unless self.class.chunky_available?
          raise RubyFigmaBridge::DiffError,
                "chunky_png gem 未安装（gem install chunky_png），或改用 vips：brew install vips"
        end
        max_pixels = (max_pixels || DEFAULT_MAX_PIXELS).to_i

        dd = png_dimensions(design)
        rd = png_dimensions(render)
        [dd, rd].each do |d|
          next unless d[:width] * d[:height] > max_pixels
          raise RubyFigmaBridge::DiffError,
                "图像过大（#{d[:width]}×#{d[:height]} > max_pixels=#{max_pixels}）：建议安装 libvips 走 vips 驱动，或显式提高 --max-pixels"
        end

        design_img = to_rgb_canvas(ChunkyPNG::Image.from_file(design))
        render_img = to_rgb_canvas(ChunkyPNG::Image.from_file(render))

        needed = rd[:width] != dd[:width] || rd[:height] != dd[:height]
        if needed
          scale = dd[:width].to_f / rd[:width]
          new_h = (rd[:height] * scale).round
          render_img = render_img.resample_bilinear(dd[:width], new_h)
          render_img = fit_canvas(render_img, dd[:width], dd[:height])
        end

        dpx = design_img.pixels
        rpx = render_img.pixels
        count = dpx.size
        sum = 0.0
        max = 0.0
        mismatch = 0
        heat = Array.new(count)
        i = 0
        while i < count
          p1 = dpx[i]
          p2 = rpx[i]
          # ChunkyPNG 复合色为 0xRRGGBBAA（红在最高位）
          dr = ((p1 >> 24) & 0xFF) - ((p2 >> 24) & 0xFF)
          dr = -dr if dr.negative?
          dg = ((p1 >> 16) & 0xFF) - ((p2 >> 16) & 0xFF)
          dg = -dg if dg.negative?
          db = ((p1 >> 8) & 0xFF) - ((p2 >> 8) & 0xFF)
          db = -db if db.negative?
          diff = (dr + dg + db) / 3.0
          sum += diff
          max = diff if diff > max
          mismatch += 1 if diff > threshold
          v = (diff * 255.0 / [threshold, 1].max).round
          v = 255 if v > 255
          heat[i] = (v << 24) | (v << 16) | (v << 8) | 0xFF
          i += 1
        end

        mismatch_pct = mismatch.zero? ? 0.0 : mismatch.to_f / count * 100.0
        if out
          hm = ChunkyPNG::Image.new(dd[:width], dd[:height])
          hm.pixels.replace(heat)
          hm.save(out)
        end

        Result.new(
          mismatch_pct: mismatch_pct.round(3),
          mismatch_pixels: mismatch,
          mean: (sum / count).round(3),
          max: max.round(1),
          threshold: threshold,
          design_size: { width: dd[:width], height: dd[:height] },
          render_size: { width: rd[:width], height: rd[:height] },
          effective_samples: count,
          diff_image: out,
          driver: "chunky_png",
          fallback_used: false,
          resize: {
            needed: needed,
            method: needed ? "chunky_bilinear" : nil,
            render_original: { width: rd[:width], height: rd[:height] },
            design: { width: dd[:width], height: dd[:height] }
          }
        )
      end

      # 不加载整图，直接从 PNG IHDR 读宽高（护栏要在读图前生效）
      def png_dimensions(path)
        head = File.binread(path, 26)
        raise RubyFigmaBridge::DiffError, "不是 PNG 文件: #{path}" unless head && head[0, 8] == "\x89PNG\r\n\x1A\n".b
        w, h = head[16, 8].unpack("N2")
        raise RubyFigmaBridge::DiffError, "无法解析 PNG 尺寸: #{path}" unless w && h && w.positive? && h.positive?
        { width: w, height: h }
      end

      # 统一归一化为不透明 RGB（0xRRGGBBAA）：a=255 原样；否则黑底 rgb*a/255（截断，与 vips flatten 实测一致）
      def to_rgb_canvas(img)
        px = img.pixels
        out = Array.new(px.size)
        i = 0
        while i < px.size
          p = px[i]
          a = p & 0xFF
          out[i] = if a == 255
                     p
                   elsif a.zero?
                     0x000000FF
                   else
                     r = ((p >> 24) & 0xFF) * a / 255
                     g = ((p >> 16) & 0xFF) * a / 255
                     b = ((p >> 8) & 0xFF) * a / 255
                     (r << 24) | (g << 16) | (b << 8) | 0xFF
                   end
          i += 1
        end
        canvas = ChunkyPNG::Image.new(img.width, img.height)
        canvas.pixels.replace(out)
        canvas
      end

      # 黑底补齐 / 裁切到目标画布
      def fit_canvas(img, w, h)
        return img if img.width == w && img.height == h
        canvas = ChunkyPNG::Image.new(w, h, ChunkyPNG::Color::BLACK)
        cw = [img.width, w].min
        ch = [img.height, h].min
        y = 0
        while y < ch
          x = 0
          while x < cw
            canvas[x, y] = img[x, y]
            x += 1
          end
          y += 1
        end
        canvas
      end
    end
  end
end
