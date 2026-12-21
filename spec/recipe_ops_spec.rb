# spec/recipe_ops_spec.rb — v0.15.1 新增 remove_node / flag_manual 的校验、编译与 dry_run
require "spec_helper"

RSpec.describe RubyFigmaBridge::Recipe do
  describe "SUPPORTED_OPS" do
    it "包含 remove_node 与 flag_manual" do
      expect(described_class::SUPPORTED_OPS).to include("remove_node", "flag_manual")
    end
  end

  describe "validate_op" do
    it "remove_node：target 必填，reason 可选" do
      expect(described_class.validate_op({ "op" => "remove_node", "target" => "Card/Badge" }, 0)).to be_empty
      expect(described_class.validate_op({ "op" => "remove_node", "target" => "X", "reason" => "多余" }, 0)).to be_empty
      errs = described_class.validate_op({ "op" => "remove_node" }, 0)
      expect(errs.map { |e| e[:field] }).to include("/ops/0/target")
    end

    it "flag_manual：target 与 reason 都必填，bbox 可选" do
      ok = { "op" => "flag_manual", "target" => "TODO:bbox(1,2 3x4)", "reason" => "元素缺失", "bbox" => "1,2 3x4" }
      expect(described_class.validate_op(ok, 0)).to be_empty
      errs = described_class.validate_op({ "op" => "flag_manual", "target" => "X" }, 0)
      expect(errs.map { |e| e[:field] }).to include("/ops/0/reason")
    end

    it "未知字段仍被拒" do
      errs = described_class.validate_op({ "op" => "remove_node", "target" => "X", "force" => true }, 0)
      expect(errs.map { |e| e[:rule] }).to include("additionalProperties")
    end
  end

  describe "compile" do
    it "remove_node 生成 PAGE 防护后调用 remove()" do
      js = described_class.compile({ "schema_version" => "1",
                                     "ops" => [{ "op" => "remove_node", "target" => "Card/Badge" }] })
      expect(js).to include("Refusing to remove a PAGE node")
      expect(js).to include("target_0.remove();")
    end

    it "flag_manual 只留注释，不解析 target 也不产生可执行 JS" do
      js = described_class.compile({ "schema_version" => "1",
                                     "ops" => [{ "op" => "flag_manual", "target" => "TODO:bbox(1,2 3x4)", "reason" => "缺失" }] })
      expect(js).to include("NOTE(op[0])")
      expect(js).not_to include("findNodeByPath")
    end
  end

  describe "dry_run" do
    it "统计 manual_flags 并调整 next_action" do
      data = { "schema_version" => "1", "ops" => [
        { "op" => "move", "target" => "A", "dx" => 6, "dy" => 0 },
        { "op" => "flag_manual", "target" => "TODO:x", "reason" => "缺失" }
      ] }
      res = described_class.dry_run(data)
      expect(res[:manual_flags]).to eq(1)
      expect(res[:message]).to include("1 个 flag_manual")
      expect(res[:next_action]).to include("flag_manual")
    end

    it "无 flag_manual 时 next_action 保持原样" do
      data = { "schema_version" => "1", "ops" => [{ "op" => "clear_fill", "target" => "A" }] }
      res = described_class.dry_run(data)
      expect(res[:manual_flags]).to eq(0)
      expect(res[:next_action]).to eq("review the preview, then run with --apply to write")
    end
  end
end
