# spec/figma_run_spec.rb — v0.15.0 run 命令（一轮式流水线）+ v0.16.0 多节点会话接线
# 注入假 diff 结果跑分支（recipe-draft ops 映射 / session 更新 / pass-fail 退出码与 next_action），
# 另用真 fixture 图走 chunky_png 驱动子进程端到端一例。
require "spec_helper"
require "tmpdir"
require "fileutils"
require "json"
require "open3"
require_relative "../scripts/figma-run"

RSpec.describe "figma-run 命令 (scripts/figma-run.rb)" do
  RUN_SPEC_URL = "https://www.figma.com/design/KEY/F?node-id=1-2"

  around { |ex| Dir.mktmpdir { |tmp| @tmp = tmp; ex.run } }

  def sp
    File.join(@tmp, ".ruby-figma-bridge", "session.json")
  end

  def init_session(**extra)
    FileUtils.mkdir_p(File.join(@tmp, "shots"))
    @render = File.join(@tmp, "shots", "render.png")
    @design = File.join(@tmp, "shots", "design.png")
    File.write(@render, "x")
    File.write(@design, "x")
    RubyFigmaBridge::SessionState.init(url: RUN_SPEC_URL, goal: "还原首页", path: sp, **extra)
  end

  # 假 diff 结果（PixelDiff.compare 的返回形状：symbol key）
  def fake_diff(pct, regions: [])
    { mismatch_pct: pct, mismatch_pixels: (pct * 100).to_i, mean: 1.0, max: 20.0,
      threshold: 8, diff_image: File.join(@tmp, "diff.png"), driver: "chunky_png",
      metric: "bandmean", regions: regions }
  end

  def fake_regions
    [
      { bbox: { x: 10, y: 20, w: 100, h: 40 }, mismatch_pct: 4.0, kind: "offset",
        likely_cause: "整体右移 6px", suggested_recipe: "move", details: { dx: 6, dy: 0 } },
      { bbox: [0, 0, 50, 50], mismatch_pct: 3.0, kind: "color",
        likely_cause: "颜色不符", suggested_recipe: "set_fill", details: { from: "#111111", to: "#22AA33" } },
      { bbox: { x: 1, y: 2, w: 3, h: 4 }, mismatch_pct: 2.0, kind: "missing",
        likely_cause: "元素缺失", suggested_recipe: "add_node", details: {} },
      { bbox: { x: 5, y: 6, w: 7, h: 8 }, mismatch_pct: 1.0, kind: "extra",
        likely_cause: "多余元素", suggested_recipe: "remove_node", details: {} }
    ]
  end

  describe "前置校验" do
    it "session 不存在 → BLOCKED SESSION_NOT_INITIALIZED，提示先 brief/state --init" do
      r = File.join(@tmp, "r.png")
      File.write(r, "x")
      status, code = FigmaRun.pipeline({ "render" => r }, differ: ->(**_kw) { fail "不应调用 diff" })
      expect(status[:status]).to eq("BLOCKED")
      expect(status[:code]).to eq("SESSION_NOT_INITIALIZED")
      expect(status[:next_action]).to include("state --init")
      expect(code).to eq(1)
    end

    it "缺 --render → BLOCKED RUN_MISSING_INPUT" do
      init_session
      status, code = FigmaRun.pipeline({ "session" => sp }, differ: ->(**_kw) { fail "不应调用 diff" })
      expect(status[:code]).to eq("RUN_MISSING_INPUT")
      expect(status[:message]).to include("--render")
      expect(code).to eq(1)
    end

    it "缺 --design 时用 session 的 last_design_png；两者皆无 → BLOCKED" do
      init_session
      st = RubyFigmaBridge::SessionState.load(sp)
      st.data["last_design_png"] = @design
      st.save
      captured = nil
      differ = lambda do |**kw|
        captured = kw
        fake_diff(0.5)
      end
      _status, code = FigmaRun.pipeline({ "session" => sp, "render" => @render }, differ: differ)
      expect(code).to eq(0)
      expect(captured[:design]).to eq(@design)

      st2 = RubyFigmaBridge::SessionState.load(sp)
      st2.data["last_design_png"] = nil
      st2.save
      status2, code2 = FigmaRun.pipeline({ "session" => sp, "render" => @render }, differ: ->(**_kw) { fail "不应调用 diff" })
      expect(status2[:code]).to eq("RUN_MISSING_INPUT")
      expect(status2[:message]).to include("--design")
      expect(code2).to eq(1)
    end

    it "v0.16.4 --refresh=true 且 MCP 不可达：回退既有设计图，流水线照常（配置指向不存在文件保证确定性）" do
      init_session
      captured = nil
      differ = lambda do |**kw|
        captured = kw
        fake_diff(0.5)
      end
      begin
        ENV["RUBY_FIGMA_BRIDGE_CONFIG"] = File.join(@tmp, "no-such-config.toml")
        status, code = FigmaRun.pipeline(
          { "session" => sp, "render" => @render, "design" => @design, "refresh" => true },
          differ: differ
        )
      ensure
        ENV.delete("RUBY_FIGMA_BRIDGE_CONFIG")
      end
      expect(code).to eq(0)
      expect(captured[:design]).to eq(@design) # 未替换为不存在的重拉图
      expect(status[:status]).to eq(RubyFigmaBridge::Status::DONE)
    end
  end

  describe "fail 分支（注入假 diff：mismatch 超验收线）" do
    let!(:result) do
      init_session
      out_dir = File.join(@tmp, "rounds", "round-1")
      status, code = FigmaRun.pipeline(
        { "session" => sp, "render" => @render, "design" => @design, "out_dir" => out_dir, "pass_threshold" => 8 },
        differ: ->(**_kw) { fake_diff(15.0, regions: fake_regions) }
      )
      [status, code, out_dir]
    end

    it "输出 NEEDS_FIX + 退出码 2 + next_action 指向草案 dry_run" do
      status, code, out_dir = result
      expect(status[:status]).to eq("NEEDS_FIX")
      expect(status[:code]).to eq("DIFF_THRESHOLD_EXCEEDED")
      expect(code).to eq(2)
      expect(status[:next_action]).to include("figma-bridge write \"#{RUN_SPEC_URL}\" --recipe=#{File.join(out_dir, "recipe-draft.json")} --dry_run=true")
      expect(status[:recipe_draft]).to eq(File.join(out_dir, "recipe-draft.json"))
    end

    it "recipe-draft 生成且 ops 映射对：offset→move+dx/dy、color→set_fill+hex、missing→flag_manual、extra→remove_node（v0.15.1 草案可直接 dry_run）" do
      status, = result
      draft = JSON.parse(File.read(status[:recipe_draft]))
      expect(draft["schema_version"]).to eq("1")
      ops = draft["ops"]
      expect(ops.length).to eq(4)
      move = ops.find { |o| o["op"] == "move" }
      expect(move["dx"]).to eq(6)
      expect(move["dy"]).to eq(0)
      expect(move["target"]).to include("TODO:bbox(10,20 100x40)")
      fill = ops.find { |o| o["op"] == "set_fill" }
      expect(fill["hex"]).to eq("#22AA33")
      expect(fill["target"]).to include("TODO:bbox(0,0,50,50)")
      expect(ops.map { |o| o["op"] }).to include("flag_manual", "remove_node")
      manual = ops.find { |o| o["op"] == "flag_manual" }
      expect(manual["reason"]).to include("元素缺失")
      # 草案整体必须通过 Recipe 校验（闭环断点已消除）
      expect(RubyFigmaBridge::Recipe.validate_schema(draft)).to be_empty
      # 草案 notes：占位 target + flag_manual 处置指引
      expect(status[:recipe_draft_notes].join).to include("flag_manual")
      expect(status[:recipe_draft_notes].join).to include("节点名")
    end

    it "offset+color 区域 → 草案同时给出 move 与 set_fill 两个 op（v0.16.2）" do
      init_session
      regions = [{ bbox: { x: 30, y: 30, w: 50, h: 40 }, mismatch_pct: 9.0, kind: "offset+color",
                   likely_cause: "整体右移 6px且颜色不符", suggested_recipe: "move+set_fill",
                   details: { dx: 6, dy: 0, from: "#C83C46", to: "#2878F0", dist: 190.2 } }]
      out_dir = File.join(@tmp, "rounds", "oc")
      status, code = FigmaRun.pipeline(
        { "session" => sp, "render" => @render, "design" => @design, "out_dir" => out_dir },
        differ: ->(**_kw) { fake_diff(9.0, regions: regions) }
      )
      expect(code).to eq(2)
      ops = JSON.parse(File.read(status[:recipe_draft]))["ops"]
      move = ops.find { |o| o["op"] == "move" }
      fill = ops.find { |o| o["op"] == "set_fill" }
      expect(move["dx"]).to eq(6)
      expect(fill["hex"]).to eq("#2878F0")
      expect(move["target"]).to eq(fill["target"])
      expect(RubyFigmaBridge::Recipe.validate_schema(JSON.parse(File.read(status[:recipe_draft])))).to be_empty
    end

    it "session 更新：phase 推进 fix、last_diff/open_regions/rounds 入档" do      d = RubyFigmaBridge::SessionState.load(sp).data
      expect(d["phase"]).to eq("fix")
      expect(d["last_diff"]["pass"]).to be false
      expect(d["last_diff"]["mismatch_pct"]).to eq(15.0)
      expect(d["open_regions"].length).to eq(4)
      expect(d["open_regions"].first["kind"]).to eq("offset")
      expect(d["journal_memory"]["todos"]).to include("整体右移 6px")
      last = d["rounds"].last
      expect(last["command"]).to eq("run")
      expect(last["metrics"]["recipe_draft"]).to include("recipe-draft.json")
      expect(last["summary"]).to include("fail")
    end

    it "输出含 top_regions 摘要与 evidence（草案/轮次目录/session）" do
      status, _, out_dir = result
      expect(status[:top_regions].first[:kind]).to eq("offset")
      expect(status[:evidence]).to include(File.join(out_dir, "recipe-draft.json"), out_dir, sp)
      expect(status[:phase]).to eq("fix")
      expect(status[:goal]).to eq("还原首页")
    end

    it "out_dir 缺省落在 <session目录>/rounds/round-<n>/，轮次递增" do
      init_session
      s1, = FigmaRun.pipeline({ "session" => sp, "render" => @render, "design" => @design },
                              differ: ->(**_kw) { fake_diff(15.0, regions: fake_regions) })
      expect(s1[:round_dir]).to eq(File.join(@tmp, ".ruby-figma-bridge", "rounds", "round-1"))
      s2, = FigmaRun.pipeline({ "session" => sp, "render" => @render, "design" => @design },
                              differ: ->(**kw) { fake_diff(10.0) })
      expect(s2[:round_dir]).to eq(File.join(@tmp, ".ruby-figma-bridge", "rounds", "round-2"))
      expect(File.exist?(File.join(s2[:round_dir], "recipe-draft.json"))).to be true
    end
  end

  describe "pass 分支（注入假 diff：mismatch 低于验收线）" do
    it "输出 DONE + 退出码 0 + phase 推进 verify，但明确要求先完成视觉与 checklist 验收" do
      init_session
      out_dir = File.join(@tmp, "rounds", "ok")
      status, code = FigmaRun.pipeline(
        { "session" => sp, "render" => @render, "design" => @design, "out_dir" => out_dir },
        differ: ->(**_kw) { fake_diff(0.5) }
      )
      expect(status[:status]).to eq("DONE")
      expect(status[:code]).to eq("DIFF_PASS")
      expect(code).to eq(0)
      expect(status[:next_action]).to include("像素阈值通过（非逐像素一致）")
      expect(status[:next_action]).to include("fidelity checklist")
      expect(status[:next_action]).to include("figma-bridge version")
      d = RubyFigmaBridge::SessionState.load(sp).data
      expect(d["phase"]).to eq("verify")
      expect(d["last_diff"]["pass"]).to be true
      expect(d["open_regions"]).to eq([])
      # pass 时草案为空 ops（仍可 dry_run）
      expect(JSON.parse(File.read(File.join(out_dir, "recipe-draft.json")))["ops"]).to eq([])
    end

    it "非法 diff 指标 → BLOCKED，不生成草案、不推进 phase、不写通过状态" do
      init_session
      out_dir = File.join(@tmp, "rounds", "invalid")
      status, code = FigmaRun.pipeline(
        { "session" => sp, "render" => @render, "design" => @design, "out_dir" => out_dir },
        differ: ->(**_kw) { { "mismatch_pct" => "0.0", "driver" => "chunky_png" } }
      )
      expect(status[:status]).to eq("BLOCKED")
      expect(status[:code]).to eq("DIFF_METRIC_INVALID")
      expect(code).to eq(1)
      expect(File.exist?(File.join(out_dir, "recipe-draft.json"))).to be(false)
      data = RubyFigmaBridge::SessionState.load(sp).data
      expect(data["phase"]).to eq("brief")
      expect(data["rounds"]).to eq([])
      expect(data["last_diff"]).to be_nil
    end

    it "diff 执行异常 → BLOCKED RUN_DIFF_ERROR 退出码 1" do
      init_session
      status, code = FigmaRun.pipeline({ "session" => sp, "render" => @render, "design" => @design },
                                       differ: ->(**_kw) { raise RubyFigmaBridge::DiffError, "设计图不存在" })
      expect(status[:code]).to eq("RUN_DIFF_ERROR")
      expect(code).to eq(1)
    end
  end

  describe "v0.16.0 多节点会话接线" do
    URL12 = "https://www.figma.com/design/KEY/F?node-id=1-2".freeze
    URL34 = "https://www.figma.com/design/KEY/F?node-id=3-4".freeze

    def make_shots
      FileUtils.mkdir_p(File.join(@tmp, "shots"))
      @render = File.join(@tmp, "shots", "render.png")
      @design = File.join(@tmp, "shots", "design.png")
      File.write(@render, "x")
      File.write(@design, "x")
    end

    it "索引多会话时按 --url 命中正确会话，进度只记到对应节点" do
      make_shots
      # resolve 默认 base_dir 相对 CWD（生产语义），进程内测试 chdir 进 tmp 复现
      Dir.chdir(@tmp) do
        rel = ".ruby-figma-bridge"
        s12 = RubyFigmaBridge::SessionState.init(url: URL12, goal: "还原首页",
                                                 path: RubyFigmaBridge::SessionState.session_path(rel, "KEY", "1:2"))
        s34 = RubyFigmaBridge::SessionState.init(url: URL34, goal: "卡片微调",
                                                 path: RubyFigmaBridge::SessionState.session_path(rel, "KEY", "3:4"))
        status, code = FigmaRun.pipeline(
          { "render" => @render, "design" => @design, "url" => URL34 },
          differ: ->(**_kw) { fake_diff(0.5) }
        )
        expect(code).to eq(0)
        expect(status[:goal]).to eq("卡片微调")
        expect(status[:session]).to end_with("KEY__3-4.json")
        d34 = RubyFigmaBridge::SessionState.load(s34.path).data
        expect(d34["phase"]).to eq("verify")
        expect(d34["rounds"].map { |r| r["command"] }).to eq(["run"])
        # 另一节点会话分毫未动
        d12 = RubyFigmaBridge::SessionState.load(s12.path).data
        expect(d12["phase"]).to eq("brief")
        expect(d12["rounds"]).to eq([])
      end
    end

    it "sessions 布局会话：rounds 目录含 <node-safe>/ 子目录且轮次递增；索引 phase 同步" do
      make_shots
      base = File.join(@tmp, ".ruby-figma-bridge")
      sp34 = RubyFigmaBridge::SessionState.session_path(base, "KEY", "3:4")
      RubyFigmaBridge::SessionState.init(url: URL34, goal: "卡片微调", path: sp34)
      s1, = FigmaRun.pipeline({ "session" => sp34, "render" => @render, "design" => @design },
                              differ: ->(**_kw) { fake_diff(15.0, regions: fake_regions) })
      expect(s1[:round_dir]).to eq(File.join(base, "rounds", "3-4", "round-1"))
      expect(File.exist?(File.join(s1[:round_dir], "recipe-draft.json"))).to be true
      s2, = FigmaRun.pipeline({ "session" => sp34, "render" => @render, "design" => @design },
                              differ: ->(**_kw) { fake_diff(10.0) })
      expect(s2[:round_dir]).to eq(File.join(base, "rounds", "3-4", "round-2"))
      # 索引条目随 save 同步 phase/rounds 语义（phase 已推进 fix）
      idx = JSON.parse(File.read(File.join(base, "sessions", "index.json")))
      expect(idx["sessions"].first["phase"]).to eq("fix")
      expect(idx["sessions"].first["node_id"]).to eq("3:4")
    end
  end

  describe "E2E（子进程 + 真 fixture 图，chunky_png 驱动）" do
    RUN_SPEC_SCRIPT = File.expand_path("../scripts/figma-run.rb", __dir__)
    RUN_SPEC_STATE_SCRIPT = File.expand_path("../scripts/figma-state.rb", __dir__)
    RUN_SPEC_FIX = File.expand_path("fixtures/images", __dir__)

    def chunky_png?
      require "chunky_png"
      true
    rescue LoadError
      false
    end

    it "state --init → run（rgb_a vs rgb_b，4.0%）：fail 走 fix，pass_threshold 放宽后走 verify" do
      skip "chunky_png gem 未安装" unless chunky_png?
      skip "缺少 fixture" unless File.exist?(File.join(RUN_SPEC_FIX, "rgb_b.png"))
      sp_e2e = File.join(@tmp, ".ruby-figma-bridge", "session.json")
      out, _err, st1 = Open3.capture3(RbConfig.ruby, RUN_SPEC_STATE_SCRIPT, "--init", RUN_SPEC_URL, "--goal=还原", "--session=#{sp_e2e}", chdir: @tmp)
      expect(st1.exitstatus).to eq(0)
      # 默认验收线 8%：4.0% → pass → verify
      out, _err2, st2 = Open3.capture3(RbConfig.ruby, RUN_SPEC_SCRIPT,
                                       "--design=#{File.join(RUN_SPEC_FIX, 'rgb_a.png')}",
                                       "--render=#{File.join(RUN_SPEC_FIX, 'rgb_b.png')}",
                                       "--driver=chunky_png", "--session=#{sp_e2e}", chdir: @tmp)
      expect(st2.exitstatus).to eq(0)
      j = JSON.parse(out)
      expect(j["status"]).to eq("DONE")
      expect(j["phase"]).to eq("verify")
      expect(j["round_dir"]).to include(File.join("rounds", "round-1"))
      expect(File.exist?(File.join(j["round_dir"], "diff.png"))).to be true
      expect(File.exist?(j["recipe_draft"])).to be true
      # 收紧验收线到 1%：同一对图 → fail → fix，草案含 ops
      out2, _err3, st3 = Open3.capture3(RbConfig.ruby, RUN_SPEC_SCRIPT,
                                        "--design=#{File.join(RUN_SPEC_FIX, 'rgb_a.png')}",
                                        "--render=#{File.join(RUN_SPEC_FIX, 'rgb_b.png')}",
                                        "--driver=chunky_png", "--session=#{sp_e2e}", "--pass_threshold=1",
                                        chdir: @tmp)
      expect(st3.exitstatus).to eq(2)
      j2 = JSON.parse(out2)
      expect(j2["status"]).to eq("NEEDS_FIX")
      expect(j2["phase"]).to eq("fix")
      expect(j2["round_dir"]).to include("round-2")
      d = JSON.parse(File.read(sp_e2e))
      expect(d["phase"]).to eq("fix")
      expect(d["rounds"].map { |r| r["command"] }).to include("run")
      expect(d["journal_memory"]["progress"].length + d["open_regions"].length).to be_positive
    end

    it "--distill=true 输出三行" do
      skip "chunky_png gem 未安装" unless chunky_png?
      sp_d = File.join(@tmp, ".ruby-figma-bridge", "session.json")
      Open3.capture3(RbConfig.ruby, RUN_SPEC_STATE_SCRIPT, "--init", RUN_SPEC_URL, "--goal=还原", "--session=#{sp_d}", chdir: @tmp)
      out, _err, _code = Open3.capture3(RbConfig.ruby, RUN_SPEC_SCRIPT,
                                        "--design=#{File.join(RUN_SPEC_FIX, 'rgb_a.png')}",
                                        "--render=#{File.join(RUN_SPEC_FIX, 'rgb_a.png')}",
                                        "--driver=chunky_png", "--session=#{sp_d}", "--distill=true", chdir: @tmp)
      lines = out.strip.lines.map(&:chomp)
      expect(lines.length).to eq(3)
      expect(lines[0]).to start_with("目标: 还原")
      expect(lines[2]).to start_with("下一步:")
    end
  end
end
