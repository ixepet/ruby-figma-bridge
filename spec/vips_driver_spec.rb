# spec/vips_driver_spec.rb — vips 驱动重构后与 Stage 0 基线逐值一致（行为冻结验证）
require "spec_helper"
require "json"
require "tmpdir"
require "chunky_png"

RSpec.describe RubyFigmaBridge::ImageDiff::VipsDriver do
  FIX = File.expand_path("fixtures/images", __dir__)
  BASELINE = File.expand_path("fixtures/image_diff_baseline.json", __dir__)

  before(:all) do
    skip "系统没有 vips CLI（libvips）" unless RubyFigmaBridge::PixelDiff.vips_available?
    skip "缺少 fixture" unless File.exist?(File.join(FIX, "rgb_a.png"))
    @baseline = JSON.parse(File.read(BASELINE))
    @drv = described_class.new
  end

  it "基线复现：同尺寸逐值相等；尺寸不一致按容差（lanczos 实现随 libvips 版本有浮点差异）" do
    Dir.mktmpdir do |tmp|
      @baseline["runs"].each do |name, run|
        bl = run["result"]
        r = @drv.compare(design: File.join(FIX, run["design"]), render: File.join(FIX, run["render"]),
                         out: File.join(tmp, "#{name}.png"), threshold: run["threshold"])
        if name == "size_mismatch"
          expect((r.mismatch_pct - bl["mismatch_pct"]).abs).to be <= 0.5, "#{name} mismatch"
          expect((r.mean - bl["mean"]).abs).to be <= 0.5, "#{name} mean"
          expect((r.max - bl["max"]).abs).to be <= 1.0, "#{name} max"
        else
          expect(r.mismatch_pct).to eq(bl["mismatch_pct"]), "#{name} mismatch"
          expect(r.mean).to eq(bl["mean"]), "#{name} mean"
          expect(r.max).to eq(bl["max"]), "#{name} max"
        end
        expect(r.effective_samples).to eq(bl["sample_count"]), "#{name} samples"
        expect(r.driver).to eq("vips")
      end
    end
  end

  it "尺寸对齐记录 vips_lanczos3" do
    Dir.mktmpdir do |tmp|
      r = @drv.compare(design: File.join(FIX, "design_big.png"), render: File.join(FIX, "render_small.png"),
                       out: File.join(tmp, "s.png"), threshold: 8)
      expect(r.resize[:needed]).to be(true)
      expect(r.resize[:method]).to eq("vips_lanczos3")
    end
  end

  it "门面旧签名返回旧字段 + 新字段" do
    Dir.mktmpdir do |tmp|
      h = RubyFigmaBridge::PixelDiff.compare(design: File.join(FIX, "rgb_a.png"),
                                             render: File.join(FIX, "rgb_b.png"),
                                             out: File.join(tmp, "f.png"), threshold: 8)
      %i[mismatch_pct mismatch_pixels mean max threshold sample_count design_size render_size
         resized diff_image driver fallback_used effective_samples resize].each do |k|
        expect(h).to have_key(k), "缺少字段 #{k}"
      end
      expect(h[:driver]).to eq("vips")
      expect(h[:fallback_used]).to be(false)
      expect(h[:sample_count]).to eq(h[:effective_samples])
      expect(h[:resized]).to eq(h[:resize][:needed])
    end
  end

  it "preserves statistics for a one-pixel image" do
    Dir.mktmpdir do |tmp|
      design = File.join(tmp, "design.png")
      render = File.join(tmp, "render.png")
      ChunkyPNG::Image.new(1, 1, ChunkyPNG::Color::WHITE).save(design)
      ChunkyPNG::Image.new(1, 1, ChunkyPNG::Color::BLACK).save(render)
      out = File.join(tmp, "diff.png")
      result = @drv.compare(design: design, render: render, out: out, threshold: 8)
      expect(result).to have_attributes(mismatch_pixels: 1, mismatch_pct: 100.0, mean: 255.0, max: 255.0, effective_samples: 1)
      expect(described_class.dims(out)).to include(width: 1, height: 1)
    end
  end
end
