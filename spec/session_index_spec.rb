# spec/session_index_spec.rb — v0.16.0 多节点会话索引（SessionState 扩展）
# 覆盖：session_path 等路径纯函数、索引 upsert/remove/损坏重建、resolve 七级优先级每级一例、
#       save 自动登记（sessions 布局）与 legacy 路径不动索引、migrate! 幂等、rounds 目录 node-safe。
require "spec_helper"
require "tmpdir"
require "fileutils"
require "json"

RSpec.describe RubyFigmaBridge::SessionState do
  around { |ex| Dir.mktmpdir { |tmp| @tmp = tmp; ex.run } }

  def base
    File.join(@tmp, ".ruby-figma-bridge")
  end

  def legacy
    File.join(base, "session.json")
  end

  def idx_path
    File.join(base, "sessions", "index.json")
  end

  def idx
    JSON.parse(File.read(idx_path))
  end

  # 建一个 sessions/ 布局会话（save 自动登记索引）
  def make_session(url:, goal:, phase: nil)
    p = RubyFigmaBridge.parse_figma_url(url)
    path = described_class.session_path(base, p.file_key, p.node_id)
    st = described_class.init(url: url, goal: goal, path: path)
    st.set_phase(phase) if phase
    st
  end

  URL12 = "https://www.figma.com/design/KEY/F?node-id=1-2".freeze
  URL34 = "https://www.figma.com/design/KEY/F?node-id=3-4".freeze

  describe "路径纯函数" do
    it "session_path：<file_key>__<node-safe>.json；node nil 用 file；node 冒号转连字符" do
      expect(described_class.session_path(base, "KEY", "1:2")).to eq(File.join(base, "sessions", "KEY__1-2.json"))
      expect(described_class.session_path(base, "KEY", nil)).to eq(File.join(base, "sessions", "KEY__file.json"))
      expect(described_class.session_path(base, "KEY", "123:4567")).to eq(File.join(base, "sessions", "KEY__123-4567.json"))
      expect(described_class.session_path(base, nil, nil)).to eq(File.join(base, "sessions", "unknown__file.json"))
    end

    it "node_safe / normalize_node 互逆归一化" do
      expect(described_class.node_safe("1:2")).to eq("1-2")
      expect(described_class.node_safe(nil)).to eq("file")
      expect(described_class.normalize_node("1-2")).to eq("1:2")
      expect(described_class.normalize_node("1:2")).to eq("1:2")
      expect(described_class.normalize_node("")).to be_nil
    end

    it "identity_from_path 从文件名反推 file_key/node_id（file → nil）" do
      expect(described_class.identity_from_path(File.join(base, "sessions", "KEY__1-2.json"))).to eq(["KEY", "1:2"])
      expect(described_class.identity_from_path(File.join(base, "sessions", "KEY__file.json"))).to eq(["KEY", nil])
    end

    it "sessions_layout? 区分新布局与 legacy 路径" do
      expect(described_class.sessions_layout?(File.join(base, "sessions", "KEY__1-2.json"))).to be true
      expect(described_class.sessions_layout?(legacy)).to be false
    end

    it "rounds_dir：sessions 布局含 <node-safe>/ 子目录；legacy 保持旧路径行为" do
      sp = described_class.session_path(base, "KEY", "1:2")
      expect(described_class.rounds_dir(sp, "1:2", 3)).to eq(File.join(base, "rounds", "1-2", "round-3"))
      expect(described_class.rounds_dir(sp, nil, 1)).to eq(File.join(base, "rounds", "file", "round-1"))
      expect(described_class.rounds_dir(legacy, "1:2", 2)).to eq(File.join(base, "rounds", "round-2"))
    end
  end

  describe "索引 upsert / remove / 损坏重建" do
    it "save 在 sessions/ 布局自动登记索引；phase/goal/updated_at 随后续 save 同步" do
      st = make_session(url: URL12, goal: "还原首页")
      expect(File.exist?(idx_path)).to be true
      e = idx["sessions"].first
      expect(idx["version"]).to eq(1)
      expect(e["path"]).to eq(File.join(base, "sessions", "KEY__1-2.json"))
      expect(e["file_key"]).to eq("KEY")
      expect(e["node_id"]).to eq("1:2")
      expect(e["goal"]).to eq("还原首页")
      expect(e["phase"]).to eq("brief")
      expect(idx["default"]).to eq(e["path"])
      st.set_phase("diff")
      expect(idx["sessions"].first["phase"]).to eq("diff")
      expect(idx["sessions"].first["updated_at"]).to be_a(String)
    end

    it "legacy 路径 save 完全不动索引（旧行为逐字节不变）" do
      described_class.init(url: URL12, goal: "g", path: legacy)
      expect(File.exist?(idx_path)).to be false
      expect(Dir.exist?(File.join(base, "sessions"))).to be false
    end

    it "index_upsert! 首条自动成为 default；后续条目不抢 default；重复 upsert 只更新不追加" do
      make_session(url: URL12, goal: "A")
      make_session(url: URL34, goal: "B")
      expect(idx["sessions"].length).to eq(2)
      expect(idx["default"]).to end_with("KEY__1-2.json")
      described_class.index_upsert!({ "path" => described_class.session_path(base, "KEY", "1:2"),
                                      "file_key" => "KEY", "node_id" => "1:2",
                                      "goal" => "A 改名", "phase" => "verify", "updated_at" => "x" }, base)
      expect(idx["sessions"].length).to eq(2)
      expect(idx["sessions"].first["goal"]).to eq("A 改名")
      expect(idx["sessions"].first["phase"]).to eq("verify")
    end

    it "index_remove! 删条目；default 被删时顺延给 updated_at 最新的一条" do
      s1 = make_session(url: URL12, goal: "A")
      s2 = make_session(url: URL34, goal: "B")
      # 让 B 更新一些，确保顺延确定性
      sleep 0.01
      s2.save
      expect(idx["default"]).to eq(s1.path)
      described_class.index_remove!(s1.path, base)
      expect(idx["sessions"].map { |s| s["node_id"] }).to eq(["3:4"])
      expect(idx["default"]).to eq(s2.path)
      # 移除不存在的条目：幂等无副作用
      described_class.index_remove!(s1.path, base)
      expect(idx["sessions"].length).to eq(1)
    end

    it "索引损坏：备份 index.json.corrupt-<ts> 并按 sessions/ 目录扫描重建，绝不静默丢条目" do
      make_session(url: URL12, goal: "A")
      make_session(url: URL34, goal: "B")
      File.write(idx_path, "{ broken")
      loaded = nil
      expect { loaded = described_class.index_load(base) }.to output(/索引损坏/).to_stderr
      expect(Dir.children(File.join(base, "sessions")).grep(/index\.json\.corrupt-/).length).to eq(1)
      expect(loaded["sessions"].map { |s| s["node_id"] }.sort).to eq(["1:2", "3:4"])
      expect(loaded["default"]).to end_with(".json")
      # 重建结果已落盘，后续 upsert 正常合并
      described_class.index_upsert!({ "path" => described_class.session_path(base, "KEY2", "9:9"),
                                      "file_key" => "KEY2", "node_id" => "9:9" }, base)
      expect(idx["sessions"].length).to eq(3)
    end

    it "index_load 无索引文件返回 nil（区别于空索引）" do
      expect(described_class.index_load(base)).to be_nil
    end
  end

  describe "resolve 七级优先级" do
    it "① --session 显式路径最高优先（哪怕索引里另有会话）" do
      make_session(url: URL12, goal: "A")
      expect(described_class.resolve(explicit: "/custom/x.json", url: URL12, node: "1-2", base_dir: base))
        .to eq("/custom/x.json")
    end

    it "② url 精确命中索引（default 指向别处也让位）" do
      make_session(url: URL12, goal: "A")
      make_session(url: URL34, goal: "B")
      expect(idx["default"]).to end_with("KEY__1-2.json")
      expect(described_class.resolve(url: URL34, base_dir: base)).to end_with("KEY__3-4.json")
      # 非法 URL 容忍：不炸，继续走 ④/⑤ 兜底
      expect(described_class.resolve(url: "not-a-url", base_dir: base)).to end_with("KEY__1-2.json")
    end

    it "③ --node 选择既有会话（1-2 与 1:2 等价）" do
      make_session(url: URL12, goal: "A")
      make_session(url: URL34, goal: "B")
      expect(described_class.resolve(node: "3-4", base_dir: base)).to end_with("KEY__3-4.json")
      expect(described_class.resolve(node: "3:4", base_dir: base)).to end_with("KEY__3-4.json")
    end

    it "③ 同 node 多会话时用 default 的 file_key 收窄" do
      described_class.index_upsert!({ "path" => "a/s/A__1-2.json", "file_key" => "A", "node_id" => "1:2",
                                      "phase" => "brief", "updated_at" => "1" }, base)
      described_class.index_upsert!({ "path" => "a/s/B__1-2.json", "file_key" => "B", "node_id" => "1:2",
                                      "phase" => "brief", "updated_at" => "2" }, base)
      # default 是第一条（A）
      expect(described_class.resolve(node: "1-2", base_dir: base)).to eq("a/s/A__1-2.json")
    end

    it "④ 索引只有一条 → 直接用它（无 warn）" do
      s = make_session(url: URL12, goal: "A")
      expect(described_class.resolve(base_dir: base)).to eq(s.path)
    end

    it "⑤ 多条 → default 指向的，stderr warn 列候选并提示 --node" do
      s1 = make_session(url: URL12, goal: "A")
      make_session(url: URL34, goal: "B")
      out = nil
      expect { out = described_class.resolve(base_dir: base) }.to output(/个会话.*--node=1-2/).to_stderr
      expect(out).to eq(s1.path)
      # quiet: true 抑制提示（--all 内部探测用）
      expect { described_class.resolve(base_dir: base, quiet: true) }.not_to output.to_stderr
    end

    it "⑥ 无索引但 legacy session.json 存在 → 返回它并 warn 建议 --migrate" do
      described_class.init(url: URL12, goal: "g", path: legacy)
      out = nil
      expect { out = described_class.resolve(base_dir: base) }.to output(/state --migrate=true/).to_stderr
      expect(out).to eq(legacy)
    end

    it "⑦ 什么都没有 → nil" do
      expect(described_class.resolve(base_dir: base)).to be_nil
    end
  end

  describe "migrate!" do
    it "legacy → sessions/ 改名迁入 + 索引登记，原文件归档 .migrated-<ts>；幂等" do
      described_class.init(url: URL12, goal: "还原首页", path: legacy)
      target = described_class.migrate!(base)
      expect(target).to eq(File.join(base, "sessions", "KEY__1-2.json"))
      expect(File.exist?(target)).to be true
      expect(File.exist?(legacy)).to be false
      archives = Dir.children(base).grep(/session\.json\.migrated-\d{8}-\d{6}/)
      expect(archives.length).to eq(1)
      expect(JSON.parse(File.read(target))["goal"]).to eq("还原首页")
      expect(idx["default"]).to eq(target)
      expect(idx["sessions"].first["node_id"]).to eq("1:2")
      # 幂等：再迁移返回 nil，索引不变
      expect(described_class.migrate!(base)).to be_nil
      expect(idx["sessions"].length).to eq(1)
    end

    it "无 file_key 的 legacy（非 Figma 链接）以 unknown 命名迁入，不阻断" do
      described_class.init(url: "not-a-url", goal: "g", path: legacy)
      target = described_class.migrate!(base)
      expect(target).to eq(File.join(base, "sessions", "unknown__file.json"))
      expect(File.exist?(target)).to be true
    end

    it "目标会话已存在：保留既有会话不覆盖，legacy 仍归档并 warn" do
      described_class.init(url: URL12, goal: "旧文件", path: legacy)
      make_session(url: URL12, goal: "既有会话")
      expect { described_class.migrate!(base) }.to output(/保留既有会话/).to_stderr
      expect(JSON.parse(File.read(File.join(base, "sessions", "KEY__1-2.json")))["goal"]).to eq("既有会话")
      expect(idx["sessions"].find { |s| s["path"].end_with?("KEY__1-2.json") }["goal"]).to eq("既有会话")
      expect(File.exist?(legacy)).to be false
    end
  end

  describe "new_session_path（init 类动作的目标路径）" do
    it "url 可解析 → sessions 布局；非法/无 url → legacy 单文件（旧行为）" do
      expect(described_class.new_session_path(base, url: URL12)).to end_with(File.join("sessions", "KEY__1-2.json"))
      expect(described_class.new_session_path(base, url: "not-a-url")).to eq(legacy)
      expect(described_class.new_session_path(base)).to eq(legacy)
    end

    it "--node 命中既有会话；不存在则用 default 的 file_key 新建" do
      make_session(url: URL12, goal: "A")
      expect(described_class.new_session_path(base, node: "1-2")).to end_with("KEY__1-2.json")
      expect(described_class.new_session_path(base, node: "5-6")).to end_with("KEY__5-6.json")
    end
  end
end
