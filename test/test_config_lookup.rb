# test/test_config_lookup.rb — Config 多级查找测试（Phase 2）
# 运行: ruby test/test_config_lookup.rb
require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../lib/ruby_figma_bridge"

class TestConfigLookup < Minitest::Test
  def setup
    @tmpdir = Dir.mktmpdir
    @original_pwd = Dir.pwd
    @original_env = ENV["RUBY_FIGMA_BRIDGE_CONFIG"]
    @original_home = ENV["HOME"]
    ENV.delete("RUBY_FIGMA_BRIDGE_CONFIG")
    # 隔离真实用户目录：否则机器上存在的 ~/.config/*/mcp.toml 会劫持项目级用例
    ENV["HOME"] = File.join(@tmpdir, "isolated-home")
    FileUtils.mkdir_p(ENV["HOME"])
  end

  def teardown
    Dir.chdir(@original_pwd)
    if @original_env
      ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = @original_env
    else
      ENV.delete("RUBY_FIGMA_BRIDGE_CONFIG")
    end
    ENV["HOME"] = @original_home
    FileUtils.remove_entry(@tmpdir)
  end

  # --- 显式路径 ---

  def test_explicit_path_found
    path = File.join(@tmpdir, "custom.toml")
    File.write(path, "[mcp_servers.figma]\nurl = \"http://test\"\n")
    found, source = RubyFigmaBridge::Config.find(path)
    assert_equal File.expand_path(path), found
    assert_equal :explicit, source
  end

  def test_explicit_path_missing
    found, source = RubyFigmaBridge::Config.find("/nonexistent/path.toml")
    assert_nil found
    assert_equal :explicit_missing, source
  end

  # --- 环境变量 ---

  def test_env_var_found
    path = File.join(@tmpdir, "env.toml")
    File.write(path, "[mcp_servers.figma]\nurl = \"http://env\"\n")
    ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = path
    found, source = RubyFigmaBridge::Config.find(nil)
    assert_equal File.expand_path(path), found
    assert_equal :env, source
  end

  def test_env_var_missing
    ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = "/nonexistent/env.toml"
    found, source = RubyFigmaBridge::Config.find(nil)
    assert_nil found
    assert_equal :env_missing, source
  end

  # --- 项目级 .ruby-figma-bridge/mcp.toml ---

  def test_project_level_config
    Dir.chdir(@tmpdir)
    FileUtils.mkdir_p(File.join(@tmpdir, ".ruby-figma-bridge"))
    File.write(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://project\"\n")
    found, source = RubyFigmaBridge::Config.find(nil)
    # macOS /var → /private/var 符号链接，用 realpath 归一化比较
    assert_equal File.realpath(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml")), File.realpath(found)
    assert_equal :project, source
  end

  def test_project_level_from_subdirectory
    # 从子目录向上查找应找到项目级配置
    Dir.chdir(@tmpdir)
    FileUtils.mkdir_p(File.join(@tmpdir, ".ruby-figma-bridge"))
    FileUtils.mkdir_p(File.join(@tmpdir, "sub", "dir"))
    File.write(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://project\"\n")
    Dir.chdir(File.join(@tmpdir, "sub", "dir"))
    found, source = RubyFigmaBridge::Config.find(nil)
    assert_equal File.realpath(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml")), File.realpath(found)
    assert_equal :project, source
  end

  # --- 旧版项目级 config/mcp.toml ---

  def test_legacy_project_config
    Dir.chdir(@tmpdir)
    FileUtils.mkdir_p(File.join(@tmpdir, "config"))
    File.write(File.join(@tmpdir, "config", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://legacy\"\n")
    found, source = RubyFigmaBridge::Config.find(nil)
    assert_equal File.realpath(File.join(@tmpdir, "config", "mcp.toml")), File.realpath(found)
    assert_equal :legacy_project, source
  end

  # --- 用户级 ~/.config/ruby-figma-bridge/mcp.toml（旧版 figma-bridge 回退）---

  def with_home(home_dir)
    old = ENV["HOME"]
    ENV["HOME"] = home_dir
    yield
  ensure
    old ? ENV["HOME"] = old : ENV.delete("HOME")
  end

  def test_user_config_preferred_over_legacy_user
    home = File.join(@tmpdir, "home")
    work = File.join(@tmpdir, "work")
    FileUtils.mkdir_p(File.join(home, ".config", "ruby-figma-bridge"))
    FileUtils.mkdir_p(File.join(home, ".config", "figma-bridge"))
    FileUtils.mkdir_p(work)
    File.write(File.join(home, ".config", "ruby-figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://new\"\n")
    File.write(File.join(home, ".config", "figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://old\"\n")
    Dir.chdir(work)
    with_home(home) do
      found, source = RubyFigmaBridge::Config.find(nil)
      assert_equal :user, source
      assert_includes found, File.join(".config", "ruby-figma-bridge")
    end
  end

  def test_legacy_user_config_fallback
    home = File.join(@tmpdir, "home2")
    work = File.join(@tmpdir, "work2")
    FileUtils.mkdir_p(File.join(home, ".config", "figma-bridge"))
    FileUtils.mkdir_p(work)
    File.write(File.join(home, ".config", "figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://old\"\n")
    Dir.chdir(work)
    with_home(home) do
      found, source = RubyFigmaBridge::Config.find(nil)
      assert_equal :legacy_user, source
      assert_includes found, File.join(".config", "figma-bridge", "mcp.toml")
    end
  end

  # --- 优先级：project > legacy ---

  def test_project_takes_priority_over_legacy
    Dir.chdir(@tmpdir)
    FileUtils.mkdir_p(File.join(@tmpdir, ".ruby-figma-bridge"))
    FileUtils.mkdir_p(File.join(@tmpdir, "config"))
    File.write(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://project\"\n")
    File.write(File.join(@tmpdir, "config", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://legacy\"\n")
    found, source = RubyFigmaBridge::Config.find(nil)
    assert_equal :project, source
    assert_includes found, ".ruby-figma-bridge"
  end

  # --- 优先级：env > project ---

  def test_env_takes_priority_over_project
    Dir.chdir(@tmpdir)
    FileUtils.mkdir_p(File.join(@tmpdir, ".ruby-figma-bridge"))
    File.write(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://project\"\n")
    env_path = File.join(@tmpdir, "env.toml")
    File.write(env_path, "[mcp_servers.figma]\nurl = \"http://env\"\n")
    ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = env_path
    found, source = RubyFigmaBridge::Config.find(nil)
    assert_equal :env, source
    assert_equal File.expand_path(env_path), found
  end

  # --- 优先级：explicit > env ---

  def test_explicit_takes_priority_over_env
    explicit_path = File.join(@tmpdir, "explicit.toml")
    File.write(explicit_path, "[mcp_servers.figma]\nurl = \"http://explicit\"\n")
    env_path = File.join(@tmpdir, "env.toml")
    File.write(env_path, "[mcp_servers.figma]\nurl = \"http://env\"\n")
    ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = env_path
    found, source = RubyFigmaBridge::Config.find(explicit_path)
    assert_equal :explicit, source
    assert_equal File.expand_path(explicit_path), found
  end

  # --- 加载配置内容 ---

  def test_load_toml
    skip "未安装 toml-rb" unless toml_available?
    path = File.join(@tmpdir, "test.toml")
    File.write(path, "[mcp_servers.figma]\nurl = \"http://test\"\nuse_remote = false\n")
    cfg = RubyFigmaBridge::Config.load(path)
    assert_equal "http://test", cfg["mcp_servers"]["figma"]["url"]
    assert_equal false, cfg["mcp_servers"]["figma"]["use_remote"]
  end

  def test_load_json
    path = File.join(@tmpdir, "test.json")
    File.write(path, JSON.generate({ "mcpServers" => { "figma" => { "url" => "http://json" } } }))
    cfg = RubyFigmaBridge::Config.load(path)
    assert_equal "http://json", cfg["mcpServers"]["figma"]["url"]
  end

  def test_load_nonexistent_raises
    assert_raises(RubyFigmaBridge::McpError) do
      RubyFigmaBridge::Config.load("/nonexistent/config.toml")
    end
  end

  # --- load_with_source ---

  def test_load_with_source_returns_triple
    skip "未安装 toml-rb" unless toml_available?
    Dir.chdir(@tmpdir)
    FileUtils.mkdir_p(File.join(@tmpdir, "config"))
    File.write(File.join(@tmpdir, "config", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://test\"\n")
    cfg, path, source = RubyFigmaBridge::Config.load_with_source(nil)
    assert_equal "http://test", cfg["mcp_servers"]["figma"]["url"]
    assert_includes path, "config/mcp.toml"
    assert_equal :legacy_project, source
  end

  # --- cfg_get 兼容 snake_case / camelCase ---

  def test_cfg_get_snake_case
    h = { "bearer_token_env_var" => "TOKEN" }
    assert_equal "TOKEN", RubyFigmaBridge::Config.cfg_get(h, "bearer_token_env_var", "bearerTokenEnvVar")
  end

  def test_cfg_get_camel_case
    h = { "bearerTokenEnvVar" => "TOKEN" }
    assert_equal "TOKEN", RubyFigmaBridge::Config.cfg_get(h, "bearer_token_env_var", "bearerTokenEnvVar")
  end

  def test_cfg_get_missing_returns_nil
    assert_nil RubyFigmaBridge::Config.cfg_get({ "a" => 1 }, "b", "c")
  end

  def test_cfg_get_non_hash_returns_nil
    assert_nil RubyFigmaBridge::Config.cfg_get("not a hash", "a")
    assert_nil RubyFigmaBridge::Config.cfg_get(nil, "a")
  end

  # --- 错误信息 ---

  def test_not_found_message_mentions_search_order
    msg = RubyFigmaBridge::Config.config_not_found_message(:not_found)
    assert_includes msg, ".ruby-figma-bridge/mcp.toml"
    assert_includes msg, "RUBY_FIGMA_BRIDGE_CONFIG"
    assert_includes msg, "config/mcp.example.toml"
  end

  def test_search_order_description_has_seven_levels
    desc = RubyFigmaBridge::Config.search_order_description
    assert_equal 7, desc.length
  end

  private

  def toml_available?
    require "toml-rb"
    true
  rescue LoadError
    false
  end
end
