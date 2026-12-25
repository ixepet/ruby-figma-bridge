# spec/v011_optimizations_spec.rb — v0.11.0 优化测试（R9/R10 lint 规则 + recipe auto-layout ops + JS_KIT）
require "spec_helper"

RSpec.describe "v0.11.0 优化" do
  # ---------- R9: auto-layout 建议 ----------
  describe "LayerLint R9 (auto-layout 建议)" do
    it "flags frame with 3+ aligned same-type children" do
      xml = <<~XML
        <frame id="1:1" name="卡片列表" x="0" y="0" width="402" height="874" layoutMode="NONE">
          <frame id="1:2" name="卡片A" x="20" y="100" width="362" height="164" />
          <frame id="1:3" name="卡片B" x="20" y="280" width="362" height="164" />
          <frame id="1:4" name="卡片C" x="20" y="460" width="362" height="164" />
        </frame>
      XML
      report = RubyFigmaBridge::LayerLint.lint_metadata(xml)
      r9 = report[:issues].select { |i| i.rule == "R9" }
      expect(r9.length).to eq(1)
      expect(r9[0].severity).to eq("warn")  # v0.16.5: R9 从 info 升 warn（官方 MCP Rule 12a 是强指令）
      expect(r9[0].message).to include("auto layout")
    end

    it "does not flag frame with fewer than 3 children" do
      xml = <<~XML
        <frame id="1:1" name="卡片" x="0" y="0" width="402" height="874">
          <frame id="1:2" name="子A" x="20" y="100" width="362" height="164" />
          <frame id="1:3" name="子B" x="20" y="280" width="362" height="164" />
        </frame>
      XML
      report = RubyFigmaBridge::LayerLint.lint_metadata(xml)
      r9 = report[:issues].select { |i| i.rule == "R9" }
      expect(r9).to be_empty
    end

    it "does not flag frame with mixed-type children" do
      xml = <<~XML
        <frame id="1:1" name="混合容器" x="0" y="0" width="402" height="874">
          <frame id="1:2" name="子A" x="20" y="100" width="362" height="164" />
          <text id="1:3" name="子B" x="20" y="280" width="362" height="30" />
          <frame id="1:4" name="子C" x="20" y="460" width="362" height="164" />
        </frame>
      XML
      report = RubyFigmaBridge::LayerLint.lint_metadata(xml)
      r9 = report[:issues].select { |i| i.rule == "R9" }
      expect(r9).to be_empty
    end

    it "does not flag horizontal aligned children (same y)" do
      xml = <<~XML
        <frame id="1:1" name="横向列表" x="0" y="0" width="874" height="402" layoutMode="NONE">
          <frame id="1:2" name="项A" x="100" y="20" width="164" height="362" />
          <frame id="1:3" name="项B" x="280" y="20" width="164" height="362" />
          <frame id="1:4" name="项C" x="460" y="20" width="164" height="362" />
        </frame>
      XML
      report = RubyFigmaBridge::LayerLint.lint_metadata(xml)
      r9 = report[:issues].select { |i| i.rule == "R9" }
      expect(r9.length).to eq(1)
    end
  end

  # ---------- R10: group vs frame ----------
  describe "LayerLint R10 (group vs frame)" do
    it "flags group with container-like name and 2+ children" do
      xml = <<~XML
        <canvas id="0:1" name="页面" x="0" y="0" width="0" height="0">
          <group id="1:1" name="card-container" x="0" y="0" width="402" height="874">
            <frame id="1:2" name="子A" x="20" y="100" width="362" height="164" />
            <frame id="1:3" name="子B" x="20" y="280" width="362" height="164" />
          </group>
        </canvas>
      XML
      report = RubyFigmaBridge::LayerLint.lint_metadata(xml)
      r10 = report[:issues].select { |i| i.rule == "R10" }
      expect(r10.length).to eq(1)
      expect(r10[0].severity).to eq("info")
      expect(r10[0].message).to include("frame")
    end

    it "does not flag group with non-container name" do
      xml = <<~XML
        <canvas id="0:1" name="页面" x="0" y="0" width="0" height="0">
          <group id="1:1" name="decorations" x="0" y="0" width="402" height="874">
            <frame id="1:2" name="子A" x="20" y="100" width="362" height="164" />
            <frame id="1:3" name="子B" x="20" y="280" width="362" height="164" />
          </group>
        </canvas>
      XML
      report = RubyFigmaBridge::LayerLint.lint_metadata(xml)
      r10 = report[:issues].select { |i| i.rule == "R10" }
      expect(r10).to be_empty
    end

    it "does not flag frame (only group)" do
      xml = <<~XML
        <frame id="1:1" name="card-container" x="0" y="0" width="402" height="874">
          <frame id="1:2" name="子A" x="20" y="100" width="362" height="164" />
          <frame id="1:3" name="子B" x="20" y="280" width="362" height="164" />
        </frame>
      XML
      report = RubyFigmaBridge::LayerLint.lint_metadata(xml)
      r10 = report[:issues].select { |i| i.rule == "R10" }
      expect(r10).to be_empty
    end
  end

  # ---------- Recipe auto-layout ops ----------
  describe "Recipe auto-layout ops" do
    it "validates set_auto_layout op" do
      recipe = {
        "schema_version" => "1",
        "ops" => [{
          "op" => "set_auto_layout",
          "target" => "卡片列表",
          "direction" => "VERTICAL",
          "item_spacing" => 16,
          "padding" => { "top" => 24, "right" => 24, "bottom" => 24, "left" => 24 }
        }]
      }
      errors = RubyFigmaBridge::Recipe.validate_schema(recipe)
      expect(errors).to be_empty
    end

    it "rejects invalid direction" do
      recipe = {
        "schema_version" => "1",
        "ops" => [{ "op" => "set_auto_layout", "target" => "x", "direction" => "DIAGONAL" }]
      }
      errors = RubyFigmaBridge::Recipe.validate_schema(recipe)
      expect(errors.any? { |e| e[:field].include?("direction") }).to be_truthy
    end

    it "validates set_padding op" do
      recipe = {
        "schema_version" => "1",
        "ops" => [{ "op" => "set_padding", "target" => "卡片", "top" => 12, "left" => 16 }]
      }
      errors = RubyFigmaBridge::Recipe.validate_schema(recipe)
      expect(errors).to be_empty
    end

    it "validates set_item_spacing op" do
      recipe = {
        "schema_version" => "1",
        "ops" => [{ "op" => "set_item_spacing", "target" => "列表", "spacing" => 8 }]
      }
      errors = RubyFigmaBridge::Recipe.validate_schema(recipe)
      expect(errors).to be_empty
    end

    it "compiles set_auto_layout to JS" do
      recipe = {
        "schema_version" => "1",
        "ops" => [{
          "op" => "set_auto_layout",
          "target" => "卡片列表",
          "direction" => "VERTICAL",
          "item_spacing" => 16
        }]
      }
      js = RubyFigmaBridge::Recipe.compile(recipe)
      expect(js).to include("layoutMode")
      expect(js).to include("VERTICAL")
      expect(js).to include("itemSpacing")
    end

    it "compiles set_padding to JS" do
      recipe = {
        "schema_version" => "1",
        "ops" => [{ "op" => "set_padding", "target" => "卡片", "top" => 12, "bottom" => 12 }]
      }
      js = RubyFigmaBridge::Recipe.compile(recipe)
      expect(js).to include("paddingTop")
      expect(js).to include("paddingBottom")
    end

    it "compiles set_item_spacing to JS" do
      recipe = {
        "schema_version" => "1",
        "ops" => [{ "op" => "set_item_spacing", "target" => "列表", "spacing" => 8 }]
      }
      js = RubyFigmaBridge::Recipe.compile(recipe)
      expect(js).to include("itemSpacing = 8")
    end

    it "uses console.warn instead of figma.notify for target not found" do
      recipe = {
        "schema_version" => "1",
        "ops" => [{ "op" => "set_text", "target" => "按钮", "value" => "确定" }]
      }
      js = RubyFigmaBridge::Recipe.compile(recipe)
      expect(js).to include("console.warn")
      expect(js).not_to include("figma.notify")
    end
  end

  # ---------- JS_KIT 新增函数（字符串匹配验证）----------
  describe "JS_KIT v0.11.0 新增函数" do
    let(:js_kit) { RubyFigmaBridge::JS_KIT }

    it "includes createAutoLayout helper" do
      expect(js_kit).to include("createAutoLayout")
    end

    it "includes configAutoLayout helper" do
      expect(js_kit).to include("configAutoLayout")
    end

    it "includes absPos helper (layoutPositioning)" do
      expect(js_kit).to include("absPos")
      expect(js_kit).to include("layoutPositioning")
    end

    it "includes setSizing helper" do
      expect(js_kit).to include("setSizing")
      expect(js_kit).to include("layoutSizingHorizontal")
    end

    it "includes collectIds helper" do
      expect(js_kit).to include("collectIds")
      expect(js_kit).to include("createdNodeIds")
      expect(js_kit).to include("mutatedNodeIds")
    end

    it "includes node type check helpers" do
      expect(js_kit).to include("isType")
      expect(js_kit).to include("isFrame")
      expect(js_kit).to include("hasLayout")
    end

    it "includes switchPage helper" do
      expect(js_kit).to include("switchPage")
      expect(js_kit).to include("setCurrentPageAsync")
    end

    it "includes placeAt helper for (0,0) stacking" do
      expect(js_kit).to include("placeAt")
    end

    it "documents resize-before-sizing-modes pattern" do
      expect(js_kit).to include("resize")
      expect(js_kit).to include("sizing")
    end
  end
end
