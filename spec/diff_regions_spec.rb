# spec/diff_regions_spec.rb — mismatch 掩码连通域切分：8-邻域聚类、merge_gap 合并碎片、
# min_pixels 噪声过滤、像素数×平均强度排序、top_n 截断、两种掩码编码（布尔/0-255 强度）。
require "spec_helper"

RSpec.describe RubyFigmaBridge::DiffRegions do
  W = 100
  H = 100

  def blank
    Array.new(W * H, 0)
  end

  # 在掩码上画实心矩形（v=强度，默认 255）
  def fill(mask, x0, y0, bw, bh, v = 255)
    y0.upto(y0 + bh - 1) { |y| x0.upto(x0 + bw - 1) { |x| mask[y * W + x] = v } }
    mask
  end

  describe "基本切分" do
    it "单个 30×30 块 → 1 个区域，bbox/pixels/density 精确" do
      r = described_class.extract(fill(blank, 20, 30, 30, 30), W, H)
      expect(r.size).to eq(1)
      expect(r[0][:bbox]).to eq(x: 20, y: 30, w: 30, h: 30)
      expect(r[0][:pixels]).to eq(900)
      expect(r[0][:density]).to eq(1.0)
    end

    it "空掩码 / 全 0 返回 []" do
      expect(described_class.extract(blank, W, H)).to eq([])
      expect(described_class.extract(nil, W, H)).to eq([])
    end

    it "8-邻域：对角相接的两块算一个连通域" do
      mask = blank
      fill(mask, 10, 10, 10, 10)
      fill(mask, 20, 20, 10, 10) # (19,19) 与 (20,20) 对角相接
      r = described_class.extract(mask, W, H)
      expect(r.size).to eq(1)
      expect(r[0][:bbox]).to eq(x: 10, y: 10, w: 20, h: 20)
      expect(r[0][:pixels]).to eq(200)
    end

    it "隔 1 列（间距 1 ≤ merge_gap）的两块合并为一个区域" do
      mask = blank
      fill(mask, 10, 10, 20, 20)
      fill(mask, 31, 10, 20, 20) # x 间距 31-29-1 = 1 ≤ merge_gap(4) → 应合并
      r = described_class.extract(mask, W, H)
      expect(r.size).to eq(1)
      expect(r[0][:pixels]).to eq(800)
    end
  end

  describe "merge_gap 合并碎片" do
    it "bbox 间距 ≤ merge_gap 的碎片合并为一个视觉块" do
      mask = blank
      fill(mask, 10, 10, 30, 10)
      fill(mask, 43, 10, 30, 10) # 间距 43-39-1 = 3 ≤ 4
      r = described_class.extract(mask, W, H)
      expect(r.size).to eq(1)
      expect(r[0][:bbox]).to eq(x: 10, y: 10, w: 63, h: 10)
    end

    it "间距超过 merge_gap 不合并；merge_gap=0 时 3px 间距也不合并" do
      mask = blank
      fill(mask, 10, 10, 10, 10)
      fill(mask, 23, 10, 10, 10) # 间距 2
      expect(described_class.extract(mask, W, H, merge_gap: 4).size).to eq(1)
      expect(described_class.extract(mask, W, H, merge_gap: 0).size).to eq(2)
    end

    it "链式碎片（A-B-C 逐段接近）迭代合并到底" do
      mask = blank
      x = 10
      6.times { fill(mask, x, 40, 4, 4); x += 7 } # 每段间距 2 ≤ 4
      r = described_class.extract(mask, W, H)
      expect(r.size).to eq(1)
      expect(r[0][:pixels]).to eq(96)
    end
  end

  describe "min_pixels 噪声过滤" do
    it "小于 min_pixels 的碎块被丢弃，合并后达标则保留" do
      mask = blank
      fill(mask, 80, 80, 3, 3, 255)  # 9 px 噪声
      fill(mask, 10, 10, 10, 10, 255) # 100 px 有效
      r = described_class.extract(mask, W, H, min_pixels: 24)
      expect(r.size).to eq(1)
      expect(r[0][:pixels]).to eq(100)
      # 关闭过滤后两个都在
      expect(described_class.extract(mask, W, H, min_pixels: 1).size).to eq(2)
    end

    it "碎片单独都 < min_pixels，合并后 ≥ min_pixels 则保留（先合并再过滤）" do
      mask = blank
      fill(mask, 10, 10, 4, 4, 255)  # 16 px
      fill(mask, 15, 10, 4, 4, 255)  # 16 px，间距 0
      r = described_class.extract(mask, W, H, min_pixels: 24)
      expect(r.size).to eq(1)
      expect(r[0][:pixels]).to eq(32)
    end
  end

  describe "排序与 top_n" do
    it "按 像素数 × 平均强度 排序：小但强的块排在大而弱的块前" do
      mask = blank
      fill(mask, 10, 10, 10, 10, 100) # 100px × 0.392 ≈ 39.2
      fill(mask, 50, 50, 12, 12, 255) # 144px × 1.0 = 144
      r = described_class.extract(mask, W, H)
      expect(r.map { |x| x[:pixels] }).to eq([144, 100])
      expect(r[0][:intensity]).to eq(1.0)
      expect(r[1][:intensity]).to eq(0.392)
    end

    it "top_n 截断" do
      mask = blank
      7.times { |i| fill(mask, 5 + i * 13, 5, 5, 5, 255) } # 间距 7 > merge_gap，7 个独立块
      r = described_class.extract(mask, W, H, top_n: 5, min_pixels: 10)
      expect(r.size).to eq(5)
    end

    it "布尔掩码同样可用（true=不一致，强度按 1.0 计）" do
      mask = Array.new(W * H, false)
      y0 = 10
      y0.upto(19) { |y| 10.upto(19) { |x| mask[y * W + x] = true } }
      r = described_class.extract(mask, W, H)
      expect(r.size).to eq(1)
      expect(r[0][:pixels]).to eq(100)
      expect(r[0][:intensity]).to eq(1.0)
    end
  end
end
