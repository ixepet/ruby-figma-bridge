# spec/session_robustness_spec.rb — v0.16.1 会话健壮性：原子写、索引 flock、resolve_info 溯源
require "spec_helper"
require "tmpdir"
require "fileutils"
require "json"
require "open3"

RSpec.describe "SessionState 健壮性 (v0.16.1)" do
  ROBUST_SCRIPT = File.expand_path("../scripts/figma-state.rb", __dir__)
  ROBUST_URL_A = "https://www.figma.com/design/KEY/F?node-id=1-2".freeze
  ROBUST_URL_B = "https://www.figma.com/design/KEY/F?node-id=3-4".freeze

  around { |ex| Dir.mktmpdir { |tmp| @tmp = tmp; ex.run } }

  def base
    File.join(@tmp, ".ruby-figma-bridge")
  end

  def make(url, goal)
    p = RubyFigmaBridge.parse_figma_url(url)
    path = RubyFigmaBridge::SessionState.session_path(base, p.file_key, p.node_id)
    RubyFigmaBridge::SessionState.init(url: url, goal: goal, path: path)
  end

  describe "atomic_write" do
    it "内容正确且不留 .tmp 残留（session save / index 写都走原子路径）" do
      st = make(ROBUST_URL_A, "A")
      st.record(command: "x", summary: "s", metrics: {})
      leftovers = Dir.children(File.join(base, "sessions")).grep(/\.tmp-/)
      expect(leftovers).to be_empty
      expect(JSON.parse(File.read(st.path))["goal"]).to eq("A")
    end

    it "atomic_write 覆盖已有文件且原子替换" do
      f = File.join(@tmp, "target.json")
      File.write(f, "old")
      RubyFigmaBridge::SessionState.atomic_write(f, "new")
      expect(File.read(f)).to eq("new")
      expect(Dir.children(@tmp).grep(/\.tmp-/)).to be_empty
    end
  end

  describe "索引 flock 读写" do
    it "upsert/remove 在锁内串行完成且结果正确（功能冒烟）" do
      a = make(ROBUST_URL_A, "A")
      b = make(ROBUST_URL_B, "B")
      idx = JSON.parse(File.read(File.join(base, "sessions", "index.json")))
      expect(idx["sessions"].map { |s| s["node_id"] }).to contain_exactly("1:2", "3:4")
      RubyFigmaBridge::SessionState.index_remove!(b.path, base)
      idx2 = JSON.parse(File.read(File.join(base, "sessions", "index.json")))
      expect(idx2["sessions"].map { |s| s["node_id"] }).to eq(["1:2"])
      expect(idx2["default"]).to eq(a.path)
      expect(File.exist?(File.join(base, "sessions", ".index.lock"))).to be true
    end
  end

  describe "resolve_info 溯源" do
    it "explicit/url/node/sole 精确路径各归其名" do
      r = RubyFigmaBridge::SessionState.resolve_info(explicit: "x.json", base_dir: base)
      expect([r[:path], r[:resolved_by]]).to eq(["x.json", "explicit"])

      make(ROBUST_URL_A, "A")
      r = RubyFigmaBridge::SessionState.resolve_info(url: ROBUST_URL_A, base_dir: base)
      expect(r[:resolved_by]).to eq("url") # URL 精确命中优先于 sole
      expect(r[:candidates].size).to eq(1)
      r = RubyFigmaBridge::SessionState.resolve_info(base_dir: base)
      expect(r[:resolved_by]).to eq("sole")

      make(ROBUST_URL_B, "B")
      r = RubyFigmaBridge::SessionState.resolve_info(url: ROBUST_URL_B, base_dir: base, quiet: true)
      expect(r[:resolved_by]).to eq("url")
      r = RubyFigmaBridge::SessionState.resolve_info(node: "1-2", base_dir: base, quiet: true)
      expect(r[:resolved_by]).to eq("node")
    end

    it "default/newest 与 candidates：非精确命中可被结构化识别" do
      a = make(ROBUST_URL_A, "A")
      b = make(ROBUST_URL_B, "B")
      r = RubyFigmaBridge::SessionState.resolve_info(base_dir: base, quiet: true)
      expect(r[:resolved_by]).to eq("default")
      expect(r[:candidates].map { |c| c["node_id"] }).to contain_exactly("1:2", "3:4")

      # default 失效 → newest（updated_at 最新者）。注意 index_upsert! 会自愈失效 default，
      # 所以这里直接手工构造"default 指向不存在路径 + b 更新"的索引快照，绕开 save 的自动登记
      ip = File.join(base, "sessions", "index.json")
      idx = JSON.parse(File.read(ip))
      idx["default"] = "gone/nope.json"
      idx["sessions"].each { |s| s["updated_at"] = s["node_id"] == "3:4" ? "2099-01-01T00:00:00Z" : "2000-01-01T00:00:00Z" }
      File.write(ip, JSON.generate(idx))
      r = RubyFigmaBridge::SessionState.resolve_info(base_dir: base, quiet: true)
      expect(r[:resolved_by]).to eq("newest")
      expect(r[:path]).to eq(b.path)
    end

    it "legacy 与 none" do
      FileUtils.mkdir_p(base)
      File.write(File.join(base, "session.json"), JSON.generate({ "goal" => "旧" }))
      r = RubyFigmaBridge::SessionState.resolve_info(base_dir: base, quiet: true)
      expect(r[:resolved_by]).to eq("legacy")
      r = RubyFigmaBridge::SessionState.resolve_info(base_dir: File.join(@tmp, "void"), quiet: true)
      expect([r[:path], r[:resolved_by]]).to eq([nil, "none"])
    end
  end

  describe "state 命令输出携带 session_resolution" do
    def state(*args)
      out, err, st = Open3.capture3(RbConfig.ruby, ROBUST_SCRIPT, *args, chdir: @tmp)
      [out, err, st.exitstatus]
    end

    it "--json 带 resolved_by 与 candidates；多会话非精确命中时 distill 现状行内嵌警示" do
      state("--init", ROBUST_URL_A, "--goal=A")
      state("--init", ROBUST_URL_B, "--goal=B")
      out, = state("--json")
      j = JSON.parse(out)
      expect(j["session_resolution"]["resolved_by"]).to eq("default")
      expect(j["session_resolution"]["candidates"].size).to eq(2)

      out, = state("--distill=true")
      expect(out).to include("会话按 default 命中")
      expect(out).to include("--node")

      out, = state("--node=3-4", "--distill=true")
      expect(out).not_to include("会话按") # 精确命中无警示
      expect(out).to include("目标: B")
    end
  end
end
