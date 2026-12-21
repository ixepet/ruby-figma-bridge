# spec/figma_state_spec.rb — v0.15.0 state 命令（子进程 E2E）
# 覆盖：未初始化引导、init、next_action 按 phase 映射、distill 三行、reset 归档、损坏引导。
require "spec_helper"
require "tmpdir"
require "open3"
require "json"
require "fileutils"

RSpec.describe "figma-state 命令 (scripts/figma-state.rb)" do
  STATE_SPEC_SCRIPT = File.expand_path("../scripts/figma-state.rb", __dir__)
  STATE_SPEC_URL = "https://www.figma.com/design/KEY/F?node-id=1-2"

  around { |ex| Dir.mktmpdir { |tmp| @tmp = tmp; ex.run } }

  def state(*args)
    out, err, status = Open3.capture3(RbConfig.ruby, STATE_SPEC_SCRIPT, *args, chdir: @tmp)
    [out, err, status.exitstatus]
  end

  def state_json(*args)
    out, err, code = state(*args)
    [JSON.parse(out), err, code]
  end

  describe "未初始化引导" do
    it "无 session 文件时给出引导而非报错（BLOCKED + state --init）" do
      j, _err, code = state_json("--json")
      expect(j["status"]).to eq("BLOCKED")
      expect(j["code"]).to eq("SESSION_NOT_INITIALIZED")
      expect(j["next_action"]).to include("state --init")
      expect(code).to eq(1)
    end
  end

  describe "--init" do
    it "位置参数 URL + --goal 初始化默认路径 .ruby-figma-bridge/session.json" do
      _out, _err, code = state("--init", STATE_SPEC_URL, "--goal=还原首页")
      expect(code).to eq(0)
      expect(File.exist?(File.join(@tmp, ".ruby-figma-bridge", "session.json"))).to be true
      j, = state_json("--json")
      expect(j["status"]).to eq("DONE")
      expect(j["phase"]).to eq("brief")
      expect(j["goal"]).to eq("还原首页")
      expect(j["evidence"].first).to include("session.json")
    end

    it "--session=PATH 覆盖位置（自动 mkdir_p）" do
      sp = File.join(@tmp, "custom", "dir", "session.json")
      _out, _err, code = state("--init", STATE_SPEC_URL, "--goal=g", "--session=#{sp}")
      expect(code).to eq(0)
      expect(File.exist?(sp)).to be true
    end

    it "重复 init 不覆盖：NEEDS_CONFIRM 引导 --reset" do
      state("--init", STATE_SPEC_URL, "--goal=g")
      j, _err, code = state_json("--init", STATE_SPEC_URL, "--goal=换目标")
      expect(j["status"]).to eq("NEEDS_CONFIRM")
      expect(j["code"]).to eq("SESSION_EXISTS")
      expect(j["next_action"]).to include("--reset=true")
      expect(code).to eq(1)
    end
  end

  describe "next_action 按 phase 映射" do
    before { state("--init", STATE_SPEC_URL, "--goal=还原首页") }

    def next_action_for(phase)
      j, = state_json("--phase=#{phase}", "--json")
      expect(j["phase"]).to eq(phase)
      j["next_action"]
    end

    it "brief → figma-bridge brief" do
      expect(next_action_for("brief")).to include("figma-bridge brief")
    end

    it "implement → figma-bridge run" do
      expect(next_action_for("implement")).to include("figma-bridge run")
    end

    it "diff → figma-bridge run" do
      expect(next_action_for("diff")).to include("figma-bridge run")
    end

    it "fix → write --recipe --dry_run" do
      na = next_action_for("fix")
      expect(na).to include("--recipe=")
      expect(na).to include("--dry_run=true")
    end

    it "verify → verify/version 存档" do
      expect(next_action_for("verify")).to include("version")
    end

    it "archive → version + snapshot" do
      na = next_action_for("archive")
      expect(na).to include("figma-bridge version")
      expect(na).to include("figma-bridge snapshot")
    end

    it "非法 phase → BLOCKED INVALID_ARGS" do
      j, _err, code = state_json("--phase=bogus", "--json")
      expect(j["status"]).to eq("BLOCKED")
      expect(j["code"]).to eq("INVALID_ARGS")
      expect(code).to eq(1)
    end
  end

  describe "状态视图" do
    it "last_diff pass=false 时输出 NEEDS_FIX（退出码 2），附 open_regions 摘要与 journal_memory" do
      sp = File.join(@tmp, "session.json")
      state("--init", STATE_SPEC_URL, "--goal=g", "--session=#{sp}")
      data = JSON.parse(File.read(sp))
      data["phase"] = "fix"
      data["last_diff"] = { "mismatch_pct" => 12.5, "threshold" => 8, "metric" => "bandmean",
                            "driver" => "chunky_png", "pass" => false }
      data["open_regions"] = [{ "kind" => "offset", "likely_cause" => "整体右移 6px", "mismatch_pct" => 5.0, "bbox" => { "x" => 1, "y" => 2, "w" => 3, "h" => 4 } }]
      File.write(sp, JSON.generate(data))
      j, _err, code = state_json("--session=#{sp}", "--json")
      expect(j["status"]).to eq("NEEDS_FIX")
      expect(j["code"]).to eq("SESSION_NEEDS_FIX")
      expect(code).to eq(2)
      expect(j["message"]).to include("12.5%")
      expect(j["open_regions"].first["kind"]).to eq("offset")
      expect(j["journal_memory"]).to have_key("todos")
      expect(j["rounds_count"]).to eq(0)
    end
  end

  describe "--distill=true 三行回传" do
    it "只输出 目标/现状/下一步 三行" do
      sp = File.join(@tmp, "session.json")
      state("--init", STATE_SPEC_URL, "--goal=还原首页", "--session=#{sp}")
      out, _err, code = state("--distill=true", "--session=#{sp}")
      expect(code).to eq(0)
      lines = out.strip.lines.map(&:chomp)
      expect(lines.length).to eq(3)
      expect(lines[0]).to start_with("目标: 还原首页")
      expect(lines[1]).to start_with("现状: phase=brief")
      expect(lines[2]).to start_with("下一步:")
    end
  end

  describe "--reset=true 归档重开" do
    it "旧文件归档为 .archived-<ts>，新 session 回到 brief 阶段" do
      sp = File.join(@tmp, "session.json")
      state("--init", STATE_SPEC_URL, "--goal=旧目标", "--session=#{sp}")
      _out, _err, code = state("--reset=true", "--init", STATE_SPEC_URL, "--goal=新目标", "--session=#{sp}")
      expect(code).to eq(0)
      j, = state_json("--session=#{sp}", "--json")
      expect(j["goal"]).to eq("新目标")
      expect(j["phase"]).to eq("brief")
      expect(j["rounds_count"]).to eq(0)
      archives = Dir.children(@tmp).grep(/session\.json\.archived-/)
      expect(archives.length).to eq(1)
    end
  end

  describe "损坏容错" do
    it "session.json 损坏时 BLOCKED SESSION_CORRUPT + 备份文件生成" do
      sp = File.join(@tmp, "session.json")
      File.write(sp, "{{{broken")
      j, _err, code = state_json("--session=#{sp}", "--json")
      expect(j["status"]).to eq("BLOCKED")
      expect(j["code"]).to eq("SESSION_CORRUPT")
      expect(j["next_action"]).to include("state --init")
      expect(code).to eq(1)
      expect(Dir.children(@tmp).grep(/session\.json\.corrupt-/).length).to eq(1)
    end
  end
end
