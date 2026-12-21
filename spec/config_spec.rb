# spec/config_spec.rb — 配置加载与多级查找（从 test/test_config.rb + test/test_config_lookup.rb 迁移）
require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe "RubyFigmaBridge config" do
  let(:root) { File.expand_path("..", __dir__) }
  # 本地 config/mcp.toml 不入库（含个人配置），公开仓库/CI 回退到示例配置
  let(:toml_path) do
    local = File.join(root, "config/mcp.toml")
    File.exist?(local) ? local : File.join(root, "config/mcp.example.toml")
  end

  def toml_available?
    require "toml-rb"
    true
  rescue LoadError
    false
  end

  describe "RubyFigmaBridge.load_config" do
    before { skip "未安装 toml-rb" unless toml_available? }

    it "loads TOML config with expected values" do
      cfg = RubyFigmaBridge.load_config(toml_path)
      srv = cfg["mcp_servers"]["figma"]
      expect(srv["url"]).to eq("http://127.0.0.1:3845/mcp")
      expect(srv["remote_url"]).to eq("https://mcp.figma.com/mcp")
      expect(srv["bearer_token_env_var"]).to eq("FIGMA_OAUTH_TOKEN")
      expect(srv["use_remote"]).to eq(false)
      expect(srv["client_info"]["name"]).to eq("ruby-figma-bridge")
    end

    it "skills point to existing scripts" do
      cfg = RubyFigmaBridge.load_config(toml_path)
      skills = cfg["skills"] || {}
      expect(skills.length).to be >= 20
      skills.each do |name, path|
        expect(File.exist?(File.join(root, path))).to be_truthy, "skill #{name} → #{path} 不存在"
      end
    end

    it "tools list covers >= 60 tools" do
      cfg = RubyFigmaBridge.load_config(toml_path)
      tools = cfg["tools"] || []
      expect(tools.length).to be >= 60
      %w[get_design_context get_screenshot use_figma weave_run_tool generate_image export_video].each do |t|
        expect(tools).to include(t)
      end
    end
  end

  describe "RubyFigmaBridge::Config.find" do
    before(:each) do
      @tmpdir = Dir.mktmpdir
      @original_pwd = Dir.pwd
      @original_env = ENV["RUBY_FIGMA_BRIDGE_CONFIG"]
      @original_home = ENV["HOME"]
      ENV.delete("RUBY_FIGMA_BRIDGE_CONFIG")
      # 隔离真实用户目录：否则机器上存在的 ~/.config/*/mcp.toml 会劫持项目级用例
      ENV["HOME"] = @tmpdir
    end

    after(:each) do
      Dir.chdir(@original_pwd)
      if @original_env
        ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = @original_env
      else
        ENV.delete("RUBY_FIGMA_BRIDGE_CONFIG")
      end
      ENV["HOME"] = @original_home
      FileUtils.remove_entry(@tmpdir)
    end

    context "explicit path" do
      it "finds existing file" do
        path = File.join(@tmpdir, "custom.toml")
        File.write(path, "[mcp_servers.figma]\nurl = \"http://test\"\n")
        found, source = RubyFigmaBridge::Config.find(path)
        expect(File.expand_path(found)).to eq(File.expand_path(path))
        expect(source).to eq(:explicit)
      end

      it "returns :explicit_missing for nonexistent" do
        found, source = RubyFigmaBridge::Config.find("/nonexistent/path.toml")
        expect(found).to be_nil
        expect(source).to eq(:explicit_missing)
      end
    end

    context "environment variable" do
      it "finds file from ENV" do
        path = File.join(@tmpdir, "env.toml")
        File.write(path, "[mcp_servers.figma]\nurl = \"http://env\"\n")
        ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = path
        found, source = RubyFigmaBridge::Config.find(nil)
        expect(File.expand_path(found)).to eq(File.expand_path(path))
        expect(source).to eq(:env)
      end

      it "returns :env_missing for nonexistent" do
        ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = "/nonexistent/env.toml"
        found, source = RubyFigmaBridge::Config.find(nil)
        expect(found).to be_nil
        expect(source).to eq(:env_missing)
      end
    end

    context "project-level .ruby-figma-bridge/mcp.toml" do
      it "finds config in current directory" do
        Dir.chdir(@tmpdir)
        FileUtils.mkdir_p(File.join(@tmpdir, ".ruby-figma-bridge"))
        File.write(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://project\"\n")
        found, source = RubyFigmaBridge::Config.find(nil)
        expect(File.realpath(found)).to eq(File.realpath(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml")))
        expect(source).to eq(:project)
      end

      it "finds config from subdirectory" do
        Dir.chdir(@tmpdir)
        FileUtils.mkdir_p(File.join(@tmpdir, ".ruby-figma-bridge"))
        FileUtils.mkdir_p(File.join(@tmpdir, "sub", "dir"))
        File.write(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://project\"\n")
        Dir.chdir(File.join(@tmpdir, "sub", "dir"))
        found, source = RubyFigmaBridge::Config.find(nil)
        expect(File.realpath(found)).to eq(File.realpath(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml")))
        expect(source).to eq(:project)
      end
    end

    context "user-level ~/.config/ruby-figma-bridge/mcp.toml" do
      it "prefers ruby-figma-bridge over legacy figma-bridge dir" do
        FileUtils.mkdir_p(File.join(@tmpdir, ".config", "ruby-figma-bridge"))
        FileUtils.mkdir_p(File.join(@tmpdir, ".config", "figma-bridge"))
        File.write(File.join(@tmpdir, ".config", "ruby-figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://new\"\n")
        File.write(File.join(@tmpdir, ".config", "figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://old\"\n")
        Dir.chdir(@tmpdir)
        found, source = RubyFigmaBridge::Config.find(nil)
        expect(source).to eq(:user)
        expect(found).to include("ruby-figma-bridge")
      end

      it "falls back to legacy figma-bridge dir" do
        FileUtils.mkdir_p(File.join(@tmpdir, ".config", "figma-bridge"))
        File.write(File.join(@tmpdir, ".config", "figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://old\"\n")
        Dir.chdir(@tmpdir)
        found, source = RubyFigmaBridge::Config.find(nil)
        expect(source).to eq(:legacy_user)
        expect(found).to include(File.join(".config", "figma-bridge", "mcp.toml"))
      end
    end

    context "legacy project-level config/mcp.toml" do
      it "finds legacy config" do
        Dir.chdir(@tmpdir)
        FileUtils.mkdir_p(File.join(@tmpdir, "config"))
        File.write(File.join(@tmpdir, "config", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://legacy\"\n")
        found, source = RubyFigmaBridge::Config.find(nil)
        expect(File.realpath(found)).to eq(File.realpath(File.join(@tmpdir, "config", "mcp.toml")))
        expect(source).to eq(:legacy_project)
      end
    end

    context "priority ordering" do
      it "project takes priority over legacy" do
        Dir.chdir(@tmpdir)
        FileUtils.mkdir_p(File.join(@tmpdir, ".ruby-figma-bridge"))
        FileUtils.mkdir_p(File.join(@tmpdir, "config"))
        File.write(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://project\"\n")
        File.write(File.join(@tmpdir, "config", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://legacy\"\n")
        found, source = RubyFigmaBridge::Config.find(nil)
        expect(source).to eq(:project)
        expect(found).to include(".ruby-figma-bridge")
      end

      it "env takes priority over project" do
        Dir.chdir(@tmpdir)
        FileUtils.mkdir_p(File.join(@tmpdir, ".ruby-figma-bridge"))
        File.write(File.join(@tmpdir, ".ruby-figma-bridge", "mcp.toml"), "[mcp_servers.figma]\nurl = \"http://project\"\n")
        env_path = File.join(@tmpdir, "env.toml")
        File.write(env_path, "[mcp_servers.figma]\nurl = \"http://env\"\n")
        ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = env_path
        found, source = RubyFigmaBridge::Config.find(nil)
        expect(source).to eq(:env)
      end

      it "explicit takes priority over env" do
        explicit_path = File.join(@tmpdir, "explicit.toml")
        File.write(explicit_path, "[mcp_servers.figma]\nurl = \"http://explicit\"\n")
        env_path = File.join(@tmpdir, "env.toml")
        File.write(env_path, "[mcp_servers.figma]\nurl = \"http://env\"\n")
        ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = env_path
        found, source = RubyFigmaBridge::Config.find(explicit_path)
        expect(source).to eq(:explicit)
      end
    end
  end

  describe "RubyFigmaBridge::Config.load" do
    before(:each) do
      @tmpdir = Dir.mktmpdir
    end

    after(:each) do
      FileUtils.remove_entry(@tmpdir)
    end

    it "loads TOML file" do
      skip "未安装 toml-rb" unless toml_available?
      path = File.join(@tmpdir, "test.toml")
      File.write(path, "[mcp_servers.figma]\nurl = \"http://test\"\nuse_remote = false\n")
      cfg = RubyFigmaBridge::Config.load(path)
      expect(cfg["mcp_servers"]["figma"]["url"]).to eq("http://test")
      expect(cfg["mcp_servers"]["figma"]["use_remote"]).to eq(false)
    end

    it "loads JSON file" do
      path = File.join(@tmpdir, "test.json")
      File.write(path, JSON.generate({ "mcpServers" => { "figma" => { "url" => "http://json" } } }))
      cfg = RubyFigmaBridge::Config.load(path)
      expect(cfg["mcpServers"]["figma"]["url"]).to eq("http://json")
    end

    it "raises McpError for nonexistent file" do
      expect { RubyFigmaBridge::Config.load("/nonexistent/config.toml") }
        .to raise_error(RubyFigmaBridge::McpError)
    end
  end

  describe "RubyFigmaBridge::Config.cfg_get" do
    it "reads snake_case key" do
      h = { "bearer_token_env_var" => "TOKEN" }
      expect(RubyFigmaBridge::Config.cfg_get(h, "bearer_token_env_var", "bearerTokenEnvVar")).to eq("TOKEN")
    end

    it "reads camelCase key" do
      h = { "bearerTokenEnvVar" => "TOKEN" }
      expect(RubyFigmaBridge::Config.cfg_get(h, "bearer_token_env_var", "bearerTokenEnvVar")).to eq("TOKEN")
    end

    it "returns nil for missing key" do
      expect(RubyFigmaBridge::Config.cfg_get({ "a" => 1 }, "b", "c")).to be_nil
    end

    it "returns nil for non-hash" do
      expect(RubyFigmaBridge::Config.cfg_get("not a hash", "a")).to be_nil
      expect(RubyFigmaBridge::Config.cfg_get(nil, "a")).to be_nil
    end
  end

  describe "RubyFigmaBridge::Config.config_not_found_message" do
    it "mentions search order" do
      msg = RubyFigmaBridge::Config.config_not_found_message(:not_found)
      expect(msg).to include(".ruby-figma-bridge/mcp.toml")
      expect(msg).to include("RUBY_FIGMA_BRIDGE_CONFIG")
      expect(msg).to include("config/mcp.example.toml")
    end
  end

  describe "RubyFigmaBridge::Config.search_order_description" do
    it "has seven levels" do
      expect(RubyFigmaBridge::Config.search_order_description.length).to eq(7)
    end
  end
end
