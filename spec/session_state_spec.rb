# spec/session_state_spec.rb — v0.15.0 编排核心：会话状态文件
# 覆盖：init/load/save round-trip、journal 压缩折叠正确性、损坏恢复、phase 推进。
require "spec_helper"
require "tmpdir"
require "fileutils"
require "json"

RSpec.describe RubyFigmaBridge::SessionState do
  around { |ex| Dir.mktmpdir { |tmp| @tmp = tmp; ex.run } }

  def sp
    File.join(@tmp, ".ruby-figma-bridge", "session.json")
  end

  describe ".init / .load round-trip" do
    it "init 自动建目录写文件，schema 全程 string key，url 解析出 file_key/node_id" do
      st = described_class.init(url: "https://www.figma.com/design/KEY/F?node-id=1-2", goal: "还原首页", path: sp)
      expect(File.exist?(sp)).to be true
      raw = JSON.parse(File.read(sp))
      expect(raw["file_key"]).to eq("KEY")
      expect(raw["node_id"]).to eq("1:2")
      expect(raw["goal"]).to eq("还原首页")
      expect(raw["phase"]).to eq("brief")
      expect(raw["journal_memory"]["goal"]).to eq("还原首页")
      expect(raw["rounds"]).to eq([])
      expect(raw["open_regions"]).to eq([])
      expect(raw["versions_saved"]).to eq([])
      expect(raw["updated_at"]).to be_a(String)
      st2 = described_class.load(sp)
      expect(st2.data["goal"]).to eq("还原首页")
      expect(st2.data["journal_memory"]["goal"]).to eq("还原首页")
    end

    it "非 Figma 链接只保留 url 原文，不阻断初始化" do
      st = described_class.init(url: "not-a-url", goal: "g", path: sp)
      expect(st.data["url"]).to eq("not-a-url")
      expect(st.data["file_key"]).to be_nil
    end

    it "文件不存在时 load 返回 nil（由命令层给未初始化引导）" do
      expect(described_class.load(File.join(@tmp, "nope.json"))).to be_nil
    end

    it "extra 关键字段并入 schema（last_design_png）" do
      described_class.init(goal: "g", path: sp, last_design_png: "brief-out/design.png")
      expect(described_class.load(sp).data["last_design_png"]).to eq("brief-out/design.png")
    end
  end

  describe "#record / #compact_journal!（OpenHands condenser 规则化变体）" do
    it "record 追加轮次（ts/n/command/summary/metrics）并自动落盘" do
      st = described_class.init(goal: "g", path: sp)
      st.record(command: "diff", summary: "s", metrics: { mismatch_pct: 2.1, pass: true })
      r = described_class.load(sp).data["rounds"].last
      expect(r["n"]).to eq(1)
      expect(r["command"]).to eq("diff")
      expect(r["metrics"]["mismatch_pct"]).to eq(2.1)
      expect(r["metrics"]["pass"]).to be true
      expect(r["ts"]).to be_a(String)
    end

    it "rounds 超 keep 时折叠最旧条目：progress 取命令+关键指标，rounds 只留最近 keep 条 + journal_ref 标记" do
      st = described_class.init(goal: "目标", path: sp)
      25.times do |i|
        st.record(command: "diff", summary: "第 #{i} 轮", metrics: { mismatch_pct: 1.0 + i, pass: i.even? })
      end
      d = described_class.load(sp).data
      real = d["rounds"].reject { |r| r["journal_ref"] }
      expect(real.length).to eq(20)
      expect(real.first["n"]).to eq(6)  # 前 5 条被折叠
      expect(real.last["n"]).to eq(25)
      marker = d["rounds"].find { |r| r["journal_ref"] }
      expect(marker["folded_rounds"]).to eq(5)
      expect(d["journal_memory"]["progress"].length).to eq(5)
      expect(d["journal_memory"]["progress"].first).to eq("round 1: diff mismatch 1.0% pass")
      expect(d["journal_memory"]["progress"].last).to eq("round 5: diff mismatch 5.0% pass")
      # goal 保留首条
      expect(d["journal_memory"]["goal"]).to eq("目标")
    end

    it "todos 由 open_regions 的 likely_cause 去重生成" do
      st = described_class.init(goal: "g", path: sp)
      st.update_regions([
                          { kind: "offset", likely_cause: "位置偏移", bbox: { x: 1, y: 2, w: 3, h: 4 } },
                          { kind: "color", likely_cause: "颜色不符", bbox: [0, 0, 5, 5] },
                          { kind: "offset", likely_cause: "位置偏移" }
                        ])
      25.times { |i| st.record(command: "diff", summary: "s#{i}", metrics: {}) }
      d = described_class.load(sp).data
      expect(d["journal_memory"]["todos"]).to eq(["位置偏移", "颜色不符"])
      # 区域对象 deep_stringify 后持久化
      expect(d["open_regions"].first["bbox"]).to eq("x" => 1, "y" => 2, "w" => 3, "h" => 4)
      expect(d["open_regions"][1]["bbox"]).to eq([0, 0, 5, 5])
    end

    it "继续追加时折叠滚动进行，journal_ref 标记累计 folded_rounds" do
      st = described_class.init(goal: "g", path: sp)
      21.times { st.record(command: "c", summary: "s", metrics: {}) }
      5.times { st.record(command: "c", summary: "s", metrics: {}) }
      d = described_class.load(sp).data
      markers = d["rounds"].select { |r| r["journal_ref"] }
      expect(markers.length).to eq(1)
      expect(markers.first["folded_rounds"]).to eq(6)
      expect(d["journal_memory"]["progress"].length).to eq(6)
      expect(d["rounds"].reject { |r| r["journal_ref"] }.length).to eq(20)
    end

    it "keep 可覆盖；未超限不折叠" do
      st = described_class.init(goal: "g", path: sp)
      3.times { st.record(command: "c", summary: "s", metrics: { a: 1 }) }
      st.compact_journal!(keep: 20)
      expect(st.data["rounds"].length).to eq(3)
      expect(st.data["journal_memory"]["progress"]).to eq([])
      st.compact_journal!(keep: 2)
      expect(st.data["rounds"].reject { |r| r["journal_ref"] }.length).to eq(2)
      expect(st.data["journal_memory"]["progress"].first).to eq("round 1: c a=1")
    end
  end

  describe "#update_diff / #update_regions / #set_phase" do
    it "update_diff 写 last_diff（symbol key 输入）并计算 pass，记录 last_design_png" do
      st = described_class.init(goal: "g", path: sp)
      st.update_diff({ mismatch_pct: 2.0, threshold: 8, metric: "bandmean",
                      driver: "chunky_png", diff_image: "d.png" }, design: "brief-out/design.png")
      d = described_class.load(sp).data
      expect(d["last_diff"]).to eq("mismatch_pct" => 2.0, "threshold" => 8, "metric" => "bandmean",
                                   "driver" => "chunky_png", "diff_image" => "d.png", "pass" => true)
      expect(d["last_design_png"]).to eq("brief-out/design.png")
      st.update_diff({ mismatch_pct: 15.0 }, pass_threshold: 8.0)
      expect(described_class.load(sp).data["last_diff"]["pass"]).to be false
    end

    it "update_diff 接受 string key 数值，但非法指标不写盘" do
      st = described_class.init(goal: "g", path: sp)
      st.update_diff({ "mismatch_pct" => 2.0, "threshold" => 8, "metric" => "bandmean" })
      expect(described_class.load(sp).data["last_diff"]["pass"]).to be(true)

      before = File.read(sp)
      [{}, { mismatch_pct: nil }, { "mismatch_pct" => "2.0" },
       { mismatch_pct: Float::NAN }, { mismatch_pct: Float::INFINITY },
       { mismatch_pct: -0.01 }, { mismatch_pct: 100.01 }].each do |invalid|
        expect { st.update_diff(invalid) }.to raise_error(ArgumentError, /mismatch_pct/)
        expect(File.read(sp)).to eq(before)
      end
      [-0.01, 100.01, Float::NAN].each do |invalid_threshold|
        expect { st.update_diff({ mismatch_pct: 2.0 }, pass_threshold: invalid_threshold) }
          .to raise_error(ArgumentError, /pass_threshold/)
        expect(File.read(sp)).to eq(before)
      end
    end

    it "set_phase 校验合法阶段并持久化，非法阶段抛 ArgumentError" do
      st = described_class.init(goal: "g", path: sp)
      expect { st.set_phase("nope") }.to raise_error(ArgumentError, /未知 phase/)
      st.set_phase("diff")
      expect(described_class.load(sp).data["phase"]).to eq("diff")
      described_class::PHASES.each { |ph| expect { st.set_phase(ph) }.not_to raise_error }
    end

    it "note_version 追加 versions_saved" do
      st = described_class.init(goal: "g", path: sp)
      st.note_version("v2 浅色主题")
      expect(described_class.load(sp).data["versions_saved"].first["description"]).to eq("v2 浅色主题")
    end
  end

  describe "损坏容错 / reset" do
    it "JSON 解析失败：备份为 session.json.corrupt-<ts> 并抛 CorruptSessionError，不静默清空" do
      FileUtils.mkdir_p(File.dirname(sp))
      File.write(sp, "{ not valid json")
      expect { described_class.load(sp) }.to raise_error(described_class::CorruptSessionError, /解析失败/)
      expect(File.exist?(sp)).to be false
      backups = Dir.children(File.dirname(sp)).grep(/session\.json\.corrupt-/)
      expect(backups.length).to eq(1)
      expect(File.read(File.join(File.dirname(sp), backups.first))).to eq("{ not valid json")
    end

    it "顶层不是对象也算损坏（数组文件同样备份）" do
      FileUtils.mkdir_p(File.dirname(sp))
      File.write(sp, "[1,2,3]")
      expect { described_class.load(sp) }.to raise_error(described_class::CorruptSessionError)
    end

    it "reset! 归档旧文件为 .archived-<ts>；文件不存在返回 nil" do
      described_class.init(goal: "g", path: sp)
      backup = described_class.reset!(sp)
      expect(File.exist?(sp)).to be false
      expect(File.exist?(backup)).to be true
      expect(backup).to match(/session\.json\.archived-\d{8}-\d{6}/)
      expect(described_class.reset!(sp)).to be_nil
    end
  end
end
