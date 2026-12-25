# lib/ruby_figma_bridge/measure.rb
# v0.16.5 新增：批量 bbox 像素偏差量化门面。
#
# 解决的问题：Agent 做 Figma 像素对齐时，反复串行"改一个坐标→截图→量一个 bbox→发现偏差→再改"，
# 在多元素场景下容易振荡不收敛。本模块提供**一次性对一组 bbox 批量量化**的入口——
# 先把所有目标元素的偏差矩阵跑完，再批量写入 Figma，避免振荡。
#
# 架构：整图只加载一次 → 对每个 bbox 在内存里遍历子区域做逐像素 diff → 输出每个 target 的
# mismatch_pct / mean / max / 中心取色 / 偏差类型（offset / color / missing / extra）。
#
# 驱动：底层复用 ChunkyPngDriver 的 bandmean / perceptual 逻辑（整图 in-memory 最省 IO）；
# VipsDriver 作为 fallback 保留（大图场景），但 vips 驱动不支持 perceptual 与取色，
# 会对每个 bbox 单独 crop + bandmean。

require "fileutils"
require_relative "image_diff/driver"
require_relative "image_diff/vips_driver"
require_relative "image_diff/chunky_png_driver"
require_relative "image_diff/selector"
require_relative "diff_regions"
require_relative "diff_classify"

module RubyFigmaBridge
  module Measure
    module_function

    # 批量 bbox 偏差量化。
    #
    # @param design   [String]        设计截图路径（参考图）
    # @param render   [String]        渲染/当前截图路径
    # @param targets  [Array<Hash>]   [{ name: "coin_icon", x:, y:, w:, h: }, ...]
    #                                  每个元素必须含 name（可空字符串）和 bbox 四元组
    # @param threshold [Float/Integer] bandmean: 0-255 默认 8；perceptual: 0-1 默认 0.1
    # @param driver   [String]        auto | chunky_png | vips；默认 auto
    # @param metric   [String]        bandmean | perceptual（perceptual 仅 chunky_png）
    # @param include_aa [Boolean]     perceptual 下是否计入抗锯齿（默认 false，AA 像素不计入 mismatch）
    # @param max_pixels [Integer]     chunky_png 大图护栏（默认 4_000_000）
    #
    # @return [Hash]
    #   {
    #     driver:       "chunky_png" | "vips",
    #     fallback_used: bool,
    #     metric:       "bandmean" | "perceptual",
    #     design_size:  { width:, height: },
    #     render_size:  { width:, height: },
    #     resize:       { needed:, method:, render_original:, design: },
    #     regions:      [ { name:, bbox:, mismatch_pct:, mismatch_pixels:, mean:, max:,
    #                        threshold:, center_design: "#rrggbb", center_render: "#rrggbb",
    #                        kind:, likely_cause:, details: }, ... ]
    #   }
    def diff_per_regions(design:, render:, targets:, threshold: nil, driver: "auto",
                         metric: "bandmean", include_aa: false, max_pixels: nil)
      raise DiffError, "设计图不存在: #{design}" unless File.exist?(design)
      raise DiffError, "渲染图不存在: #{render}" unless File.exist?(render)

      drv, fallback = ImageDiff::Selector.resolve(driver: driver)

      metric = metric.to_s
      unless ImageDiff::METRICS.include?(metric)
        raise DiffError, "未知 metric: #{metric}（可选 bandmean / perceptual）"
      end

      # 阈值归一化（与 PixelDiff.compare 对齐）
      if metric == "perceptual"
        threshold = threshold.nil? ? 0.1 : threshold.to_f
        raise DiffError, "perceptual threshold 必须在 0-1: #{threshold}" if threshold.negative? || threshold > 1.0
      else
        threshold = threshold.nil? ? 8 : threshold.to_i
        raise DiffError, "threshold 必须非负整数: #{threshold}" if threshold.negative?
      end

      targets = normalize_targets(targets)

      # ChunkyPngDriver 在内存里做 per-region 最省 IO
      if drv.is_a?(ImageDiff::ChunkyPngDriver)
        return chunky_per_region(design, render, targets, threshold, metric, include_aa, max_pixels, fallback)
      end

      # VipsDriver 只能 per-bbox 单独 crop + diff
      vips_per_region(drv, design, render, targets, threshold, metric, fallback)
    end

    private_class_method def normalize_targets(targets)
      raise DiffError, "targets 必须是非空数组" unless targets.is_a?(Array) && !targets.empty?
      targets.map.with_index do |t, i|
        n = t.to_h.transform_keys(&:to_s)
        raise DiffError, "target[#{i}] 缺少 x/y/w/h 字段" unless %w[x y w h].all? { |k| n[k].is_a?(Numeric) }
        raise DiffError, "target[#{i}] w/h 必须为正数: w=#{n["w"]}, h=#{n["h"]}" unless n["w"].to_i.positive? && n["h"].to_i.positive?
        {
          "name" => n["name"] || n["id"] || "target#{i + 1}",
          "x" => n["x"].to_i,
          "y" => n["y"].to_i,
          "w" => n["w"].to_i,
          "h" => n["h"].to_i
        }
      end
    end

    # 将所有 bbox 与设计画布求交，四个方向统一处理。完全越界的目标进入 skipped，
    # 部分越界的目标保留 requested_bbox + clipped 标记，避免静默测量错误像素。
    private_class_method def clip_targets(targets, width, height)
      valid = []
      skipped = []
      targets.each do |t|
        requested = { x: t["x"], y: t["y"], w: t["w"], h: t["h"] }
        x0 = [t["x"], 0].max
        y0 = [t["y"], 0].max
        x1 = [t["x"] + t["w"], width].min
        y1 = [t["y"] + t["h"], height].min
        if x1 <= x0 || y1 <= y0
          skipped << { name: t["name"], bbox: requested, reason: "outside_canvas" }
          next
        end
        clipped = t.merge("x" => x0, "y" => y0, "w" => x1 - x0, "h" => y1 - y0)
        clipped["requested_bbox"] = requested if requested != { x: x0, y: y0, w: x1 - x0, h: y1 - y0 }
        valid << clipped
      end
      [valid, skipped]
    end

    private_class_method def region_identity(t)
      identity = { name: t["name"], bbox: { x: t["x"], y: t["y"], w: t["w"], h: t["h"] } }
      if t["requested_bbox"]
        identity[:requested_bbox] = t["requested_bbox"]
        identity[:clipped] = true
      end
      identity
    end

    # ---- ChunkyPngDriver 路径：整图加载一次，逐 bbox 在内存里遍历 ----
    private_class_method def chunky_per_region(design, render, targets, threshold, metric, include_aa, max_pixels, fallback)
      require "chunky_png"

      max_pixels = (max_pixels || ImageDiff::ChunkyPngDriver::DEFAULT_MAX_PIXELS).to_i

      dd = ImageDiff::ChunkyPngDriver.new.send(:png_dimensions, design)
      rd = ImageDiff::ChunkyPngDriver.new.send(:png_dimensions, render)
      [dd, rd].each do |d|
        next unless d[:width] * d[:height] > max_pixels
        raise DiffError, "图像过大（#{d[:width]}×#{d[:height]} > max_pixels=#{max_pixels}），建议 --driver=vips 或提高 --max_pixels"
      end
      targets, skipped = clip_targets(targets, dd[:width], dd[:height])

      design_img = ImageDiff::ChunkyPngDriver.new.send(:to_rgb_canvas, ChunkyPNG::Image.from_file(design))
      render_img = ImageDiff::ChunkyPngDriver.new.send(:to_rgb_canvas, ChunkyPNG::Image.from_file(render))

      # 尺寸对齐（与整图 diff 同逻辑：渲染图缩放到设计图宽度）
      needed = rd[:width] != dd[:width] || rd[:height] != dd[:height]
      if needed
        scale = dd[:width].to_f / rd[:width]
        new_h = (rd[:height] * scale).round
        render_img = render_img.resample_bilinear(dd[:width], new_h)
        render_img = ImageDiff::ChunkyPngDriver.new.send(:fit_canvas, render_img, dd[:width], dd[:height])
      end

      dpx = design_img.pixels
      rpx = render_img.pixels
      w = dd[:width]
      h = dd[:height]

      regions = targets.map do |t|
        x0 = t["x"]
        y0 = t["y"]
        cw = t["w"]
        ch = t["h"]
        region_diff(dpx, rpx, w, h, x0, y0, cw, ch, threshold, metric, include_aa)
          .merge(region_identity(t))
      end

      {
        driver: "chunky_png",
        fallback_used: fallback,
        metric: metric,
        design_size: { width: dd[:width], height: dd[:height] },
        render_size: { width: rd[:width], height: rd[:height] },
        resize: {
          needed: needed,
          method: needed ? "chunky_bilinear" : nil,
          render_original: { width: rd[:width], height: rd[:height] },
          design: { width: dd[:width], height: dd[:height] }
        },
        regions: regions,
        skipped: skipped
      }
    end

    # 对单个 bbox 子区域做逐像素 diff（bandmean 或 perceptual），
    # 返回 mismatch 统计 + 中心取色 + 偏差类别判定
    private_class_method def region_diff(dpx, rpx, w, h, x0, y0, cw, ch, threshold, metric, include_aa)
      # 先拿中心色（两边都要）
      cx = x0 + cw / 2
      cy = y0 + ch / 2
      center_design = xyrgb_to_hex(dpx, w, cx, cy)
      center_render = xyrgb_to_hex(rpx, w, cx, cy)

      mismatch = 0
      aa_ignored = 0
      sum = 0.0
      max = 0.0
      pxmask = Array.new(cw * ch, 0) # 子区域内的 mismatch 强度掩码（连通域分类用）

      chkls = ImageDiff::ChunkyPngDriver.new

      j = 0
      yy = y0
      while yy < y0 + ch
        xx = x0
        while xx < x0 + cw
          i_abs = yy * w + xx
          p1 = dpx[i_abs]
          p2 = rpx[i_abs]

          dr = ((p1 >> 24) & 0xFF) - ((p2 >> 24) & 0xFF)
          dg = ((p1 >> 16) & 0xFF) - ((p2 >> 16) & 0xFF)
          db = ((p1 >> 8) & 0xFF) - ((p2 >> 8) & 0xFF)
          adr = dr.negative? ? -dr : dr
          adg = dg.negative? ? -dg : dg
          adb = db.negative? ? -db : db
          band = (adr + adg + adb) / 3.0
          sum += band
          max = band if band > max

          is_diff = false
          if metric == "perceptual"
            delta = p1 == p2 ? 0.0 : chkls.send(:color_delta, p1, p2, false).abs
            max_delta = 35215.0 * threshold.to_f * threshold.to_f
            if delta.abs > max_delta
              # AA 判定用绝对坐标（x=xx, y=yy），但像素数组引用绝对 dpx/rpx
              if !include_aa && (chkls.send(:antialiased?, dpx, xx, yy, w, h, rpx) ||
                                 chkls.send(:antialiased?, rpx, xx, yy, w, h, dpx))
                aa_ignored += 1
              else
                mismatch += 1
                v = (Math.sqrt(delta.abs) / ImageDiff::ChunkyPngDriver::SQRT_MAX_DELTA * 255.0).round
                pxmask[j] = v > 255 ? 255 : v
                is_diff = true
              end
            end
          else # bandmean
            if band > threshold
              mismatch += 1
              v = (band * 255.0 / [threshold, 1].max).round
              v = 255 if v > 255
              pxmask[j] = v
              is_diff = true
            end
          end

          j += 1
          xx += 1
        end
        yy += 1
      end

      samples = cw * ch
      mismatch_pct = samples.zero? ? 0.0 : mismatch.to_f / samples * 100.0
      mean_band = samples.zero? ? 0.0 : sum / samples

      # 偏差类别判定（仅对 chunk 本身做 DiffClassify，不跨 chunk 合并）
      classified = classify_chunk(pxmask, dpx, rpx, w, h, x0, y0, cw, ch, threshold, metric)

      {
        mismatch_pct: mismatch_pct.round(3),
        mismatch_pixels: mismatch,
        mean: mean_band.round(3),
        max: max.round(1),
        threshold: threshold,
        samples: samples,
        aa_pixels_ignored: aa_ignored,
        center_design: center_design,
        center_render: center_render
      }.merge(classified)
    end

    # 对单个 bbox chunk 的 pxmask 做连通域 + 分类（复用 DiffClassify.classify 接口）
    private_class_method def classify_chunk(pxmask, dpx, rpx, full_w, full_h, x0, y0, cw, ch, threshold, metric)
      # DiffRegions.extract 期望全局掩码；这里 chunk 内可能有多个连通域，
      # 取强度最高的 3 个做 top_k 判定，避免小瑕疵噪声
      regions = []
      if pxmask.any? { |v| v.positive? }
        # 用局部坐标构建最小 bbox 掩码数组，坐标需映射到绝对 dpx/rpx 索引
        # 简化方案：把 chunk 本身当成"唯一 region"（rank=1），直接 classify 整个 chunk
        chunk_region = {
          rank: 1,
          bbox: { x: x0, y: y0, w: cw, h: ch },
          pixels: pxmask.count { |v| v.positive? },
          density: pxmask.count { |v| v.positive? }.to_f / (cw * ch)
        }
        cls = DiffClassify.classify(
          dpx, rpx, full_w, full_h,
          chunk_region,
          threshold: threshold, metric: metric
        )
        regions << cls if cls
      end

      if regions.empty?
        { kind: "match", likely_cause: nil, details: nil }
      else
        top = regions.first
        {
          kind: top[:kind],
          likely_cause: top[:likely_cause],
          details: top[:details]
        }
      end
    end

    private_class_method def xyrgb_to_hex(px, w, x, y)
      return "#000000" if x < 0 || y < 0 || x >= w
      idx = y * w + x
      return "#000000" if idx >= px.length
      p = px[idx]
      r = (p >> 24) & 0xFF
      g = (p >> 16) & 0xFF
      b = (p >> 8) & 0xFF
      "#%02x%02x%02x" % [r, g, b]
    end

    # ---- VipsDriver 路径：归一化并对齐整图后，再按相同 bbox crop + bandmean ----
    private_class_method def vips_per_region(vips_drv, design, render, targets, threshold, metric, fallback)
      require "tmpdir"
      raise DiffError, "vips 驱动不支持 perceptual，需改用 --driver=chunky_png --metric=perceptual" unless metric == "bandmean"

      dd = vips_drv.class.dims(design)
      rd = vips_drv.class.dims(render)
      needed = rd[:width] != dd[:width] || rd[:height] != dd[:height]
      targets, skipped = clip_targets(targets, dd[:width], dd[:height])

      regions = Dir.mktmpdir do |tmp|
        d_norm = File.join(tmp, "design_normalized.png")
        r_norm = File.join(tmp, "render_normalized.png")
        vips_drv.class.normalize_rgb(design, d_norm)
        vips_drv.class.normalize_rgb(render, r_norm)
        r_aligned = File.join(tmp, "render_aligned.png")

        if needed
          resized = File.join(tmp, "render_resized.png")
          scale = dd[:width].to_f / rd[:width]
          vips_drv.class.sh("resize", r_norm, resized, scale.to_s, "--kernel", "lanczos3")
          current = resized
          rsd = vips_drv.class.dims(current)
          crop_w = [rsd[:width], dd[:width]].min
          crop_h = [rsd[:height], dd[:height]].min
          if rsd[:width] != crop_w || rsd[:height] != crop_h
            cropped = File.join(tmp, "render_cropped.png")
            vips_drv.class.sh("crop", current, cropped, "0", "0", crop_w.to_s, crop_h.to_s)
            current = cropped
            rsd = vips_drv.class.dims(current)
          end
          if rsd[:width] != dd[:width] || rsd[:height] != dd[:height]
            vips_drv.class.sh("embed", current, r_aligned, "0", "0", dd[:width].to_s, dd[:height].to_s)
          else
            FileUtils.cp(current, r_aligned)
          end
        else
          FileUtils.cp(r_norm, r_aligned)
        end

        targets.each_with_index.map do |t, index|
          x0 = t["x"]
          y0 = t["y"]
          cw = t["w"]
          ch = t["h"]
          d_crop = File.join(tmp, "design_#{index}.png")
          r_crop = File.join(tmp, "render_#{index}.png")
          vips_drv.class.sh("crop", d_norm, d_crop, x0.to_s, y0.to_s, cw.to_s, ch.to_s)
          vips_drv.class.sh("crop", r_aligned, r_crop, x0.to_s, y0.to_s, cw.to_s, ch.to_s)
          res = vips_region_bandmean(vips_drv, d_crop, r_crop, threshold.to_i)
          res.merge(region_identity(t)).merge(
            center_design: nil, center_render: nil, aa_pixels_ignored: 0,
            kind: res[:mismatch_pct].to_f > 0.0 ? "unknown" : "match",
            likely_cause: nil, details: nil
          )
        end
      end

      {
        driver: "vips",
        fallback_used: fallback,
        metric: "bandmean",
        design_size: { width: dd[:width], height: dd[:height] },
        render_size: { width: rd[:width], height: rd[:height] },
        resize: {
          needed: needed,
          method: needed ? "vips_lanczos3" : nil,
          render_original: { width: rd[:width], height: rd[:height] },
          design: { width: dd[:width], height: dd[:height] }
        },
        regions: regions,
        skipped: skipped
      }
    end

    # 对两张已归一化、尺寸完全相同的 crop 图跑 bandmean diff。
    private_class_method def vips_region_bandmean(vips_drv, design_crop, render_crop, threshold)
      Dir.mktmpdir do |tmp|
        d3 = File.join(tmp, "design_rgb.png")
        r3 = File.join(tmp, "render_rgb.png")
        vips_drv.class.normalize_rgb(design_crop, d3)
        vips_drv.class.normalize_rgb(render_crop, r3)
        dd = vips_drv.class.dims(d3)
        rd = vips_drv.class.dims(r3)
        unless dd[:width] == rd[:width] && dd[:height] == rd[:height] && dd[:bands] == rd[:bands]
          raise DiffError, "crop 对齐失败：design=#{dd} render=#{rd}"
        end

        diff = File.join(tmp, "diff.v")
        abs = File.join(tmp, "abs.v")
        gray = File.join(tmp, "gray.v")
        mask = File.join(tmp, "mask.v")
        d16 = File.join(tmp, "d16.v")
        r16 = File.join(tmp, "r16.v")
        vips_drv.class.sh("cast", d3, d16, "float")
        vips_drv.class.sh("cast", r3, r16, "float")
        vips_drv.class.sh("subtract", d16, r16, diff)
        vips_drv.class.sh("abs", diff, abs)
        vips_drv.class.sh("bandmean", abs, gray)
        mean = vips_drv.class.sh("avg", gray).to_f
        max = vips_drv.class.sh("max", gray).to_f
        vips_drv.class.sh("relational_const", gray, mask, "more", threshold.to_s)
        sample_count = dd[:width] * dd[:height]
        raise DiffError, "crop 没有有效像素" unless sample_count.positive?
        mismatch_pixels = vips_drv.class.mask_mismatch_pixels(mask)
        mismatch_pct = mismatch_pixels.to_f / sample_count * 100.0

        {
          mismatch_pct: mismatch_pct.round(3),
          mismatch_pixels: mismatch_pixels,
          mean: mean.round(3),
          max: max.round(1),
          threshold: threshold,
          samples: sample_count
        }
      end
    end
  end
end
