# spec/pixel_diff_spec.rb — vips 像素 diff（从 test/test_pixel_diff.rb 迁移）
# 无 vips 时自动 skip
require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RubyFigmaBridge::PixelDiff do
  before(:all) do
    skip "系统没有 vips CLI（libvips）" unless RubyFigmaBridge::PixelDiff.vips_available?
    @dir = Dir.mktmpdir
    sys("vips", "black", File.join(@dir, "a.png"), "100", "100")
    FileUtils.cp(File.join(@dir, "a.png"), File.join(@dir, "b.png"))
    sys("vips", "invert", File.join(@dir, "a.png"), File.join(@dir, "c.png"))
    sys("vips", "black", File.join(@dir, "small.png"), "50", "100")
    sys("vips", "black", File.join(@dir, "wide.png"), "200", "50")
  end

  after(:all) do
    FileUtils.remove_entry(@dir) if @dir && File.exist?(@dir)
  end

  def sys(*args)
    ok = system(*args, out: File::NULL, err: File::NULL)
    raise "测试造图失败: #{args.join(' ')}" unless ok
  end

  describe ".compare" do
    it "returns zero mismatch for identical images" do
      r = described_class.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "b.png"),
                                   out: File.join(@dir, "diff1.png"))
      expect(r[:mismatch_pct]).to eq(0.0)
      expect(File.exist?(r[:diff_image])).to be_truthy
    end

    it "returns near-100% mismatch for inverted images" do
      r = described_class.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "c.png"),
                                   out: File.join(@dir, "diff2.png"), threshold: 8)
      expect(r[:mismatch_pct]).to be > 99.0
      expect(r[:max]).to be >= 250.0
    end

    it "aligns different-sized render via resize" do
      r = described_class.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "small.png"),
                                   out: File.join(@dir, "diff3.png"))
      expect(r[:resized]).to be_truthy
      expect(r[:mismatch_pct]).to eq(0.0)
    end

    it "handles embed branch when render is shorter than design" do
      r = described_class.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "wide.png"),
                                   out: File.join(@dir, "diff4.png"))
      expect(r[:resized]).to be_truthy
      expect(r[:mismatch_pct]).to eq(0.0)
    end

    it "raises DiffError for missing file" do
      expect {
        described_class.compare(design: File.join(@dir, "nope.png"), render: File.join(@dir, "b.png"))
      }.to raise_error(RubyFigmaBridge::DiffError)
    end

    it "includes threshold and sample count in result" do
      r = described_class.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "b.png"),
                                   out: File.join(@dir, "diff5.png"), threshold: 8)
      expect(r[:threshold]).to eq(8)
      expect(r[:sample_count]).to eq(100 * 100)
      expect(r[:mismatch_pixels]).to eq(0)
    end
  end

  describe ".vips_available?" do
    it "returns boolean" do
      expect([true, false]).to include(described_class.vips_available?)
    end
  end
end
