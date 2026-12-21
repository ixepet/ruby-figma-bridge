# spec/figma_fetch_spec.rb — figma-fetch 的纯函数部分（ARGS 合并 / target 解析 / what 分发 / download 流程）
# require 脚本不会触发 main（CLI 守卫在 spec 进程里不成立），全程不发真实网络。
require "spec_helper"
require "tmpdir"
require "fileutils"
require_relative "../scripts/figma-fetch"

# 假 RestClient：记录调用，返回预置数据
class FakeFetchRest
  attr_reader :calls, :downloads

  def initialize(data = { "ok" => true })
    @data = data
    @calls = []
    @downloads = []
  end

  def file_nodes(key, ids:, depth: nil)
    @calls << [:file_nodes, key, ids, depth]
    @data
  end

  def file_meta(key, depth:, branches:)
    @calls << [:file_meta, key, depth, branches]
    @data
  end

  def styles(key)
    @calls << [:styles, key]
    @data
  end

  def components(key)
    @calls << [:components, key]
    @data
  end

  def variables(key)
    @calls << [:variables, key]
    @data
  end

  def images(key, ids:, format:, scale:)
    @calls << [:images, key, ids, format, scale]
    @data
  end

  def download_to(url, dir, name)
    @downloads << [url, dir, name]
    path = File.join(dir, name)
    File.write(path, "x")
    path
  end
end

RSpec.describe "FigmaFetch (scripts/figma-fetch.rb)" do
  def fetch_args(overrides = {})
    ARGS.merge(overrides)
  end

  describe "FigmaFetch.target（URL + 覆盖旗标合并）" do
    it "从 URL 解析 file_key 与 node_id（- 转 :）" do
      expect(FigmaFetch.target(url: "https://www.figma.com/design/KEY/F?node-id=1-2",
                               file_key: "", node_id: ""))
        .to eq(file_key: "KEY", node_id: "1:2")
    end

    it "--node_id 覆盖 URL 解析结果，且同样归一化 -" do
      expect(FigmaFetch.target(url: "https://www.figma.com/design/KEY/F?node-id=1-2",
                               file_key: "", node_id: "5-6"))
        .to eq(file_key: "KEY", node_id: "5:6")
    end

    it "--file_key 非空则忽略 URL（默认占位 URL 也能跑）" do
      expect(FigmaFetch.target(url: ARGS["url"], file_key: "ABC", node_id: ""))
        .to eq(file_key: "ABC", node_id: nil)
    end

    it "URL 缺 node-id 时不报错（meta/styles 等文件级 what 可用）" do
      expect(FigmaFetch.target(url: "https://www.figma.com/design/KEY/F",
                               file_key: "", node_id: ""))
        .to eq(file_key: "KEY", node_id: nil)
    end

    it "make 链接走 resolve_target 默认节点 0:1" do
      expect(FigmaFetch.target(url: "https://www.figma.com/make/MK/App",
                               file_key: "", node_id: ""))
        .to eq(file_key: "MK", node_id: "0:1")
    end

    it "非法 URL 抛 ArgumentError" do
      expect { FigmaFetch.target(url: "https://example.com/x", file_key: "", node_id: "") }
        .to raise_error(ArgumentError)
    end
  end

  describe "FigmaFetch.split_ids" do
    it "逗号分隔并去空白" do
      expect(FigmaFetch.split_ids("1:2, 3:4")).to eq(["1:2", "3:4"])
    end

    it "空值返回 []" do
      expect(FigmaFetch.split_ids("")).to eq([])
      expect(FigmaFetch.split_ids(nil)).to eq([])
    end
  end

  describe "FigmaFetch.dispatch（what 分发）" do
    let(:tgt) { { file_key: "K", node_id: "1:2" } }

    it "默认 nodes：用 target 的 node_id 作 ids" do
      fake = FakeFetchRest.new
      FigmaFetch.dispatch(fake, tgt, fetch_args)
      expect(fake.calls).to eq([[:file_nodes, "K", ["1:2"], nil]])
    end

    it "--ids 覆盖 node_id，--depth 透传" do
      fake = FakeFetchRest.new
      FigmaFetch.dispatch(fake, tgt, fetch_args("ids" => "9:9,8:8", "depth" => 2))
      expect(fake.calls).to eq([[:file_nodes, "K", ["9:9", "8:8"], 2]])
    end

    it "meta 透传 depth/branches" do
      fake = FakeFetchRest.new
      FigmaFetch.dispatch(fake, tgt, fetch_args("what" => "meta", "depth" => 1, "branches" => true))
      expect(fake.calls).to eq([[:file_meta, "K", 1, true]])
    end

    it "styles/components/variables 只需 file_key" do
      fake = FakeFetchRest.new
      %w[styles components variables].each do |w|
        FigmaFetch.dispatch(fake, tgt, fetch_args("what" => w))
      end
      expect(fake.calls).to eq([[:styles, "K"], [:components, "K"], [:variables, "K"]])
    end

    it "images 带 format/scale 默认值" do
      fake = FakeFetchRest.new
      FigmaFetch.dispatch(fake, tgt, fetch_args("what" => "images"))
      expect(fake.calls).to eq([[:images, "K", ["1:2"], "png", 1]])
    end

    it "未知 what 抛 ArgumentError" do
      expect { FigmaFetch.dispatch(FakeFetchRest.new, tgt, fetch_args("what" => "magic")) }
        .to raise_error(ArgumentError, /未知 --what/)
    end

    it "nodes 无可用节点 ID 时抛 ArgumentError" do
      expect {
        FigmaFetch.dispatch(FakeFetchRest.new, { file_key: "K", node_id: nil }, fetch_args)
      }.to raise_error(ArgumentError, /node-id/)
    end
  end

  describe "ARGS 合并（Args.parse 覆盖默认值）" do
    it "位置参数进 url，旗标按类型 coerce" do
      argv = ["https://www.figma.com/design/KEY/F?node-id=3-3",
              "--what=images", "--scale=2", "--download", "--out_dir=/tmp/x", "--depth=1"]
      merged = ARGS.merge(RubyFigmaBridge::Args.parse(argv))
      expect(merged["url"]).to eq("https://www.figma.com/design/KEY/F?node-id=3-3")
      expect(merged["what"]).to eq("images")
      expect(merged["scale"]).to eq(2)
      expect(merged["depth"]).to eq(1)
      expect(merged["download"]).to eq(true)
      expect(merged["out_dir"]).to eq("/tmp/x")
    end
  end

  describe "FigmaFetch.render_urls / safe_name / truthy?" do
    it "提取 images 映射" do
      data = { "err" => nil, "images" => { "1:2" => "https://s3/a.png" } }
      expect(FigmaFetch.render_urls(data)).to eq("1:2" => "https://s3/a.png")
    end

    it "响应缺 images 抛 RestError" do
      expect { FigmaFetch.render_urls({ "err" => "bad ids" }) }
        .to raise_error(RubyFigmaBridge::RestError, /images/)
    end

    it "safe_name 把冒号等换成连字符" do
      expect(FigmaFetch.safe_name("1:2")).to eq("1-2")
      expect(FigmaFetch.safe_name("I12a:45/67")).to eq("I12a-45-67")
    end

    it "truthy? 认布尔/数字/字符串多种 true 写法" do
      expect([true, 1, "true", "TRUE", "1", "yes"].map { |v| FigmaFetch.truthy?(v) })
        .to all(be(true))
      expect([false, nil, "", "false", 0].map { |v| FigmaFetch.truthy?(v) })
        .to all(be(false))
    end
  end

  describe "FigmaFetch.main（注入假 client）" do
    # 预算化 fixture：离屏大子树 G（含 3 叶）+ 深层子树 D，budget=50 时必然触发折叠（同 budget_spec.rb）
    def budget_doc
      {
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
    end

    around(:each) do |ex|
      @dir = Dir.mktmpdir
      begin
        ex.run
      ensure
        FileUtils.remove_entry(@dir)
      end
    end

    it "--out 写 JSON 文件" do
      out = File.join(@dir, "nodes.json")
      fake = FakeFetchRest.new({ "nodes" => [{ "id" => "1:2" }] })
      args = fetch_args("file_key" => "K", "node_id" => "1:2", "out" => out)
      FigmaFetch.main(args, client: fake)
      expect(JSON.parse(File.read(out))).to eq("nodes" => [{ "id" => "1:2" }])
      expect(fake.calls.first[0]).to eq(:file_nodes)
    end

    it "what=images + download=true：渲染图逐个下载到 out_dir，跳过空 URL" do
      fake = FakeFetchRest.new({ "err" => nil, "images" => { "1:2" => "https://s3/a.png", "3:4" => nil } })
      args = fetch_args("file_key" => "K", "node_id" => "1:2", "what" => "images",
                        "download" => true, "out_dir" => @dir, "out" => File.join(@dir, "images.json"))
      FigmaFetch.main(args, client: fake)
      expect(fake.downloads).to eq([["https://s3/a.png", @dir, "1-2.png"]])
      expect(File.exist?(File.join(@dir, "1-2.png"))).to be(true)
    end

    it "download=true 但 what=nodes 时不下载" do
      fake = FakeFetchRest.new
      args = fetch_args("file_key" => "K", "node_id" => "1:2", "download" => true,
                        "out" => File.join(@dir, "nodes.json"))
      FigmaFetch.main(args, client: fake)
      expect(fake.downloads).to be_empty
    end

    it "--output_format=tree：what=nodes 输出 DesignFormat 位置编码文本" do
      doc = { "nodes" => { "1:2" => { "document" => { "id" => "1:2", "name" => "F", "type" => "FRAME",
                                                      "layoutMode" => "VERTICAL" } } } }
      out = File.join(@dir, "nodes.txt")
      FigmaFetch.main(fetch_args("file_key" => "K", "node_id" => "1:2", "out" => out,
                                 "output_format" => "tree"), client: FakeFetchRest.new(doc))
      expect(File.read(out)).to include("1:2|F|FRAME dir=column")
    end

    it "--budget 默认 nil，--budget=2000 解析为整数" do
      expect(ARGS["budget"]).to be_nil
      expect(RubyFigmaBridge::Args.parse(["--budget=2000"])["budget"]).to eq(2000)
    end

    it "--budget + json：输出 DesignFormat 预算化结构，含 budget/folded 元数据" do
      doc = { "nodes" => { "0:1" => { "document" => budget_doc } } }
      out = File.join(@dir, "budget.json")
      FigmaFetch.main(fetch_args("file_key" => "K", "node_id" => "0:1", "out" => out,
                                 "output_format" => "json", "budget" => 50),
                      client: FakeFetchRest.new(doc))
      parsed = JSON.parse(File.read(out))
      expect(parsed["budget"]["limit"]).to eq(50)
      expect(parsed["budget"]["folded_count"]).to be > 0
      expect(parsed["folded"].map { |f| f["id"] }).to include("1:2")
    end

    it "--budget + tree：文本前置 # budget 注释行并折叠离屏子树" do
      doc = { "nodes" => { "0:1" => { "document" => budget_doc } } }
      out = File.join(@dir, "budget.txt")
      FigmaFetch.main(fetch_args("file_key" => "K", "node_id" => "0:1", "out" => out,
                                 "output_format" => "tree", "budget" => 50),
                      client: FakeFetchRest.new(doc))
      text = File.read(out)
      expect(text).to start_with("# budget: ")
      expect(text).to include("[collapsed: G 1:2, 4 nodes]")
    end

    it "不带 budget 的 json 输出仍是原始 REST 响应（不受 v0.15.0 影响）" do
      raw = { "nodes" => [{ "id" => "1:2", "scrollBehavior" => "SCROLLS" }] }
      out = File.join(@dir, "nodes2.json")
      FigmaFetch.main(fetch_args("file_key" => "K", "node_id" => "1:2", "out" => out),
                      client: FakeFetchRest.new(raw))
      expect(JSON.parse(File.read(out))).to eq(raw)
    end

    it "--output_format=yaml：CSS 对齐属性名；what=meta 不受影响仍是 JSON" do
      doc = { "nodes" => { "1:2" => { "document" => { "id" => "1:2", "name" => "F", "type" => "FRAME",
                                                      "layoutMode" => "HORIZONTAL" } } } }
      out = File.join(@dir, "nodes.yaml")
      FigmaFetch.main(fetch_args("file_key" => "K", "node_id" => "1:2", "out" => out,
                                 "output_format" => "yaml"), client: FakeFetchRest.new(doc))
      expect(File.read(out)).to include("flexDirection: row")

      meta_out = File.join(@dir, "meta.json")
      FigmaFetch.main(fetch_args("file_key" => "K", "what" => "meta", "out" => meta_out,
                                 "output_format" => "yaml"), client: FakeFetchRest.new({ "name" => "F" }))
      expect(JSON.parse(File.read(meta_out))).to eq("name" => "F")
    end
  end
end
