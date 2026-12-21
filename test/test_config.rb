# test/test_config.rb — TOML 配置加载与完整性测试。
# 运行: ruby test/test_config.rb
require "minitest/autorun"
require_relative "../lib/ruby_figma_bridge"

class TestConfig < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  # 本地 config/mcp.toml 不入库（含个人配置），公开仓库/CI 回退到示例配置
  TOML = File.exist?(File.join(ROOT, "config/mcp.toml")) ? File.join(ROOT, "config/mcp.toml") : File.join(ROOT, "config/mcp.example.toml")

  def test_toml_config_loads
    skip "未安装 toml-rb（gem install --user-install toml-rb）" unless toml_available?
    cfg = RubyFigmaBridge.load_config(TOML)
    srv = cfg["mcp_servers"]["figma"]
    assert_equal "http://127.0.0.1:3845/mcp", srv["url"]
    assert_equal "https://mcp.figma.com/mcp", srv["remote_url"]
    assert_equal "FIGMA_OAUTH_TOKEN", srv["bearer_token_env_var"]
    assert_equal false, srv["use_remote"]
    assert srv["client_info"]["name"] == "ruby-figma-bridge"
  end

  def test_skills_point_to_existing_scripts
    skip "未安装 toml-rb" unless toml_available?
    cfg = RubyFigmaBridge.load_config(TOML)
    skills = cfg["skills"] || {}
    assert skills.length >= 20, "skills 应覆盖全部命令，实际 #{skills.length}"
    skills.each do |name, path|
      assert File.exist?(File.join(ROOT, path)), "skill #{name} → #{path} 不存在"
      assert_equal "figma-#{name.split('-', 2)[1] || name}", name # 形如 figma-xxx
    end
  end

  def test_tools_covers_all_60
    skip "未安装 toml-rb" unless toml_available?
    cfg = RubyFigmaBridge.load_config(TOML)
    tools = cfg["tools"] || []
    assert tools.length >= 60, "tools 应覆盖 60 个 connector 工具，实际 #{tools.length}"
    %w[get_design_context get_screenshot use_figma weave_run_tool generate_image export_video].each do |t|
      assert_includes tools, t
    end
  end

  def test_default_config_path_prefers_toml
    assert_equal File.join(ROOT, "config/mcp.toml"), RubyFigmaBridge::CONFIG_TOML
    assert File.exist?(File.join(ROOT, "config/mcp.example.toml")), "config/mcp.example.toml 应存在"
  end

  private

  def toml_available?
    require "toml-rb"
    true
  rescue LoadError
    false
  end
end
