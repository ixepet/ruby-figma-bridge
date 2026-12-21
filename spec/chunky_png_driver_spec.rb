# spec/chunky_png_driver_spec.rb — 纯 Ruby 驱动：归一化真值对齐、阈值严格大于、
# 尺寸对齐、大图护栏、热力图输出、与 vips 基线的一致性（容差 §7）。
require "spec_helper"
require "json"
require "tmpdir"

RSpec.describe RubyFigmaBridge::ImageDiff::ChunkyPngDriver do
  FIX = File.expand_path("fixtures/images", __dir__)
  BASELINE = File.expand_path("fixtures/image_diff_baseline.json", __dir__)

  before(:all) do
    begin
      require "chunky_png"
    rescue LoadError
      skip "chunky_png gem 未安装"
    end
    skip "缺少 fixture" unless File.exist?(File.join(FIX, "rgb_a.png"))
    @baseline = JSON.parse(File.read(BASELINE))
    @drv = described_class.new
  end

  def compare(design, render, out, threshold: 8, max_pixels: nil)
    @drv.compare(design: File.join(FIX, design), render: File.join(FIX, render),
                 out: out, threshold: threshold, max_pixels: max_pixels)
  end

  around { |ex| Dir.mktmpdir { |tmp| @tmp = tmp; ex.run } }

  describe "同尺寸指标（对齐 Stage 0 基线）" do
    it "rgb 相同图为 0" do
      r = compare("rgb_a.png", "rgb_a.png", File.join(@tmp, "d.png"))
      expect(r.mismatch_pct).to eq(0.0)
      expect(r.driver).to eq("chunky_png")
    end

    it "rgb 差异图与 vips 基线在容差内，且 bandmean=8.0 边界像素不计入（严格大于）" do
      bl = @baseline["runs"]["rgb_diff"]["result"]
      r = compare("rgb_a.png", "rgb_b.png", File.join(@tmp, "d.png"))
      expect((r.mismatch_pct - bl["mismatch_pct"]).abs).to be <= 0.1
      expect((r.mean - bl["mean"]).abs).to be <= 0.1
      expect((r.max - bl["max"]).abs).to be <= 1.0
      expect(r.mismatch_pixels).to eq(400) # 仅 20×20 色块，边界像素不算
    end

    it "灰度归一化为 R=G=B 精确复制（无 gamma）" do
      bl = @baseline["runs"]["gray_diff"]["result"]
      r = compare("gray_a.png", "gray_b.png", File.join(@tmp, "d.png"))
      expect((r.mismatch_pct - bl["mismatch_pct"]).abs).to be <= 0.1
      expect((r.max - bl["max"]).abs).to be <= 1.0
    end

    it "RGBA 黑底 flatten 与基线一致" do
      bl = @baseline["runs"]["rgba_alpha"]["result"]
      r = compare("rgba_a.png", "rgba_b.png", File.join(@tmp, "d.png"))
      expect((r.mismatch_pct - bl["mismatch_pct"]).abs).to be <= 0.1
      expect((r.mean - bl["mean"]).abs).to be <= 0.1
    end
  end

  describe "尺寸不一致" do
    it "bilinear 对齐并记录 resize 字段" do
      r = compare("design_big.png", "render_small.png", File.join(@tmp, "d.png"))
      expect(r.resize[:needed]).to be(true)
      expect(r.resize[:method]).to eq("chunky_bilinear")
      expect(r.resize[:render_original]).to eq(width: 750, height: 1334)
      expect(r.effective_samples).to eq(1280 * 800)
    end
  end

  describe "大图护栏 max_pixels" do
    it "超过护栏报 DiffError 并给出安装提示" do
      expect { compare("design_big.png", "design_big.png", File.join(@tmp, "d.png"), max_pixels: 1000) }
        .to raise_error(RubyFigmaBridge::DiffError, /max_pixels/)
    end

    it "显式提高 max_pixels 可跑通" do
      r = compare("rgb_a.png", "rgb_b.png", File.join(@tmp, "d.png"), max_pixels: 20000)
      expect(r.mismatch_pct).to be > 0
    end
  end

  describe "热力图" do
    it "输出可打开的 PNG" do
      out = File.join(@tmp, "heat.png")
      compare("rgb_a.png", "rgb_b.png", out)
      expect(File.exist?(out)).to be(true)
      img = ChunkyPNG::Image.from_file(out)
      expect([img.width, img.height]).to eq([100, 100])
      # 色块区域应比背景亮（差异方向一致）
      expect(ChunkyPNG::Color.r(img[50, 50])).to be > ChunkyPNG::Color.r(img[0, 0])
    end
  end

  describe "与 vips 的一致性（有 vips 时）" do
    it "同尺寸 fixture 指标在容差内" do
      skip "系统没有 vips CLI" unless RubyFigmaBridge::PixelDiff.vips_available?
      %w[rgb_diff gray_diff rgba_alpha].each do |name|
        d, r = { "rgb_diff" => %w[rgb_a.png rgb_b.png], "gray_diff" => %w[gray_a.png gray_b.png],
                 "rgba_alpha" => %w[rgba_a.png rgba_b.png] }[name]
        v = RubyFigmaBridge::ImageDiff::VipsDriver.new.compare(
          design: File.join(FIX, d), render: File.join(FIX, r),
          out: File.join(@tmp, "#{name}_v.png"), threshold: 8
        )
        c = compare(d, r, File.join(@tmp, "#{name}_c.png"))
        expect((v.mismatch_pct - c.mismatch_pct).abs).to be <= 0.1, "#{name} mismatch 超容差"
        expect((v.mean - c.mean).abs).to be <= 0.1, "#{name} mean 超容差"
        expect((v.max - c.max).abs).to be <= 1.0, "#{name} max 超容差"
      end
    end
  end
end
