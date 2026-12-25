# lib/ruby_figma_bridge/image_diff/vips_driver.rb
# vips CLI 驱动：原 lib/ruby_figma_bridge/pixel_diff.rb 的逻辑原样迁移，
# 输出字段与舍入保持完全一致，新增 resize 结构记录尺寸对齐细节。

require "shellwords"
require "tmpdir"
require "fileutils"

module RubyFigmaBridge
  module ImageDiff
    class VipsDriver < Driver
      def name
        "vips"
      end

      def self.env_bin
        v = ENV["RUBY_FIGMA_BRIDGE_VIPS"]
        v && !v.empty? ? v : nil
      end

      def self.candidates(bin_name)
        cands = []
        env = env_bin
        if env && bin_name == "vips"
          cands << env
        elsif env
          cands << env.sub(/vips\z/, "vipsheader")
        end
        cands << bin_name
        cands << "/opt/homebrew/bin/#{bin_name}"
        cands.compact.uniq
      end

      # 执行 vips --version 成功才算可用
      def self.probe(bin)
        system(bin, "--version", out: File::NULL, err: File::NULL)
      end

      def self.resolve_bin(bin_name)
        candidates(bin_name).find { |b| probe(b) }
      end

      def self.available?
        !resolve_bin("vips").nil?
      end

      def available?
        self.class.available?
      end

      def self.vips_bin
        @vips_bin ||= resolve_bin("vips") ||
          raise(RubyFigmaBridge::DiffError, "找不到 vips CLI（需要 libvips，如 /opt/homebrew/bin/vips）")
      end

      def vips_bin
        self.class.vips_bin
      end

      def self.sh(*args)
        cmd = ([vips_bin] + args).shelljoin
        out = `#{cmd} 2>&1`
        raise RubyFigmaBridge::DiffError, "vips 执行失败: #{cmd}\n#{out}" unless $?.success?
        out
      end

      # vipsheader 二进制（vips 8.x 的 CLI 没有 header action）
      # 输出形如 "/tmp/t.png: 100x100 uchar, 1 band, b-w, pngload"
      def self.vipsheader_bin
        @vipsheader_bin ||= begin
          bin = candidates("vipsheader").find do |b|
            probe(b) || system(b, __FILE__, out: File::NULL, err: File::NULL) # 用任意存在文件探测可执行性
          end
          raise RubyFigmaBridge::DiffError, "找不到 vipsheader（libvips 不完整）" unless bin
          bin
        end
      end

      def self.dims(path)
        bin = vipsheader_bin
        out = `#{bin.shellescape} #{path.shellescape} 2>&1`
        raise RubyFigmaBridge::DiffError, "vipsheader 失败: #{out}" unless $?.success?
        m = /(\d+)x(\d+)/.match(out)
        b = /(\d+)\s+band/.match(out)
        raise RubyFigmaBridge::DiffError, "无法解析尺寸: #{out}" unless m && b
        { width: m[1].to_i, height: m[2].to_i, bands: b[1].to_i }
      end

      def dims(path)
        self.class.dims(path)
      end

      # 归一化为 3 波段，避免 alpha/灰度导致 subtract 报错。
      # 注意：flatten 只能用于带 alpha 的图（无 alpha 输入会被 vips 损坏，见基线报告）。
      def self.normalize_rgb(src, dst)
        d = dims(src)
        case d[:bands]
        when 1
          sh("colourspace", src, dst, "srgb") # 灰度 → 3 波段
        when 3
          FileUtils.cp(src, dst)
        else # 4 波段（带 alpha）→ flatten 合成到黑色背景
          sh("flatten", src, dst)
        end
        dst
      end

      def normalize_rgb(src, dst)
        self.class.normalize_rgb(src, dst)
      end

      REDUCTION_MIN_SIDE = 64

      # 旧 libvips 对 tiny image 的 avg/max/hist_find 等 reduction 会抛「dest too small」。
      # 先向右下补 0 到至少 64×64；调用方按原面积还原 mean，max／255 计数不受补零影响。
      def self.pad_for_reduction(image)
        d = dims(image)
        width = [d[:width], REDUCTION_MIN_SIDE].max
        height = [d[:height], REDUCTION_MIN_SIDE].max
        area = d[:width] * d[:height]
        return [image, area] if width == d[:width] && height == d[:height]

        padded = "#{image}.reduction.v"
        sh("embed", image, padded, "0", "0", width.to_s, height.to_s)
        [padded, width * height]
      end

      # 大图保留原 avg/max，确保 baseline 不变；补边后的 tiny image 读 stats 的完整精度 sum。
      # 返回 [reduction 使用的图, mean, max]，mean 始终按原始像素数计算。
      def self.reduction_mean_and_max(image, sample_count)
        analysis, = pad_for_reduction(image)
        return [analysis, sh("avg", image).to_f, sh("max", image).to_f] if analysis == image

        csv = "#{analysis}.stats.csv"
        sh("stats", analysis, csv)
        row = File.readlines(csv).map(&:strip).reject(&:empty?).first.to_s.split(/\s+/)
        raise RubyFigmaBridge::DiffError, "vips stats 输出不完整: #{csv}" if row.length < 3
        sum = Float(row[2])
        max = Float(row[1])
        mean = sum / sample_count
        unless sum.finite? && max.finite? && mean.finite? && sum >= 0 && max >= 0
          raise RubyFigmaBridge::DiffError, "非法 vips stats 数值: #{row.inspect}"
        end
        [analysis, mean, max]
      rescue ArgumentError, TypeError => e
        raise RubyFigmaBridge::DiffError, "无法解析 vips stats: #{e.message}"
      end

      # relational_const 的单波段掩码只有 0/255，直方图第 255 bin 就是 mismatch 像素数。
      def self.mask_mismatch_pixels(mask)
        analysis, = pad_for_reduction(mask)
        hist = "#{analysis}.hist.v"
        sh("hist_find", analysis, hist)
        raw = sh("getpoint", hist, "255", "0").strip
        count = Float(raw)
        unless count.finite? && count >= 0 && count == count.round
          raise RubyFigmaBridge::DiffError, "非法 vips mask 像素数: #{raw.inspect}"
        end
        count.to_i
      rescue ArgumentError, TypeError => e
        raise RubyFigmaBridge::DiffError, "无法解析 vips mask 直方图: #{e.message}"
      end

      # v0.14.0 regions/crops 参数仅为签名对齐透传：vips CLI 拿不到像素级掩码，
      # regions 恒为 nil（调用方按 nil 走 DiffAttribution 整体兜底），crops 忽略。
      def compare(design:, render:, out: "diff.png", threshold: 8, max_pixels: nil,
                  metric: "bandmean", include_aa: false, diff_style: "heatmap", diff_mask: false,
                  regions: true, crops: nil)
        # vips 驱动保持基线原样：感知度量/标注图仅 chunky_png 支持，显式报错不静默降级
        if metric.to_s == "perceptual" || diff_style.to_s == "annotated" || diff_mask
          raise RubyFigmaBridge::DiffError,
                "metric=perceptual / diff_style=annotated / diff_mask 仅 chunky_png 驱动支持，请改用 --driver=chunky_png"
        end
        dd = self.class.dims(design)
        rd = self.class.dims(render)
        Dir.mktmpdir do |tmp|
          d3 = File.join(tmp, "d3.png")
          r3 = File.join(tmp, "r3.png")
          normalize_rgb(design, d3)
          normalize_rgb(render, r3)

          # 渲染图缩放到设计图宽度，再对齐到完全一致的画布。
          # 边界安全：先 crop 到 min(源, 设计) 尺寸（源图绝不大于画布），再 embed 补齐——
          # 这样 embed 的目标画布永远 >= 源图，不会出现「embed 目标小于源图」的报错/裁切歧义。
          r_same = File.join(tmp, "r_same.png")
          needed = rd[:width] != dd[:width] || rd[:height] != dd[:height]
          if needed
            scale = dd[:width].to_f / rd[:width]
            self.class.sh("resize", r3, r_same, scale.to_s, "--kernel", "lanczos3")
            rsd = self.class.dims(r_same)
            crop_w = [rsd[:width], dd[:width]].min
            crop_h = [rsd[:height], dd[:height]].min
            if rsd[:width] != crop_w || rsd[:height] != crop_h
              cropped = File.join(tmp, "r_crop.png")
              self.class.sh("crop", r_same, cropped, "0", "0", crop_w.to_s, crop_h.to_s)
              r_same = cropped
              rsd = self.class.dims(r_same)
            end
            if rsd[:width] != dd[:width] || rsd[:height] != dd[:height]
              embedded = File.join(tmp, "r_emb.png")
              self.class.sh("embed", r_same, embedded, "0", "0", dd[:width].to_s, dd[:height].to_s)
              r_same = embedded
            end
          else
            FileUtils.cp(r3, r_same)
          end

          # 中间结果用 vips 原生 .v 格式：PNG 只存 uchar，float 中间结果存 png 会被裁回导致 diff 失真
          diff = File.join(tmp, "diff.v")
          abs = File.join(tmp, "abs.v")
          gray = File.join(tmp, "gray.v")
          mask = File.join(tmp, "mask.v")
          # 先 cast 成 float，否则整数格式的 subtract 会裁剪到区间（黑减白=0）
          d16 = File.join(tmp, "d16.v")
          r16 = File.join(tmp, "r16.v")
          self.class.sh("cast", d3, d16, "float")
          self.class.sh("cast", r_same, r16, "float")
          self.class.sh("subtract", d16, r16, diff)
          self.class.sh("abs", diff, abs)
          self.class.sh("bandmean", abs, gray) # 多波段 → 单波段灰度
          sample_count = dd[:width] * dd[:height] # 有效样本数（设计画布像素数），便于跨轮次对比
          raise RubyFigmaBridge::DiffError, "图像没有有效像素" unless sample_count.positive?
          analysis, mean, max = self.class.reduction_mean_and_max(gray, sample_count)
          # threshold 非负，补零不会产生新的 mismatch；热力图仍使用未补边的 gray。
          self.class.sh("relational_const", analysis, mask, "more", threshold.to_s)
          mismatch_pixels = self.class.mask_mismatch_pixels(mask)
          mismatch_pct = mismatch_pixels.to_f / sample_count * 100.0

          # 热力图也在 reduction 安全画布上生成，最后 crop 回原尺寸，避免 tiny linear/colourspace Bug。
          vis = File.join(tmp, "vis.v")
          a = 255.0 / [threshold, 1].max
          self.class.sh("linear", analysis, vis, a.to_s, "0")
          vis3 = File.join(tmp, "vis3.png")
          self.class.sh("colourspace", vis, vis3, "srgb")
          if analysis != gray
            cropped_vis = File.join(tmp, "vis3_cropped.png")
            self.class.sh("crop", vis3, cropped_vis, "0", "0", dd[:width].to_s, dd[:height].to_s)
            vis3 = cropped_vis
          end
          FileUtils.cp(vis3, out) if out

          Result.new(
            mismatch_pct: mismatch_pct.round(3),
            mismatch_pixels: mismatch_pixels,
            mean: mean.round(3),
            max: max.round(1),
            threshold: threshold,
            design_size: { width: dd[:width], height: dd[:height] },
            render_size: { width: rd[:width], height: rd[:height] },
            effective_samples: sample_count,
            diff_image: out,
            driver: "vips",
            fallback_used: false,
            metric: "bandmean",
            aa_pixels_ignored: 0,
            diff_style: "heatmap",
            regions: nil, # vips CLI 无像素级掩码，区域化感知恒为 nil
            resize: {
              needed: needed,
              method: needed ? "vips_lanczos3" : nil,
              render_original: { width: rd[:width], height: rd[:height] },
              design: { width: dd[:width], height: dd[:height] }
            }
          )
        end
      end
    end
  end
end
