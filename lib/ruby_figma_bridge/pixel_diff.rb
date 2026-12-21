# lib/pixel_diff.rb
# 像素级 diff：用系统 vips CLI 比较"设计截图 vs 本地渲染截图"（Codex 官方还原度工作流里用 Playwright
# 做的事，这里换成 vips：resize 对齐 → subtract → abs → 直方图统计不一致像素占比 → 放大输出热力图）。
# 不依赖 ruby-vips gem（其 ffi 需要 Ruby>=3.0），直接调 vips 命令行。

require "shellwords"
require "tmpdir"
require "fileutils"

module RubyFigmaBridge
  class DiffError < StandardError; end

  module PixelDiff
    module_function

    def vips_available?
      system("vips", "--version", out: File::NULL, err: File::NULL) ||
        system("/opt/homebrew/bin/vips", "--version", out: File::NULL, err: File::NULL)
    end

    def vips_bin
      @vips_bin ||= begin
        if system("vips", "--version", out: File::NULL, err: File::NULL)
          "vips"
        elsif system("/opt/homebrew/bin/vips", "--version", out: File::NULL, err: File::NULL)
          "/opt/homebrew/bin/vips"
        else
          raise DiffError, "找不到 vips CLI（需要 libvips，如 /opt/homebrew/bin/vips）"
        end
      end
    end

    def sh(*args)
      cmd = ([vips_bin] + args).shelljoin
      out = `#{cmd} 2>&1`
      raise DiffError, "vips 执行失败: #{cmd}\n#{out}" unless $?.success?
      out
    end

    # 读取图片尺寸/波段数：用 vipsheader 二进制（vips 8.x 的 CLI 没有 header action）
    # 输出形如 "/tmp/t.png: 100x100 uchar, 1 band, b-w, pngload"
    def vipsheader_bin
      @vipsheader_bin ||= begin
        bin = ["vipsheader", "/opt/homebrew/bin/vipsheader"].find do |b|
          system(b, "--version", out: File::NULL, err: File::NULL) ||
            system(b, __FILE__, out: File::NULL, err: File::NULL) # 用任意存在文件探测可执行性
        end
        raise DiffError, "找不到 vipsheader（libvips 不完整）" unless bin
        bin
      end
    end

    def dims(path)
      bin = vipsheader_bin
      out = `#{bin.shellescape} #{path.shellescape} 2>&1`
      raise DiffError, "vipsheader 失败: #{out}" unless $?.success?
      m = /(\d+)x(\d+)/.match(out)
      b = /(\d+)\s+band/.match(out)
      raise DiffError, "无法解析尺寸: #{out}" unless m && b
      { width: m[1].to_i, height: m[2].to_i, bands: b[1].to_i }
    end

    # 归一化为 3 波段，避免 alpha/灰度导致 subtract 报错
    def normalize_rgb(src, dst)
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

    # 比较两张图。design: 设计截图路径; render: 渲染截图路径; out: 热力图输出路径; threshold: 判定差异的灰度阈值(0-255)
    # 返回 { mismatch_pct:, mean:, max:, design_size:, render_size:, diff_image: }
    def compare(design:, render:, out: "diff.png", threshold: 8)
      raise DiffError, "设计图不存在: #{design}" unless File.exist?(design)
      raise DiffError, "渲染图不存在: #{render}" unless File.exist?(render)
      raise DiffError, "需要 vips CLI 才能做像素 diff（libvips）" unless vips_available?

      dd = dims(design)
      rd = dims(render)
      Dir.mktmpdir do |tmp|
        d3 = File.join(tmp, "d3.png")
        r3 = File.join(tmp, "r3.png")
        normalize_rgb(design, d3)
        normalize_rgb(render, r3)

        # 渲染图缩放到设计图宽度，再对齐到完全一致的画布。
        # 边界安全：先 crop 到 min(源, 设计) 尺寸（源图绝不大于画布），再 embed 补齐——
        # 这样 embed 的目标画布永远 >= 源图，不会出现「embed 目标小于源图」的报错/裁切歧义。
        r_same = File.join(tmp, "r_same.png")
        if rd[:width] != dd[:width] || rd[:height] != dd[:height]
          scale = dd[:width].to_f / rd[:width]
          sh("resize", r3, r_same, scale.to_s, "--kernel", "lanczos3")
          rsd = dims(r_same)
          crop_w = [rsd[:width], dd[:width]].min
          crop_h = [rsd[:height], dd[:height]].min
          if rsd[:width] != crop_w || rsd[:height] != crop_h
            cropped = File.join(tmp, "r_crop.png")
            sh("crop", r_same, cropped, "0", "0", crop_w.to_s, crop_h.to_s)
            r_same = cropped
            rsd = dims(r_same)
          end
          if rsd[:width] != dd[:width] || rsd[:height] != dd[:height]
            embedded = File.join(tmp, "r_emb.png")
            sh("embed", r_same, embedded, "0", "0", dd[:width].to_s, dd[:height].to_s)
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
        sh("cast", d3, d16, "float")
        sh("cast", r_same, r16, "float")
        sh("subtract", d16, r16, diff)
        sh("abs", diff, abs)
        sh("bandmean", abs, gray) # 多波段 → 单波段灰度
        mean = sh("avg", gray).to_f
        max = sh("max", gray).to_f
        # 差异掩码：灰度差 > threshold 的像素置 255，avg/255*100 即不一致像素占比
        sh("relational_const", gray, mask, "more", threshold.to_s)
        mask_mean = sh("avg", mask).to_f
        mismatch_pct = mask_mean / 255.0 * 100.0
        sample_count = dd[:width] * dd[:height] # 有效样本数（设计画布像素数），便于跨轮次对比

        # 热力图：把灰度差放大，差异越大越亮
        vis = File.join(tmp, "vis.v")
        a = 255.0 / [threshold, 1].max
        sh("linear", gray, vis, a.to_s, "0")
        vis3 = File.join(tmp, "vis3.png")
        sh("colourspace", vis, vis3, "srgb")
        FileUtils.cp(vis3, out) if out

        {
          mismatch_pct: mismatch_pct.round(3),
          mismatch_pixels: (mismatch_pct / 100.0 * sample_count).round,
          mean: mean.round(3),
          max: max.round(1),
          threshold: threshold,
          sample_count: sample_count,
          design_size: { width: dd[:width], height: dd[:height] },
          render_size: { width: rd[:width], height: rd[:height] },
          resized: rd[:width] != dd[:width] || rd[:height] != dd[:height],
          diff_image: out
        }
      end
    end
  end
end
