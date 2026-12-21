# spec/perceptual_diff_spec.rb — chunky_png 感知度量（pixelmatch 语义）：
# YIQ 色差与 threshold 值域、抗锯齿检测忽略、annotated/diff_mask 输出、vips 拒绝、门面校验。
# fixture 全部用 chunky_png 程序化生成，不依赖网络与既有基线图。
require "spec_helper"
require "tmpdir"

RSpec.describe "chunky_png perceptual metric (pixelmatch 语义)" do
  before(:all) do
    begin
      require "chunky_png"
    rescue LoadError
      skip "chunky_png gem 未安装"
    end
    @drv = RubyFigmaBridge::ImageDiff::ChunkyPngDriver.new
  end

  around { |ex| Dir.mktmpdir { |tmp| @tmp = tmp; ex.run } }

  # 生成纯色/逐像素图。blocks: ->(x, y) { [r, g, b] }
  def make(name, w, h, &blk)
    img = ChunkyPNG::Image.new(w, h)
    h.times { |y| w.times { |x| r, g, b = blk.call(x, y); img[x, y] = ChunkyPNG::Color.rgba(r, g, b, 255) } }
    path = File.join(@tmp, name)
    img.save(path)
    path
  end

  def solid(name, w, h, rgb)
    make(name, w, h) { rgb }
  end

  # 横向强度斜坡 0/128/255；render 仅 (1,4) 从 128 → 200（典型抗锯齿边缘像素）
  def ramp_pair
    img_a = ChunkyPNG::Image.new(8, 8)
    img_b = ChunkyPNG::Image.new(8, 8)
    8.times do |y|
      8.times do |x|
        v = x.zero? ? 0 : (x == 1 ? 128 : 255)
        img_a[x, y] = ChunkyPNG::Color.rgba(v, v, v, 255)
        v2 = (x == 1 && y == 4) ? 200 : v
        img_b[x, y] = ChunkyPNG::Color.rgba(v2, v2, v2, 255)
      end
    end
    pa = File.join(@tmp, "ramp_a.png"); img_a.save(pa)
    pb = File.join(@tmp, "ramp_b.png"); img_b.save(pb)
    [pa, pb]
  end

  describe "YIQ 感知色差与 threshold 值域" do
    it "相同图 0 不一致，metric/threshold/diff_style 如实报告（默认 0.1）" do
      a = solid("a.png", 8, 8, [10, 200, 30])
      r = @drv.compare(design: a, render: a, out: File.join(@tmp, "d.png"), threshold: 0.1, metric: "perceptual")
      expect(r.mismatch_pixels).to eq(0)
      expect(r.mismatch_pct).to eq(0.0)
      expect(r.aa_pixels_ignored).to eq(0)
      expect(r.metric).to eq("perceptual")
      expect(r.threshold).to eq(0.1)
      expect(r.diff_style).to eq("heatmap")
    end

    it "黑 vs 白全部不一致（delta 32859 > maxDelta 352.15）" do
      blk = solid("blk.png", 8, 8, [0, 0, 0])
      wht = solid("wht.png", 8, 8, [255, 255, 255])
      r = @drv.compare(design: blk, render: wht, out: nil, threshold: 0.1, metric: "perceptual")
      expect(r.mismatch_pixels).to eq(64)
      expect(r.mismatch_pct).to eq(100.0)
    end

    it "灰色差 40：threshold=0.1 计入，threshold=0.5（maxDelta=8803）不计入" do
      g1 = solid("g1.png", 6, 6, [100, 100, 100])
      g2 = solid("g2.png", 6, 6, [140, 140, 140])
      lo = @drv.compare(design: g1, render: g2, out: nil, threshold: 0.1, metric: "perceptual")
      hi = @drv.compare(design: g1, render: g2, out: nil, threshold: 0.5, metric: "perceptual")
      expect(lo.mismatch_pixels).to eq(36)
      expect(hi.mismatch_pixels).to eq(0)
    end

    it "红色差 45：bandmean(8) 计入而 perceptual(0.1) 不计入（度量语义差异）" do
      c1 = solid("c1.png", 4, 4, [255, 100, 100])
      c2 = solid("c2.png", 4, 4, [210, 100, 100])
      bm = @drv.compare(design: c1, render: c2, out: nil, threshold: 8)
      pm = @drv.compare(design: c1, render: c2, out: nil, threshold: 0.1, metric: "perceptual")
      expect(bm.mismatch_pixels).to eq(16)
      expect(bm.metric).to eq("bandmean")
      expect(pm.mismatch_pixels).to eq(0)
    end

    it "mean/max 仍为 bandmean 口径，与 vips 基线统计可比" do
      blk = solid("blk.png", 8, 8, [0, 0, 0])
      wht = solid("wht.png", 8, 8, [255, 255, 255])
      r = @drv.compare(design: blk, render: wht, out: nil, threshold: 0.1, metric: "perceptual")
      expect(r.mean).to eq(255.0)
      expect(r.max).to eq(255.0)
    end
  end

  describe "抗锯齿检测（默认忽略）" do
    it "斜坡上的 AA 像素被忽略：mismatch=0、aa_pixels_ignored=1" do
      a, b = ramp_pair
      r = @drv.compare(design: a, render: b, out: nil, threshold: 0.1, metric: "perceptual")
      expect(r.mismatch_pixels).to eq(0)
      expect(r.aa_pixels_ignored).to eq(1)
    end

    it "include_aa=true 时计入 AA 像素" do
      a, b = ramp_pair
      r = @drv.compare(design: a, render: b, out: nil, threshold: 0.1, metric: "perceptual", include_aa: true)
      expect(r.mismatch_pixels).to eq(1)
      expect(r.aa_pixels_ignored).to eq(0)
    end
  end

  describe "annotated 输出（pixelmatch 风格）" do
    it "设计更亮（dark-on-light）用备选色黄，设计更暗用红" do
      blk = solid("blk.png", 4, 4, [0, 0, 0])
      wht = solid("wht.png", 4, 4, [255, 255, 255])
      out = File.join(@tmp, "ann1.png")
      @drv.compare(design: blk, render: wht, out: out, threshold: 0.1, metric: "perceptual", diff_style: "annotated")
      img = ChunkyPNG::Image.from_file(out)
      expect(img[1, 1]).to eq(0xFF0000FF) # 红色差异
      out2 = File.join(@tmp, "ann2.png")
      @drv.compare(design: wht, render: blk, out: out2, threshold: 0.1, metric: "perceptual", diff_style: "annotated")
      img2 = ChunkyPNG::Image.from_file(out2)
      expect(img2[1, 1]).to eq(0xFFFF00FF) # 黄色 dark-on-light
    end

    it "未变像素按 alpha=0.1 淡显为灰底，AA 像素黄色" do
      # 左半两图同为黑（未变），右半设计白/渲染黑（差异→黄），叠加斜坡 AA 场景单独测
      a, b = ramp_pair
      out = File.join(@tmp, "ann3.png")
      @drv.compare(design: a, render: b, out: out, threshold: 0.1, metric: "perceptual", diff_style: "annotated")
      img = ChunkyPNG::Image.from_file(out)
      expect(img[1, 4]).to eq(0xFFFF00FF) # AA 像素黄色
      # 未变的白像素淡显：lum=255 → 255；未变的黑像素（x=0）：255-25.5=229.5→229/230
      expect(ChunkyPNG::Color.r(img[0, 0])).to be_between(229, 230)
      expect(img[3, 3]).to eq(0xFFFFFFFF)
    end

    it "diff_mask=true 时背景透明只画差异" do
      blk = solid("blk.png", 8, 8, [0, 0, 0])
      # 右半改成白 → 仅右半是差异
      mixed = make("mixed.png", 8, 8) { |x, _y| x >= 4 ? [255, 255, 255] : [0, 0, 0] }
      out = File.join(@tmp, "mask.png")
      r = @drv.compare(design: blk, render: mixed, out: out, threshold: 0.1, metric: "perceptual",
                       diff_style: "annotated", diff_mask: true)
      img = ChunkyPNG::Image.from_file(out)
      expect(r.mismatch_pixels).to eq(32)
      expect(img[0, 0]).to eq(0x00000000)   # 未变 → 透明
      expect(img[5, 5]).to eq(0xFF0000FF)   # 黑 vs 白（渲染更亮）→ 红
    end

    it "heatmap 样式在 perceptual 下仍输出灰度图（差异处更亮）" do
      blk = solid("blk.png", 8, 8, [0, 0, 0])
      wht = solid("wht.png", 8, 8, [255, 255, 255])
      out = File.join(@tmp, "heat.png")
      @drv.compare(design: blk, render: wht, out: out, threshold: 0.1, metric: "perceptual")
      img = ChunkyPNG::Image.from_file(out)
      expect(ChunkyPNG::Color.r(img[3, 3])).to be > 200
      expect(ChunkyPNG::Color.r(img[3, 3])).to eq(ChunkyPNG::Color.g(img[3, 3]))
    end
  end

  describe "vips 驱动拒绝感知选项（bandmean 基线不变）" do
    let(:vips) { RubyFigmaBridge::ImageDiff::VipsDriver.new }
    let(:a) { solid("a.png", 4, 4, [1, 2, 3]) }

    it "metric=perceptual raise DiffError 提示 chunky_png" do
      expect { vips.compare(design: a, render: a, out: nil, threshold: 0.1, metric: "perceptual") }
        .to raise_error(RubyFigmaBridge::DiffError, /chunky_png/)
    end

    it "diff_style=annotated raise DiffError" do
      expect { vips.compare(design: a, render: a, out: nil, threshold: 8, diff_style: "annotated") }
        .to raise_error(RubyFigmaBridge::DiffError, /chunky_png/)
    end
  end

  describe "门面校验与兼容" do
    let(:a) { solid("a.png", 4, 4, [1, 2, 3]) }

    it "非法 metric / diff_style / 越界 threshold 报 DiffError" do
      expect { RubyFigmaBridge::PixelDiff.compare(design: a, render: a, driver: "chunky_png", metric: "bogus") }
        .to raise_error(RubyFigmaBridge::DiffError, /未知的 metric/)
      expect { RubyFigmaBridge::PixelDiff.compare(design: a, render: a, driver: "chunky_png", diff_style: "bogus") }
        .to raise_error(RubyFigmaBridge::DiffError, /未知的 diff_style/)
      expect { RubyFigmaBridge::PixelDiff.compare(design: a, render: a, driver: "chunky_png", threshold: 1.5, metric: "perceptual") }
        .to raise_error(RubyFigmaBridge::DiffError, /0-1/)
      expect { RubyFigmaBridge::PixelDiff.compare(design: a, render: a, driver: "chunky_png", metric: "bandmean", diff_style: "annotated") }
        .to raise_error(RubyFigmaBridge::DiffError, /仅支持 metric=perceptual/)
      expect { RubyFigmaBridge::PixelDiff.compare(design: a, render: a, driver: "chunky_png", diff_mask: true) }
        .to raise_error(RubyFigmaBridge::DiffError, /diff_mask/)
    end

    it "不带新参数时旧字段与语义不变（bandmean 默认 threshold=8）" do
      h = RubyFigmaBridge::PixelDiff.compare(design: a, render: a, out: File.join(@tmp, "f.png"), driver: "chunky_png")
      expect(h[:threshold]).to eq(8)
      expect(h[:metric]).to eq("bandmean")
      expect(h[:aa_pixels_ignored]).to eq(0)
      expect(h[:diff_style]).to eq("heatmap")
      %i[mismatch_pct mismatch_pixels mean max sample_count design_size render_size
         resized diff_image driver fallback_used effective_samples resize].each do |k|
        expect(h).to have_key(k)
      end
    end
  end
end
