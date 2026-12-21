# spec/budget_spec.rb — v0.15.0 上下文预算：estimate_tokens 口径 / 重要性排序 / 逐级折叠 / 三格式一致
require "spec_helper"

RSpec.describe RubyFigmaBridge::DesignFormat do
  # 预算 fixture：离屏大子树 G（含 3 叶）、深层子树 D（含 1 叶）、可视区 TEXT、无 globalVars 干扰
  def budget_doc
    {
      "document" => {
        "id" => "0:1", "name" => "P", "type" => "CANVAS",
        "children" => [
          { "id" => "1:1", "name" => "T", "type" => "TEXT", "characters" => "Hi",
            "absoluteBoundingBox" => { "x" => 0, "y" => 0, "width" => 100, "height" => 20 } },
          { "id" => "1:2", "name" => "G", "type" => "FRAME",
            "absoluteBoundingBox" => { "x" => -500, "y" => -500, "width" => 100, "height" => 100 },
            "children" => [
              { "id" => "1:3", "name" => "Ga", "type" => "RECTANGLE" },
              { "id" => "1:4", "name" => "Gb", "type" => "RECTANGLE" },
              { "id" => "1:5", "name" => "Gc", "type" => "RECTANGLE" }
            ] },
          { "id" => "1:6", "name" => "D", "type" => "FRAME",
            "children" => [{ "id" => "1:7", "name" => "Da", "type" => "RECTANGLE" }] }
        ]
      }
    }
  end

  # 从 tree 文本的 folded: 区块提取被折叠节点 id
  def tree_folded_ids(text)
    text[/\nfolded:\n(?:  .*\n)*/].to_s.scan(/^  (\S+) depth=/).flatten.map { |s| s.split("|").first }
  end

  describe "estimate_tokens（近似口径，无 tiktoken）" do
    it "英文/ASCII ≈4 字符/token" do
      expect(described_class.estimate_tokens("abcd")).to eq(1)
      expect(described_class.estimate_tokens("Hello world")).to eq(3) # 11/4=2.75→3
    end

    it "CJK ≈1.5 字符/token（汉字/假名/全角标点都算）" do
      expect(described_class.estimate_tokens("你好世界")).to eq(3) # 4/1.5=2.67→3
      expect(described_class.estimate_tokens("，。！")).to eq(2)   # 3/1.5=2
    end

    it "中英混合分段计" do
      expect(described_class.estimate_tokens("Hello 你好")).to eq(3) # 6/4 + 2/1.5 = 2.83→3
      expect(described_class.estimate_tokens("标题按钮")).to eq(3)
    end

    it "空串/nil 为 0" do
      expect(described_class.estimate_tokens("")).to eq(0)
      expect(described_class.estimate_tokens(nil)).to eq(0)
    end
  end

  describe "importance_score 重要性排序（Aider PageRank 的领域规则版）" do
    it "TEXT > 图片/矢量 > 纯容器" do
      text = { "type" => "TEXT", "text" => "Hi" }
      media = { "type" => "RECTANGLE" }
      container = { "type" => "FRAME" }
      expect(described_class.importance_score(text)).to be > described_class.importance_score(media)
      expect(described_class.importance_score(media)).to be > described_class.importance_score(container)
    end

    it "离屏大块 < 可视区 TEXT（负坐标按草稿处理）" do
      off = { "type" => "FRAME", "box" => { "x" => -800, "y" => -600, "w" => 900, "h" => 900 } }
      txt = { "type" => "TEXT", "text" => "Hi", "box" => { "x" => 0, "y" => 0, "w" => 10, "h" => 10 } }
      expect(described_class.importance_score(off)).to be < described_class.importance_score(txt)
    end

    it "bbox 面积大 > 小（同在可视区）" do
      big = { "type" => "FRAME", "box" => { "x" => 0, "y" => 0, "w" => 800, "h" => 600 } }
      small = { "type" => "FRAME", "box" => { "x" => 0, "y" => 0, "w" => 20, "h" => 20 } }
      expect(described_class.importance_score(big)).to be > described_class.importance_score(small)
    end

    it "有样式负载 > 空容器" do
      styled = { "type" => "FRAME", "fills" => { "$ref" => "g1" } }
      expect(described_class.importance_score(styled)).to be > described_class.importance_score({ "type" => "FRAME" })
    end

    it "名字含交互关键词加权（中英）" do
      expect(described_class.importance_score({ "type" => "FRAME", "name" => "MainButton" }))
        .to be > described_class.importance_score({ "type" => "FRAME", "name" => "Group 7" })
      expect(described_class.importance_score({ "type" => "FRAME", "name" => "标题区" }))
        .to be > described_class.importance_score({ "type" => "FRAME", "name" => "区域7" })
    end

    it "深度浅 > 深" do
      node = { "type" => "FRAME" }
      expect(described_class.importance_score(node, depth: 0))
        .to be > described_class.importance_score(node, depth: 3)
    end

    it "子树分聚合：装着 TEXT 的容器 > 空容器" do
      with_text = { "type" => "FRAME", "children" => [{ "type" => "TEXT", "text" => "Hi" }] }
      expect(described_class.subtree_score(with_text))
        .to be > described_class.subtree_score({ "type" => "FRAME" })
    end
  end

  describe "装预算：逐级降级折叠" do
    it "budget=50 小预算强制折叠，最终输出仍 <60 tokens" do
      out = described_class.convert(budget_doc, format: "tree", budget: 50)
      expect(out).to include("[collapsed: G 1:2, 4 nodes]") # 离屏子树整支折为一行
      expect(out).not_to include("1:3|Ga")                  # 后代不再展开
      expect(described_class.estimate_tokens(out)).to be < 60
    end

    it "可视区 TEXT 内容优先保留（不被先折）" do
      out = described_class.convert(budget_doc, format: "tree", budget: 50)
      expect(out).to include("1:1|T|TEXT text=Hi")
    end

    it "折叠保留父引用：占位行含 id，folded 清单 id/name/depth 齐全可反向 fetch" do
      json = described_class.convert(budget_doc, format: "json", budget: 50)
      all_ids = %w[0:1 1:1 1:2 1:3 1:4 1:5 1:6 1:7]
      expect(json["folded"]).not_to be_empty
      json["folded"].each do |f|
        expect(f.keys).to contain_exactly("id", "name", "depth")
        expect(all_ids).to include(f["id"])
      end
      expect(json["budget"]["folded_count"]).to eq(json["folded"].size)
      # 每个被折叠 id 都能在输出里找到占位引用，供模型按需再 fetch 展开
      tree = described_class.convert(budget_doc, format: "tree", budget: 50)
      json["folded"].each { |f| expect(tree).to include(f["id"]) }
    end

    it "budget 充足 → strategy=full，正文与不带 budget 完全一致" do
      plain = described_class.convert(budget_doc, format: "tree")
      out = described_class.convert(budget_doc, format: "tree", budget: 10_000)
      expect(out).to include(plain)
      expect(out).to include("folded: (none)")
      expect(out).not_to include("[collapsed:")
      json = described_class.convert(budget_doc, format: "json", budget: 10_000)
      expect(json["budget"]["strategy"]).to eq("full")
      expect(json["folded"]).to eq([])
      expect(json["tree"]).to eq(JSON.parse(plain_json(budget_doc)))
    end

    it "json+budget 返回 Hash 带 budget 元数据；yaml/tree 文本前置 # budget 注释行" do
      json = described_class.convert(budget_doc, format: "json", budget: 50)
      expect(json).to be_a(Hash)
      expect(json["budget"].keys).to contain_exactly("limit", "estimated_tokens", "folded_count", "strategy")
      expect(json["budget"]["limit"]).to eq(50)
      %w[yaml tree].each do |f|
        out = described_class.convert(budget_doc, format: f, budget: 50)
        expect(out).to start_with("# budget: ")
        expect(out).to match(/# budget: \d+\/50 tokens, folded \d+ nodes/)
      end
    end

    it "三格式折叠一致生效：同一预算下都出现 collapsed 占位与 folded 清单" do
      json = described_class.convert(budget_doc, format: "json", budget: 50)
      yaml = described_class.convert(budget_doc, format: "yaml", budget: 50)
      tree = described_class.convert(budget_doc, format: "tree", budget: 50)
      expect(json["budget"]["folded_count"]).to be > 0
      expect(yaml).to include("collapsed: \"[collapsed: G 1:2, 4 nodes]")
      expect(yaml).to include("folded:")
      expect(tree).to include("[collapsed:")
      expect(tree).to include("folded:")
      # 离屏子树（阶段①）在三格式中都被折叠
      expect(json["folded"].map { |f| f["id"] }).to include("1:2")
      expect(yaml).to include("1:2")
      expect(tree_folded_ids(tree)).to include("1:2")
    end

    it "极端小预算触发 skeleton 骨架策略（只留 top 层 + 折叠清单）" do
      out = described_class.convert(budget_doc, format: "tree", budget: 10)
      expect(out).to include("(skeleton)")
      expect(out).to include("0:1|P|CANVAS")
      expect(out).not_to include("1:7|Da")
    end

    it "budget 非法（0/负数/非数字）报错" do
      [0, -5, "abc", true].each do |b|
        expect { described_class.convert(budget_doc, format: "tree", budget: b) }
          .to raise_error(RubyFigmaBridge::DesignFormat::Error, /budget/)
      end
    end

    it "budget 下未知 format 仍报错" do
      expect { described_class.convert(budget_doc, format: "xml", budget: 50) }
        .to raise_error(RubyFigmaBridge::DesignFormat::Error, /format/)
    end
  end

  def plain_json(doc)
    described_class.convert(doc, format: "json")
  end
end
