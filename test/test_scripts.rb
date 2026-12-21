# test/test_scripts.rb — 脚本套件的完整性测试：
#   1. 所有 scripts/*.rb 语法正确（ruby -c）
#   2. 所有脚本都带 ARGS 和 CLI 入口守卫
#   3. bin/ruby-figma list 能列出全部命令
# 运行: ruby test/test_scripts.rb
require "minitest/autorun"
require "open3"

class TestScripts < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def scripts
    Dir[File.join(ROOT, "scripts/*.rb")].sort
  end

  def test_all_scripts_syntax_ok
    assert !scripts.empty?, "没有找到任何脚本"
    scripts.each do |f|
      ok = system("ruby", "-c", f, out: File::NULL, err: File::NULL)
      assert ok, "语法错误: #{f}"
    end
  end

  def test_scripts_have_args_and_cli_guard
    scripts.each do |f|
      src = File.read(f)
      assert_match(/ARGS = \{/, src, "#{f} 缺少 ARGS")
      assert_match(/RUBY_FIGMA_BRIDGE_CLI/, src, "#{f} 缺少 CLI 守卫")
    end
  end

  def test_args_not_frozen
    # CLI 入口需要 ARGS.merge!，freeze 会导致 FrozenError
    scripts.each do |f|
      refute_match(/\}\.freeze/, File.read(f), "#{f} 的 ARGS 不应 .freeze")
    end
  end

  def test_bin_lists_all_commands
    # Open3 数组参数不经 shell：Windows（cmd.exe 会把 /dev/null 当路径报错）
    # 与含空格的项目路径都天然安全；stderr 直接丢弃即可
    list, _err, status = Open3.capture3("ruby", File.join(ROOT, "bin/ruby-figma"), "list")
    assert status.success?, "bin/ruby-figma list 执行失败"
    scripts.each do |f|
      assert_includes list, File.basename(f, ".rb"), "bin/ruby-figma list 缺少 #{File.basename(f)}"
    end
  end

  def test_lib_syntax_ok
    files = Dir[File.join(ROOT, "lib/*.rb")] + Dir[File.join(ROOT, "lib/ruby_figma_bridge/*.rb")]
    files.each do |f|
      assert system("ruby", "-c", f, out: File::NULL, err: File::NULL), "语法错误: #{f}"
    end
  end
end
