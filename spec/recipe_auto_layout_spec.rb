require "spec_helper"
require "json"
require "open3"
require "tempfile"

RSpec.describe RubyFigmaBridge::Recipe do
  def errors_for(op)
    described_class.validate_op(op, 0)
  end

  it "accepts schema v1 and v2 while rejecting unknown versions" do
    %w[1 2].each do |version|
      data = { "schema_version" => version, "ops" => [{ "op" => "set_sizing", "target" => "Card", "horizontal" => "HUG" }] }
      expect(described_class.validate_schema(data)).to be_empty
    end
    data = { "schema_version" => "3", "ops" => [] }
    expect(described_class.validate_schema(data).map { |e| e[:field] }).to include("/schema_version")
  end

  it "maps legacy AUTO to HUG and emits guarded FIXED/HUG/FILL sizing" do
    data = { "schema_version" => "2", "ops" => [
      { "op" => "set_sizing", "target" => "Card", "horizontal" => "AUTO", "vertical" => "FILL" }
    ] }
    expect(described_class.validate_schema(data)).to be_empty
    js = described_class.compile(data)
    expect(js).to include('FB.setSizing(target_0, "HUG", "FILL");')
    expect(js).not_to include('layoutSizingHorizontal = "AUTO"')
  end

  it "separates layoutSizing enums from axis sizing enums" do
    expect(errors_for({ "op" => "set_sizing", "target" => "Card", "horizontal" => "CENTER" }).map { |e| e[:field] })
      .to include("/ops/0/horizontal")
    expect(errors_for({ "op" => "set_sizing", "target" => "Card" }).map { |e| e[:rule] })
      .to include("required")
    errors = errors_for({ "op" => "set_auto_layout", "target" => "Card", "direction" => "VERTICAL", "primary_sizing" => "HUG" })
    expect(errors.map { |e| e[:field] }).to include("/ops/0/primary_sizing")
    expect(errors.first[:message]).to include("不要混入")
    null_axis = errors_for({ "op" => "set_auto_layout", "target" => "Card", "direction" => "VERTICAL", "primary_sizing" => nil })
    expect(null_axis.map { |e| e[:field] }).to include("/ops/0/primary_sizing")
    null_counter = errors_for({ "op" => "convert_to_auto_layout", "target" => "Card", "counter_sizing" => nil })
    expect(null_counter.map { |e| e[:field] }).to include("/ops/0/counter_sizing")
  end

  it "moves every resize before all sizing ops for the same target without mutating input" do
    ops = [
      { "op" => "set_auto_layout", "target" => "A", "direction" => "VERTICAL" },
      { "op" => "set_sizing", "target" => "B", "horizontal" => "HUG" },
      { "op" => "resize", "target" => "B", "width" => 10, "height" => 20 },
      { "op" => "convert_to_auto_layout", "target" => "A", "direction" => "HORIZONTAL" },
      { "op" => "resize", "target" => "A", "width" => 30, "height" => 40 }
    ]
    original = ops.map(&:dup)
    result = described_class.reorder_ops_for_safety(ops)
    expect(ops).to eq(original)
    expect(result.index { |op| op["op"] == "resize" && op["target"] == "B" })
      .to be < result.index { |op| op["op"] == "set_sizing" && op["target"] == "B" }
    resize_a = result.index { |op| op["op"] == "resize" && op["target"] == "A" }
    expect(resize_a).to be < result.index { |op| op["op"] == "set_auto_layout" && op["target"] == "A" }
    expect(resize_a).to be < result.index { |op| op["op"] == "convert_to_auto_layout" && op["target"] == "A" }
  end

  it "keeps wrap target variables unique across repeated wrap_in_frame ops" do
    data = { "schema_version" => "2", "ops" => [
      { "op" => "wrap_in_frame", "targets" => ["A", "B"], "name" => "one" },
      { "op" => "wrap_in_frame", "targets" => ["C", "D"], "name" => "two" }
    ] }
    js = described_class.compile(data)
    variables = js.scan(/^const (wrap_target_\d+_\d+) =/).flatten
    expect(variables.length).to eq(4)
    expect(variables.uniq.length).to eq(4)
    expect(js).to include("wrap_target_0_0", "wrap_target_1_0")
    expect(js.scan("wrap_in_frame failed").length).to eq(2)
  end

  it "passes repeated wrap recipes through a real JavaScript syntax check" do
    skip "node 不可用" unless system("node --version >/dev/null 2>&1")
    data = { "schema_version" => "2", "ops" => [
      { "op" => "wrap_in_frame", "targets" => ["A", "B"] },
      { "op" => "wrap_in_frame", "targets" => ["C", "D"] }
    ] }
    Tempfile.create(["recipe", ".js"]) do |file|
      file.write("async function recipe() {\n#{described_class.compile(data)}\n}\n")
      file.flush
      _out, err, status = Open3.capture3("node", "--check", file.path)
      expect(status.success?).to be(true), err
    end
  end

  it "validates absolute reparent positions and emits JSON rather than Ruby hash syntax" do
    op = { "op" => "reparent", "target" => "Card", "new_parent" => "Body", "position" => { "x" => 100, "y" => 200 } }
    expect(errors_for(op)).to be_empty
    js = described_class.compile({ "schema_version" => "2", "ops" => [op] })
    expect(js).to include('FB.reparent(target_0, new_parent_0, {"x":100,"y":200});')
    expect(js).to include("reparent failed")
  end

  it "requires a successful conversion postcondition in compiled JS" do
    js = described_class.compile({ "schema_version" => "2", "ops" => [
      { "op" => "convert_to_auto_layout", "target" => "Body", "direction" => "VERTICAL" }
    ] })
    expect(js).to include("const converted_0 = FB.convertFrameToAutoLayout")
    expect(js).to include("convert_to_auto_layout postcondition failed")
  end

  it "always injects the runtime kit exactly once for executable recipes" do
    data = { "schema_version" => "2", "ops" => [{ "op" => "set_sizing", "target" => "Card", "horizontal" => "HUG" }] }
    code = described_class.compile_with_kit(data)
    expect(code.start_with?(RubyFigmaBridge::JS_KIT)).to be(true)
    expect(code.scan("figma-bridge JS_KIT（use_figma 内全局可用）").length).to eq(1)
    expect(code).to include("async function findNodeByPath", "async function setTextContent", "async function setFillColor", "async function coverText")
  end

  it "serializes one-axis sizing as JavaScript null and rejects explicit-null required fields" do
    horizontal = described_class.compile({ "schema_version" => "2", "ops" => [
      { "op" => "set_sizing", "target" => "Card", "horizontal" => "HUG" }
    ] })
    vertical = described_class.compile({ "schema_version" => "2", "ops" => [
      { "op" => "set_sizing", "target" => "Card", "vertical" => "FILL" }
    ] })
    expect(horizontal).to include('FB.setSizing(target_0, "HUG", null);')
    expect(vertical).to include('FB.setSizing(target_0, null, "FILL");')
    expect(errors_for({ "op" => "set_text", "target" => nil, "value" => "x" }).map { |e| e[:field] })
      .to include("/ops/0/target")
    expect(errors_for({ "op" => "set_text", "target" => "Card", "value" => nil }).map { |e| e[:field] })
      .to include("/ops/0/value")
    expect(errors_for({ "op" => "set_sizing", "target" => "Card", "horizontal" => nil, "vertical" => "FILL" }).map { |e| e[:field] })
      .to include("/ops/0/horizontal")
    expect(errors_for({ "op" => "set_sizing", "target" => "Card", "horizontal" => nil, "vertical" => nil }).map { |e| e[:field] })
      .to include("/ops/0/horizontal", "/ops/0/vertical")
  end

  it "produces valid JavaScript for quotes, newlines and Unicode in targets and text" do
    skip "node 不可用" unless system("node --version >/dev/null 2>&1")
    data = { "schema_version" => "2", "ops" => [
      { "op" => "set_text", "target" => "卡片'一\nX", "value" => "你好\n\"世界\"\\路径" },
      { "op" => "move", "target" => "卡片'一\nX", "dx" => 1, "dy" => 2 }
    ] }
    js = described_class.compile(data)
    expect(js).to include("FB.moveNode")
    Tempfile.create(["unicode-recipe", ".js"]) do |file|
      file.write("async function recipe() {\n#{js}\n}\n")
      file.flush
      _out, err, status = Open3.capture3("node", "--check", file.path)
      expect(status.success?).to be(true), err
    end
  end

  it "uses the same canonical recipe validation through SchemaValidator" do
    corpus = [
      { "schema_version" => "2", "ops" => [{ "op" => "wrap_in_frame", "targets" => ["A"] }] },
      { "schema_version" => "2", "ops" => [{ "op" => "wrap_in_frame", "targets" => ["A", "B"] }] },
      { "schema_version" => "2", "ops" => [{ "op" => "flag_manual", "target" => "X", "reason" => "missing", "bbox" => nil }] },
      { "schema_version" => "2", "ops" => [{ "op" => "flag_manual", "target" => "X", "reason" => "missing", "bbox" => 3 }] },
      { "schema_version" => "2", "ops" => [{ "op" => "reparent", "target" => "A", "new_parent" => "B", "position" => { "x" => 1, "y" => 2 } }] },
      { "schema_version" => "2", "ops" => [{ "op" => "set_text", "target" => nil, "value" => "x" }] }
    ]
    corpus.each do |data|
      expect(RubyFigmaBridge::SchemaValidator.validate(data, "recipe-v1.json"))
        .to eq(described_class.validate_schema(data))
    end
  end

  it "normalizes symbol keys at public boundaries and previews the real reordered execution" do
    data = {
      schema_version: 2,
      ops: [
        { op: "set_sizing", target: "A", horizontal: "HUG" },
        { op: "resize", target: "A", width: 10, height: 20 },
        { op: "reparent", target: "B", new_parent: "A", position: { x: 1, y: 2 } }
      ]
    }
    expect(described_class.validate_schema(data)).to be_empty
    expect(errors_for({ op: "reparent", target: "B", new_parent: "A", position: { x: 1 } })).to be_empty

    js = described_class.compile(data)
    expect(js).to include('FB.reparent(target_2, new_parent_2, {"x":1,"y":2});')
    expect(js.index("target_0.resize")).to be < js.index("FB.setSizing(target_1")
    preview = described_class.dry_run(data)
    expect(preview[:ops_preview].map { |op| op[:op] }).to eq(%w[resize set_sizing reparent])
    expect(data[:ops][2][:position]).to eq(x: 1, y: 2)
  end

  it "executes the compiled kit in Node and returns created and mutated node IDs" do
    skip "node 不可用" unless system("node --version >/dev/null 2>&1")
    data = { "schema_version" => "2", "ops" => [
      { "op" => "set_text", "target" => "Label", "value" => "新" },
      { "op" => "wrap_in_frame", "targets" => ["A", "B"], "name" => "Group" },
      { "op" => "remove_node", "target" => "Label" }
    ] }
    harness = File.expand_path("js_kit_harness.js", __dir__)
    compiled = described_class.compile_with_kit(data)
    expect(compiled).to include("return FB.collectIds(__recipe_created, __recipe_mutated, __recipe_removed);")
    cover_js = described_class.compile({ "schema_version" => "2", "ops" => [
      { "op" => "cover_text", "target" => "Label", "value" => "x", "bg" => "#FFFFFF" }
    ] })
    expect(cover_js).to include("await coverText(target_0, \"x\", \"#FFFFFF\", __recipe_created);")
    Tempfile.create(["kit", ".js"]) do |kit|
      Tempfile.create(["compiled-recipe", ".js"]) do |recipe|
        kit.write(RubyFigmaBridge::JS_KIT)
        recipe.write(compiled)
        kit.flush
        recipe.flush
        out, err, status = Open3.capture3("node", harness, kit.path, recipe.path)
        expect(status.success?).to be(true), "compiled recipe runtime failed:\n#{out}\n#{err}"
        expect(out).to include("COMPILED_RECIPE_RUNTIME_OK")
      end
    end
  end

  it "keeps the shipped JSON schema consistent with wrap targets and sizing enums" do
    path = File.expand_path("../schemas/recipe-v1.json", __dir__)
    schema = JSON.parse(File.read(path))
    expect(schema.dig("properties", "schema_version", "enum")).to contain_exactly("1", "2")
    items = schema.dig("properties", "ops", "items")
    expect(items["required"]).to eq(["op"])
    expect(items["allOf"]).not_to be_empty
    expect(items.dig("properties", "horizontal", "enum")).to include("FIXED", "HUG", "FILL", "AUTO")
    expect(items.dig("properties", "vertical", "enum")).to include("FIXED", "HUG", "FILL", "AUTO")
  end
end
