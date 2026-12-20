# test/test_pixel_diff.rb — 用 vips CLI 生成测试图，验证 PixelDiff 的一致性/差异计算。
# 运行: ruby test/test_pixel_diff.rb（需要系统 vips；没有则 skip）
require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../lib/pixel_diff"

class TestPixelDiff < Minitest::Test
  def setup
    skip "系统没有 vips CLI（libvips）" unless FigmaBridge::PixelDiff.vips_available?
    @dir = Dir.mktmpdir
    # 纯黑 100x100（1 波段，验证归一化）
    sys("vips", "black", File.join(@dir, "a.png"), "100", "100")
    FileUtils.cp(File.join(@dir, "a.png"), File.join(@dir, "b.png")) # 完全一致
    sys("vips", "invert", File.join(@dir, "a.png"), File.join(@dir, "c.png")) # 全白，逐像素相反
    # 尺寸不同的渲染图 50x100（验证自动缩放对齐）
    sys("vips", "black", File.join(@dir, "small.png"), "50", "100")
  end

  def teardown
    FileUtils.remove_entry(@dir) if @dir && File.exist?(@dir)
  end

  def test_identical_images_zero_mismatch
    r = FigmaBridge::PixelDiff.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "b.png"),
                                       out: File.join(@dir, "diff1.png"))
    assert_equal 0.0, r[:mismatch_pct]
    assert File.exist?(r[:diff_image])
  end

  def test_inverted_images_full_mismatch
    r = FigmaBridge::PixelDiff.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "c.png"),
                                       out: File.join(@dir, "diff2.png"), threshold: 8)
    assert r[:mismatch_pct] > 99.0, "反相图应接近 100% 不一致，实际 #{r[:mismatch_pct]}"
    assert r[:max] >= 250.0
  end

  def test_resize_alignment
    r = FigmaBridge::PixelDiff.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "small.png"),
                                       out: File.join(@dir, "diff3.png"))
    assert r[:resized]
    assert_equal 0.0, r[:mismatch_pct] # 缩放后纯黑对纯黑仍一致
  end

  def test_missing_file_raises
    assert_raises(FigmaBridge::DiffError) do
      FigmaBridge::PixelDiff.compare(design: File.join(@dir, "nope.png"), render: File.join(@dir, "b.png"))
    end
  end

  private

  def sys(*args)
    ok = system(*args, out: File::NULL, err: File::NULL)
    raise "测试造图失败: #{args.join(' ')}" unless ok
  end
end
