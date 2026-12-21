# lib/ruby_figma_bridge/image_diff/chunky_png_driver.rb
# 纯 Ruby 驱动（chunky_png）：零外部二进制，vips 缺失时的自动回退。
# 归一化/阈值/舍入口径按 docs/reports/2026-12-21-image-diff-baseline.md 的实测基线对齐：
#   - 灰度 → R=G=B 精确复制（无 gamma）；chunky_png 读入时天然满足
#   - RGBA → 黑底合成 out = rgb * a / 255（整除截断，与 vips flatten 实测差 ≤1）
#   - 不一致判定为严格大于 threshold（bandmean 恰等于阈值不计入）
# v0.13.0 新增 metric="perceptual"（pixelmatch 语义：YIQ 感知色差 + 抗锯齿忽略 +
# annotated 标注图），bandmean 路径逐字节语义保持不变。
# v0.14.0 新增区域化感知：逐像素循环顺手记 mismatch 强度掩码（零额外遍历），
# 循环后走 DiffRegions.extract（连通域切分）+ DiffClassify.classify（类型判定），
# Result 追加 regions 字段；--regions=false 关闭；--crops=DIR 把 top 区域三图裁片存盘。
# chunky_png 延迟 require：vips 路径完全不加载。

require_relative "../diff_regions"
require_relative "../diff_classify"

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

      def compare(design:, render:, out: "diff.png", threshold: 8, max_pixels: nil,
                  metric: "bandmean", include_aa: false, diff_style: "heatmap", diff_mask: false,
                  regions: true, crops: nil)
        unless self.class.chunky_available?
          raise RubyFigmaBridge::DiffError,
                "chunky_png gem 未安装（gem install chunky_png），或改用 vips：#{RubyFigmaBridge::PixelDiff.install_hint}"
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

        if metric == "perceptual"
          return compare_perceptual(design_img, render_img, dd, rd, out, threshold,
                                    include_aa, diff_style, diff_mask, needed,
                                    regions: regions, crops: crops)
        end

        dpx = design_img.pixels
        rpx = render_img.pixels
        count = dpx.size
        sum = 0.0
        max = 0.0
        mismatch = 0
        heat = Array.new(count)
        # mismatch 强度掩码（0=一致，1-255=热力图同量纲强度），regions 开启才分配
        pxmask = regions ? Array.new(count, 0) : nil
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
          v = (diff * 255.0 / [threshold, 1].max).round
          v = 255 if v > 255
          if diff > threshold
            mismatch += 1
            pxmask[i] = v if pxmask
          end
          heat[i] = (v << 24) | (v << 16) | (v << 8) | 0xFF
          i += 1
        end

        mismatch_pct = mismatch.zero? ? 0.0 : mismatch.to_f / count * 100.0
        if out
          hm = ChunkyPNG::Image.new(dd[:width], dd[:height])
          hm.pixels.replace(heat)
          hm.save(out)
        end
        regs = build_regions(pxmask, dpx, rpx, dd[:width], dd[:height], threshold, "bandmean", crops, heat)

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
          metric: "bandmean",
          aa_pixels_ignored: 0,
          diff_style: "heatmap",
          regions: regs,
          resize: {
            needed: needed,
            method: needed ? "chunky_bilinear" : nil,
            render_original: { width: rd[:width], height: rd[:height] },
            design: { width: dd[:width], height: dd[:height] }
          }
        )
      end

      # ---- perceptual（pixelmatch 语义）----
      # 算法移植自 mapbox/pixelmatch v7（MIT, https://github.com/mapbox/pixelmatch），
      # YIQ 色差与抗锯齿判定（"Anti-aliased Pixel and Intensity Slope Detector",
      # V. Vysniauskas 2009）逐函数对齐；画布已经 to_rgb_canvas 拍平为不透明，
      # pixelmatch 中的 alpha 混合分支不会出现，故省略。
      # threshold 语义为 pixelmatch 的 0-1，内部 maxDelta = 35215 * threshold²。
      # mean/max 仍报告 bandmean（|dr|+|dg|+|db|/3）统计，保持与 vips 基线口径可比。
      def compare_perceptual(design_img, render_img, dd, rd, out, threshold,
                             include_aa, diff_style, diff_mask, needed,
                             regions: true, crops: nil)
        w = dd[:width]
        h = dd[:height]
        dpx = design_img.pixels
        rpx = render_img.pixels
        count = dpx.size
        max_delta = 35215.0 * threshold.to_f * threshold.to_f

        mismatch = 0
        aa_ignored = 0
        sum = 0.0
        max = 0.0

        # 输出缓冲：heatmap 为灰度热力图；annotated 为 pixelmatch 风格标注图
        heat = out && diff_style == "heatmap" ? Array.new(count) : nil
        ann = out && diff_style == "annotated" ? Array.new(count, diff_mask ? 0x00000000 : 0xFFFFFFFF) : nil
        # mismatch 强度掩码（0-255，sqrt 压缩到与热力图同量纲），regions 开启才分配
        pxmask = regions ? Array.new(count, 0) : nil

        i = 0
        while i < count
          p1 = dpx[i]
          p2 = rpx[i]
          # ChunkyPNG 复合色为 0xRRGGBBAA（红在最高位）
          dr = ((p1 >> 24) & 0xFF) - ((p2 >> 24) & 0xFF)
          dg = ((p1 >> 16) & 0xFF) - ((p2 >> 16) & 0xFF)
          db = ((p1 >> 8) & 0xFF) - ((p2 >> 8) & 0xFF)
          adr = dr.negative? ? -dr : dr
          adg = dg.negative? ? -dg : dg
          adb = db.negative? ? -db : db
          band = (adr + adg + adb) / 3.0 # bandmean 统计口径（与 vips 基线一致）
          sum += band
          max = band if band > max

          delta = p1 == p2 ? 0.0 : color_delta(p1, p2, false)
          if delta.abs > max_delta
            x = i % w
            y = i / w
            # 超阈值：先判断是否抗锯齿像素，默认忽略不计
            if !include_aa && (antialiased?(dpx, x, y, w, h, rpx) || antialiased?(rpx, x, y, w, h, dpx))
              aa_ignored += 1
              ann[i] = AA_COLOR if ann && !diff_mask # AA 像素画黄色（mask 模式不画）
            else
              mismatch += 1
              if pxmask
                iv = (Math.sqrt(delta.abs) / SQRT_MAX_DELTA * 255.0).round
                pxmask[i] = iv > 255 ? 255 : iv
              end
              if ann
                # delta 符号编码明暗方向（pixelmatch）：负值=渲染图更暗（dark-on-light）→ 备选色
                ann[i] = delta < 0 ? DIFF_COLOR_ALT : DIFF_COLOR
              end
            end
          elsif ann && !diff_mask
            # 相似像素：原图按 alpha=0.1 淡显为灰底（pixelmatch drawGrayPixel）
            ann[i] = gray_blend(p1)
          end
          if heat
            # 感知强度开方后映射 0-255（delta 是平方量纲，开方更接近线性视觉强度）
            v = (Math.sqrt(delta.abs) / SQRT_MAX_DELTA * 255.0).round
            v = 255 if v > 255
            heat[i] = (v << 24) | (v << 16) | (v << 8) | 0xFF
          end
          i += 1
        end

        mismatch_pct = mismatch.zero? ? 0.0 : mismatch.to_f / count * 100.0
        if out
          img = ChunkyPNG::Image.new(w, h)
          img.pixels.replace(heat || ann)
          img.save(out)
        end
        regs = build_regions(pxmask, dpx, rpx, w, h, threshold, "perceptual", crops, heat || ann)

        Result.new(
          mismatch_pct: mismatch_pct.round(3),
          mismatch_pixels: mismatch,
          mean: (sum / count).round(3),
          max: max.round(1),
          threshold: threshold.to_f,
          design_size: { width: w, height: h },
          render_size: { width: rd[:width], height: rd[:height] },
          effective_samples: count,
          diff_image: out,
          driver: "chunky_png",
          fallback_used: false,
          metric: "perceptual",
          aa_pixels_ignored: aa_ignored,
          diff_style: diff_style,
          regions: regs,
          resize: {
            needed: needed,
            method: needed ? "chunky_bilinear" : nil,
            render_original: { width: rd[:width], height: rd[:height] },
            design: { width: w, height: h }
          }
        )
      end

      # v0.14.0 区域化感知：掩码 → 连通域 → 类型判定（→ 可选裁图）。
      # 聚类与分类只在 mismatch>0 时进行，且采样有上限护栏，总开销远小于逐像素比对。
      def build_regions(pxmask, dpx, rpx, w, h, threshold, metric, crops, diff_buf)
        return nil unless pxmask
        tops = RubyFigmaBridge::DiffRegions.extract(pxmask, w, h)
        return [] if tops.empty?
        regs = tops.map do |r|
          RubyFigmaBridge::DiffClassify.classify(dpx, rpx, w, h, r, threshold: threshold, metric: metric)
        end
        write_region_crops(regs, crops, dpx, rpx, w, h, diff_buf) if crops
        regs
      end

      # 把每个 top 区域从 design/render/diff 三图裁小图存盘（chunky crop）；
      # region[:crop] 指向 diff 裁图（供 DiffAttribution top_regions 消费）。
      def write_region_crops(regions, dir, dpx, rpx, w, h, diff_buf)
        require "fileutils"
        FileUtils.mkdir_p(dir)
        dimg = ChunkyPNG::Image.new(w, h)
        dimg.pixels.replace(dpx)
        rimg = ChunkyPNG::Image.new(w, h)
        rimg.pixels.replace(rpx)
        diff_img = nil
        if diff_buf
          diff_img = ChunkyPNG::Image.new(w, h)
          diff_img.pixels.replace(diff_buf)
        end
        regions.each_with_index do |r, i|
          bb = r[:bbox]
          next unless bb
          x = bb[:x]
          y = bb[:y]
          cw = [bb[:w], w - x].min
          ch = [bb[:h], h - y].min
          next unless cw.positive? && ch.positive?
          r[:crop_design] = save_crop(dimg, x, y, cw, ch, File.join(dir, "region#{i + 1}_design.png"))
          r[:crop_render] = save_crop(rimg, x, y, cw, ch, File.join(dir, "region#{i + 1}_render.png"))
          r[:crop] = save_crop(diff_img, x, y, cw, ch, File.join(dir, "region#{i + 1}_diff.png")) if diff_img
        end
        regions
      end

      def save_crop(img, x, y, cw, ch, path)
        img.crop(x, y, cw, ch).save(path)
        path
      end

      DIFF_COLOR = 0xFF0000FF      # pixelmatch diffColor：差异像素红色（0xRRGGBBAA）
      DIFF_COLOR_ALT = 0xFFFF00FF  # pixelmatch diffColorAlt：dark-on-light 黄色
      AA_COLOR = 0xFFFF00FF        # pixelmatch aaColor：抗锯齿像素黄色
      GRAY_ALPHA = 0.1             # pixelmatch alpha：未变像素淡显不透明度
      SQRT_MAX_DELTA = Math.sqrt(35215.0)

      # YIQ 感知色差（pixelmatch colorDelta，MIT 出处见上）。
      # 返回带符号平方距离：y>0（img1 更亮）时取负，与 pixelmatch 一致。
      # 系数与 pixelmatch v5 相同：y/i/q 三通道加权和。
      def color_delta(p1, p2, y_only)
        r1 = (p1 >> 24) & 0xFF
        g1 = (p1 >> 16) & 0xFF
        b1 = (p1 >> 8) & 0xFF
        dr = r1 - ((p2 >> 24) & 0xFF)
        dg = g1 - ((p2 >> 16) & 0xFF)
        db = b1 - ((p2 >> 8) & 0xFF)
        return 0.0 if dr.zero? && dg.zero? && db.zero?

        y = dr * 0.29889531 + dg * 0.58662247 + db * 0.11448223
        return y if y_only # 仅亮度差（抗锯齿判定用）

        i = dr * 0.59597799 - dg * 0.27417610 - db * 0.32180189
        q = dr * 0.30942199 - dg * 0.522549 + db * 0.21312
        delta = 0.5053 * y * y + 0.299 * i * i + 0.1957 * q * q
        y > 0 ? -delta : delta
      end

      # 抗锯齿判定（pixelmatch antialiased，MIT 出处见上）：
      # 3×3 邻域内同色像素（含边缘补偿）>2 → 不是 AA；
      # 否则需同时存在更暗与更亮邻居，且最暗或最亮邻居在两图中都有 3+ 同色兄弟。
      def antialiased?(px, x1, y1, w, h, other)
        x0 = x1 - 1
        x0 = 0 if x0 < 0
        y0 = y1 - 1
        y0 = 0 if y0 < 0
        x2 = x1 + 1
        x2 = w - 1 if x2 > w - 1
        y2 = y1 + 1
        y2 = h - 1 if y2 > h - 1
        pos = y1 * w + x1
        center = px[pos]
        zeroes = (x1 == x0 || x1 == x2 || y1 == y0 || y1 == y2) ? 1 : 0
        min = 0.0
        max = 0.0
        min_x = 0
        min_y = 0
        max_x = 0
        max_y = 0

        x = x0
        while x <= x2
          y = y0
          while y <= y2
            unless x == x1 && y == y1
              delta = color_delta(center, px[y * w + x], true)
              if delta.zero?
                zeroes += 1
                return false if zeroes > 2 # 同色兄弟过多，肯定不是 AA
              elsif delta < min
                min = delta
                min_x = x
                min_y = y
              elsif delta > max
                max = delta
                max_x = x
                max_y = y
              end
            end
            y += 1
          end
          x += 1
        end

        # 没有"既更暗又有更亮"的邻居 → 不是强度斜坡，不是 AA
        return false if min.zero? || max.zero?

        (has_many_siblings?(px, min_x, min_y, w, h) && has_many_siblings?(other, min_x, min_y, w, h)) ||
          (has_many_siblings?(px, max_x, max_y, w, h) && has_many_siblings?(other, max_x, max_y, w, h))
      end

      # 该像素是否有 3+ 个同色邻居（pixelmatch hasManySiblings，MIT 出处见上）
      def has_many_siblings?(px, x1, y1, w, h)
        x0 = x1 - 1
        x0 = 0 if x0 < 0
        y0 = y1 - 1
        y0 = 0 if y0 < 0
        x2 = x1 + 1
        x2 = w - 1 if x2 > w - 1
        y2 = y1 + 1
        y2 = h - 1 if y2 > h - 1
        val = px[y1 * w + x1]
        zeroes = (x1 == x0 || x1 == x2 || y1 == y0 || y1 == y2) ? 1 : 0

        x = x0
        while x <= x2
          y = y0
          while y <= y2
            unless x == x1 && y == y1
              zeroes += 1 if px[y * w + x] == val
              return true if zeroes > 2
            end
            y += 1
          end
          x += 1
        end
        false
      end

      # 未变像素淡显：亮度按 pixelmatch drawGrayPixel 合成到白底（a 恒为 255）
      def gray_blend(p)
        r = (p >> 24) & 0xFF
        g = (p >> 16) & 0xFF
        b = (p >> 8) & 0xFF
        lum = r * 0.29889531 + g * 0.58662247 + b * 0.11448223
        v = (255 + (lum - 255) * GRAY_ALPHA).round
        v = 0 if v < 0
        v = 255 if v > 255
        (v << 24) | (v << 16) | (v << 8) | 0xFF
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
