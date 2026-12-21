# spec/design_format_spec.rb — REST 节点树 → 省 token 输出（yaml/tree/json + globalVars 去重）
require "spec_helper"

RSpec.describe RubyFigmaBridge::DesignFormat do
  # 模拟 Figma REST /v1/files/:key/nodes 响应：两个子节点共享同一 fills
  let(:nodes_response) do
    fill = [{ "type" => "SOLID", "color" => { "r" => 0.2, "g" => 0.4, "b" => 0.8 } }]
    {
      "nodes" => {
        "1:2" => {
          "document" => {
            "id" => "1:2", "name" => "Card", "type" => "FRAME",
            "layoutMode" => "HORIZONTAL", "itemSpacing" => 8,
            "primaryAxisAlignItems" => "CENTER",
            "absoluteBoundingBox" => { "x" => 10.4, "y" => 20.9, "width" => 320.0, "height" => 80.0 },
            "scrollBehavior" => "SCROLLS", # 应被剥离
            "children" => [
              { "id" => "1:3", "name" => "Avatar", "type" => "ELLIPSE", "fills" => fill,
                "cornerRadius" => 999 },
              { "id" => "1:4", "name" => "Title", "type" => "TEXT", "fills" => fill,
                "characters" => "Hello", "style" => { "fontFamily" => "Inter", "fontSize" => 14 } }
            ]
          }
        }
      }
    }
  end

  describe "结构简化" do
    it "映射 CSS 习惯名与枚举值" do
      yaml = described_class.convert(nodes_response, format: "yaml")
      expect(yaml).to include("flexDirection: row")
      expect(yaml).to include("gap: 8")
      expect(yaml).to include("justifyContent: center")
      expect(yaml).not_to include("scrollBehavior")
    end

    it "boundingBox 压缩为取整短键" do
      json = JSON.parse(described_class.convert(nodes_response, format: "json"))
      root = json["tree"] || json
      expect(root["box"]).to eq("x" => 10, "y" => 21, "w" => 320, "h" => 80)
    end

    it "四角一致的 rectangleCornerRadii 退化为标量" do
      node = { "id" => "2:1", "type" => "RECTANGLE", "rectangleCornerRadii" => [4, 4, 4, 4] }
      json = JSON.parse(described_class.convert(node, format: "json"))
      expect(json["borderRadius"]).to eq(4)
    end
  end

  describe "globalVars 去重" do
    it "重复样式抽引用，json/yaml 带 globalVars 块" do
      json = JSON.parse(described_class.convert(nodes_response, format: "json"))
      root = json["tree"] || json
      refs = root["children"].map { |c| c["fills"] }
      expect(json["globalVars"].size).to eq(2) # fills 与 font 各一条
      expect(refs.map { |r| r["$ref"] }.uniq.size).to eq(1) # 两个子节点共享同一条 fills
    end
  end

  describe "tree 格式" do
    it "位置编码行 + 全局样式表" do
      tree = described_class.convert(nodes_response, format: "tree")
      expect(tree).to match(/^g1 = \[\{"type":"SOLID"/)
      expect(tree).to include("1:2|Card|FRAME dir=row gap=8 jc=center")
      expect(tree).to include("1:3|Avatar|ELLIPSE")
      expect(tree).to include("fill=g1")
    end
  end

  describe "预算兼容（v0.15.0，详见 spec/budget_spec.rb）" do
    it "budget: nil 与不传 budget 输出逐字节一致" do
      %w[json yaml tree].each do |f|
        expect(described_class.convert(nodes_response, format: f, budget: nil))
          .to eq(described_class.convert(nodes_response, format: f))
      end
    end
  end

  describe "输入与错误" do
    it "接受裸 document 节点" do
      doc = nodes_response["nodes"]["1:2"]["document"]
      expect { described_class.convert(doc, format: "yaml") }.not_to raise_error
    end

    it "未知 format 报错" do
      expect { described_class.convert({}, format: "xml") }
        .to raise_error(RubyFigmaBridge::DesignFormat::Error, /format/)
    end
  end
end
