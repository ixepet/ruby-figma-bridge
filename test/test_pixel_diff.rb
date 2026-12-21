# test/test_pixel_diff.rb — 用 vips CLI 生成测试图，验证 PixelDiff 的一致性/差异计算。
# 运行: ruby test/test_pixel_diff.rb（需要系统 vips；没有则 skip）
require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../lib/ruby_figma_bridge/pixel_diff"

class TestPixelDiff < Minitest::Test
  def setup
    skip "系统没有 vips CLI（libvips）" unless RubyFigmaBridge::PixelDiff.vips_available?
    @dir = Dir.mktmpdir
    # 纯黑 100x100（1 波段，验证归一化）
    sys("vips", "black", File.join(@dir, "a.png"), "100", "100")
    FileUtils.cp(File.join(@dir, "a.png"), File.join(@dir, "b.png")) # 完全一致
    sys("vips", "invert", File.join(@dir, "a.png"), File.join(@dir, "c.png")) # 全白，逐像素相反
    # 尺寸不同的渲染图 50x100（验证自动缩放对齐：缩放后 100x200 高于设计图，走 crop 分支）
    sys("vips", "black", File.join(@dir, "small.png"), "50", "100")
    # 宽扁渲染图 200x50（缩放后 100x25 低于设计图，走 embed 补齐分支）
    sys("vips", "black", File.join(@dir, "wide.png"), "200", "50")
  end

  def teardown
    FileUtils.remove_entry(@dir) if @dir && File.exist?(@dir)
  end

  def test_identical_images_zero_mismatch
    r = RubyFigmaBridge::PixelDiff.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "b.png"),
                                       out: File.join(@dir, "diff1.png"))
    assert_equal 0.0, r[:mismatch_pct]
    assert File.exist?(r[:diff_image])
  end

  def test_inverted_images_full_mismatch
    r = RubyFigmaBridge::PixelDiff.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "c.png"),
                                       out: File.join(@dir, "diff2.png"), threshold: 8)
    assert r[:mismatch_pct] > 99.0, "反相图应接近 100% 不一致，实际 #{r[:mismatch_pct]}"
    assert r[:max] >= 250.0
  end

  def test_resize_alignment
    r = RubyFigmaBridge::PixelDiff.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "small.png"),
                                       out: File.join(@dir, "diff3.png"))
    assert r[:resized]
    assert_equal 0.0, r[:mismatch_pct] # 缩放后纯黑对纯黑仍一致
  end

  def test_missing_file_raises
    assert_raises(RubyFigmaBridge::DiffError) do
      RubyFigmaBridge::PixelDiff.compare(design: File.join(@dir, "nope.png"), render: File.join(@dir, "b.png"))
    end
  end

  def test_embed_branch_when_render_shorter_than_design
    # wide.png 200x50 → 按设计宽度 100 缩放 → 100x25，低于设计 100x100，需 embed 补齐
    r = RubyFigmaBridge::PixelDiff.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "wide.png"),
                                       out: File.join(@dir, "diff4.png"))
    assert r[:resized]
    assert_equal 0.0, r[:mismatch_pct], "纯黑补齐后仍应与纯黑设计图一致"
  end

  def test_result_includes_threshold_and_sample_count
    r = RubyFigmaBridge::PixelDiff.compare(design: File.join(@dir, "a.png"), render: File.join(@dir, "b.png"),
                                       out: File.join(@dir, "diff5.png"), threshold: 8)
    assert_equal 8, r[:threshold]
    assert_equal 100 * 100, r[:sample_count]
    assert_equal 0, r[:mismatch_pixels]
  end

  private

  def sys(*args)
    ok = system(*args, out: File::NULL, err: File::NULL)
    raise "测试造图失败: #{args.join(' ')}" unless ok
  end
end
