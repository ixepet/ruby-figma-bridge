# spec/status_machine_spec.rb — Phase 10/第三篇/Phase 7/8/9/11 新模块测试
require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe "Phase 10+ 新模块" do
  # ---------- Status 状态机 ----------
  describe RubyFigmaBridge::Status do
    it "builds DONE status" do
      result = described_class.done(code: "TEST_OK", message: "test")
      expect(result[:status]).to eq("DONE")
      expect(result[:code]).to eq("TEST_OK")
      expect(result).to have_key(:next_action)
      expect(result).to have_key(:evidence)
    end

    it "builds NEEDS_FIX status" do
      result = described_class.needs_fix(code: "DIFF_THRESHOLD_EXCEEDED")
      expect(result[:status]).to eq("NEEDS_FIX")
    end

    it "builds NEEDS_CONFIRM status" do
      result = described_class.needs_confirm(code: "WRITE_NOT_CONFIRMED")
      expect(result[:status]).to eq("NEEDS_CONFIRM")
    end

    it "builds BLOCKED status" do
      result = described_class.blocked(code: "CONFIG_NOT_FOUND")
      expect(result[:status]).to eq("BLOCKED")
    end

    it "rejects invalid status" do
      expect { described_class.build(status: "INVALID", code: "X") }.to raise_error(ArgumentError)
    end

    it "builds from error" do
      error = StandardError.new("something broke")
      result = described_class.from_error(error, code: "INTERNAL_ERROR")
      expect(result[:status]).to eq("BLOCKED")
      expect(result[:message]).to include("something broke")
    end
  end

  # ---------- ErrorCodes 注册表 ----------
  describe RubyFigmaBridge::ErrorCodes do
    it "has all codes registered" do
      expect(described_class.registered?("CONFIG_NOT_FOUND")).to be_truthy
      expect(described_class.registered?("SCHEMA_INVALID")).to be_truthy
      expect(described_class.registered?("DIFF_THRESHOLD_EXCEEDED")).to be_truthy
      expect(described_class.registered?("INVALID_RECIPE")).to be_truthy
    end

    it "returns nil for unregistered codes" do
      expect(described_class.registered?("NONEXISTENT_CODE")).to be_falsey
    end

    it "provides descriptions" do
      expect(described_class.description("CONFIG_NOT_FOUND")).to include("配置")
    end

    it "provides default next actions" do
      expect(described_class.default_next_action("CONFIG_NOT_FOUND")).to include("doctor")
    end

    it "all codes have description and next_action" do
      described_class.all_codes.each do |code|
        expect(described_class.description(code)).not_to be_empty
        expect(described_class.default_next_action(code)).not_to be_nil
      end
    end
  end

  # ---------- Recipe 编译器 ----------
  describe RubyFigmaBridge::Recipe do
    let(:valid_recipe) do
      {
        "schema_version" => "1",
        "ops" => [
          { "op" => "set_text", "target" => "按钮/更换底", "value" => "更换" },
          { "op" => "set_fill", "target" => "卡片/背景", "hex" => "#F5F1E8" },
          { "op" => "move", "target" => "卡片", "dx" => 0, "dy" => 12 }
        ]
      }
    end

    describe ".validate_schema" do
      it "passes valid recipe" do
        errors = described_class.validate_schema(valid_recipe)
        expect(errors).to be_empty
      end

      it "rejects missing schema_version" do
        errors = described_class.validate_schema({ "ops" => [] })
        expect(errors.any? { |e| e[:field] == "/schema_version" }).to be_truthy
      end

      it "rejects unsupported schema_version" do
        errors = described_class.validate_schema({ "schema_version" => "99", "ops" => [] })
        expect(errors.any? { |e| e[:rule] == "const" }).to be_truthy
      end

      it "rejects missing ops" do
        errors = described_class.validate_schema({ "schema_version" => "1" })
        expect(errors.any? { |e| e[:field] == "/ops" }).to be_truthy
      end

      it "rejects unknown op" do
        recipe = { "schema_version" => "1", "ops" => [{ "op" => "destroy_all", "target" => "x" }] }
        errors = described_class.validate_schema(recipe)
        expect(errors.any? { |e| e[:rule] == "enum" }).to be_truthy
      end

      it "rejects unknown fields" do
        recipe = { "schema_version" => "1", "ops" => [], "evil_field" => "hack" }
        errors = described_class.validate_schema(recipe)
        expect(errors.any? { |e| e[:rule] == "additionalProperties" }).to be_truthy
      end

      it "rejects invalid hex color" do
        recipe = { "schema_version" => "1", "ops" => [{ "op" => "set_fill", "target" => "x", "hex" => "red" }] }
        errors = described_class.validate_schema(recipe)
        expect(errors.any? { |e| e[:rule] == "pattern" }).to be_truthy
      end

      it "accepts 3-digit hex" do
        recipe = { "schema_version" => "1", "ops" => [{ "op" => "set_fill", "target" => "x", "hex" => "#FFF" }] }
        errors = described_class.validate_schema(recipe)
        expect(errors).to be_empty
      end

      it "rejects missing required op fields" do
        recipe = { "schema_version" => "1", "ops" => [{ "op" => "set_text", "target" => "x" }] }
        errors = described_class.validate_schema(recipe)
        expect(errors.any? { |e| e[:field].include?("/value") }).to be_truthy
      end

      it "locates errors to specific field paths" do
        recipe = { "schema_version" => "1", "ops" => [{ "op" => "set_fill", "target" => "x", "hex" => "bad" }] }
        errors = described_class.validate_schema(recipe)
        expect(errors.first[:field]).to include("/ops/0/hex")
      end
    end

    describe ".compile" do
      it "compiles valid recipe to JS" do
        js = described_class.compile(valid_recipe)
        expect(js).to include("setTextContent")
        expect(js).to include("setFillColor")
        expect(js).to include("findNodeByPath")
      end

      it "includes target existence check" do
        js = described_class.compile(valid_recipe)
        expect(js).to include("Target not found")
      end
    end

    describe ".dry_run" do
      it "returns DONE with ops preview" do
        result = described_class.dry_run(valid_recipe)
        expect(result[:status]).to eq("DONE")
        expect(result[:code]).to eq("RECIPE_DRY_RUN_OK")
        expect(result[:ops_preview].length).to eq(3)
      end
    end

    describe ".load_file" do
      before(:each) { @tmpdir = Dir.mktmpdir }
      after(:each) { FileUtils.remove_entry(@tmpdir) }

      it "loads JSON recipe" do
        path = File.join(@tmpdir, "recipe.json")
        File.write(path, JSON.generate(valid_recipe))
        data = described_class.load_file(path)
        expect(data["schema_version"]).to eq("1")
        expect(data["ops"].length).to eq(3)
      end

      it "loads TOML recipe" do
        skip "未安装 toml-rb" unless begin; require "toml-rb"; true; rescue LoadError; false; end
        path = File.join(@tmpdir, "recipe.toml")
        File.write(path, <<~TOML)
          schema_version = "1"

          [[ops]]
          op = "set_text"
          target = "按钮"
          value = "确定"
        TOML
        data = described_class.load_file(path)
        expect(data["schema_version"]).to eq("1")
        expect(data["ops"].length).to eq(1)
        expect(data["ops"][0]["op"]).to eq("set_text")
      end

      it "rejects unknown extension" do
        path = File.join(@tmpdir, "recipe.yaml")
        File.write(path, "foo: bar")
        expect { described_class.load_file(path) }.to raise_error(RubyFigmaBridge::McpError, /不支持/)
      end
    end

    describe ".deep_stringify" do
      it "converts symbol keys to strings" do
        input = { :a => 1, :b => { :c => 2 }, :d => [{ :e => 3 }] }
        result = described_class.deep_stringify(input)
        expect(result).to eq({ "a" => 1, "b" => { "c" => 2 }, "d" => [{ "e" => 3 }] })
      end
    end
  end

  # ---------- SchemaValidator ----------
  describe RubyFigmaBridge::SchemaValidator do
    it "loads recipe schema" do
      schema = described_class.load_schema("recipe-v1.json")
      expect(schema["$id"]).to eq("recipe-v1.json")
      expect(schema["additionalProperties"]).to eq(false)
    end

    it "loads status schema" do
      schema = described_class.load_schema("status-v1.json")
      expect(schema["properties"]["status"]["enum"]).to include("DONE")
    end

    it "loads run schema" do
      schema = described_class.load_schema("run-v1.json")
      expect(schema["required"]).to include("run_id")
    end

    it "validates data against schema (builtin)" do
      schema = {
        "type" => "object",
        "required" => ["name"],
        "properties" => { "name" => { "type" => "string" } },
        "additionalProperties" => false
      }
      errors = described_class.validate_builtin({ "name" => "test" }, schema)
      expect(errors).to be_empty
    end

    it "detects missing required fields" do
      schema = { "type" => "object", "required" => ["name"] }
      errors = described_class.validate_builtin({}, schema)
      expect(errors.any? { |e| e[:rule] == "required" }).to be_truthy
    end

    it "detects type mismatches" do
      schema = { "type" => "string" }
      errors = described_class.validate_builtin(42, schema)
      expect(errors.any? { |e| e[:rule] == "type" }).to be_truthy
    end

    it "detects additional properties" do
      schema = { "type" => "object", "properties" => { "a" => {} }, "additionalProperties" => false }
      errors = described_class.validate_builtin({ "a" => 1, "b" => 2 }, schema)
      expect(errors.any? { |e| e[:rule] == "additionalProperties" }).to be_truthy
    end

    it "formats errors correctly" do
      errors = [{ field: "/ops/0/hex", rule: "pattern", message: "bad hex" }]
      result = described_class.format_errors(errors)
      expect(result[:error][:code]).to eq("SCHEMA_INVALID")
      expect(result[:error][:field]).to eq("/ops/0/hex")
    end

    it "returns nil for empty errors" do
      expect(described_class.format_errors([])).to be_nil
    end
  end

  # ---------- BriefV2 ----------
  describe RubyFigmaBridge::BriefV2 do
    let(:sample_xml) do
      <<~XML
        <frame id="1:1" name="屏幕A" x="0" y="0" width="402" height="874">
          <frame id="1:2" name="00_背景" x="0" y="0" width="402" height="874" />
          <frame id="1:3" name="01_内容" x="0" y="100" width="402" height="700">
            <text id="1:4" name="标题" x="20" y="120" width="200" height="30" />
          </frame>
        </frame>
      XML
    end

    it "builds layout skeleton from XML" do
      skeleton = described_class.build_layout_skeleton(sample_xml)
      expect(skeleton[:name]).to eq("屏幕A")
      expect(skeleton[:children].length).to eq(2)
    end

    it "includes rect information" do
      skeleton = described_class.build_layout_skeleton(sample_xml)
      expect(skeleton[:rect][:width]).to eq(402.0)
      expect(skeleton[:rect][:height]).to eq(874.0)
    end

    it "generates checklist" do
      skeleton = described_class.build_layout_skeleton(sample_xml)
      checklist = described_class.build_checklist(skeleton)
      expect(checklist).not_to be_empty
      expect(checklist.first).to have_key(:implemented)
    end

    it "generates full brief v2 with status" do
      result = described_class.generate(sample_xml)
      expect(result[:status]).to eq("DONE")
      expect(result[:brief_v2]).to have_key(:layout_skeleton)
      expect(result[:brief_v2]).to have_key(:tokens)
      expect(result[:brief_v2]).to have_key(:checklist)
      expect(result[:brief_v2]).to have_key(:acceptance_points)
    end
  end

  # ---------- DiffAttribution ----------
  describe RubyFigmaBridge::DiffAttribution do
    it "attributes offset region" do
      region = { description: "元素位置偏移", bbox: [0, 0, 100, 100] }
      result = described_class.attribute_region(region)
      expect(result[:kind]).to eq("offset")
      expect(result[:suggested_recipe]).to eq("move")
    end

    it "attributes color region" do
      region = { description: "颜色色差明显", bbox: [0, 0, 100, 100] }
      result = described_class.attribute_region(region)
      expect(result[:kind]).to eq("color")
      expect(result[:suggested_recipe]).to eq("set_fill")
    end

    it "attributes text region" do
      region = { description: "文本字体不符", bbox: [0, 0, 100, 100] }
      result = described_class.attribute_region(region)
      expect(result[:kind]).to eq("text")
      expect(result[:suggested_recipe]).to eq("set_text")
    end

    it "returns unknown for unrecognized region" do
      region = { description: "something weird", bbox: [0, 0, 100, 100] }
      result = described_class.attribute_region(region)
      expect(result[:kind]).to eq("unknown")
    end

    it "builds DONE status when under threshold" do
      diff_result = { mismatch_pct: 0.5, diff_image: "diff.png" }
      result = described_class.build_status(diff_result, threshold: 8)
      expect(result[:status]).to eq("DONE")
      expect(result[:code]).to eq("DIFF_PASS")
    end

    it "accepts finite numeric metrics with string keys and carries non-pixel-perfect caveats" do
      result = described_class.build_status({ "mismatch_pct" => 0.5, "metric" => "bandmean", "driver" => "chunky_png" }, threshold: 8)
      expect(result[:status]).to eq("DONE")
      expect(result[:mismatch_pct]).to eq(0.5)
      expect(result[:caveats].join("\n")).to include("不等于逐像素一致")
      expect(result[:next_action]).to include("fidelity checklist")
    end

    it "blocks missing, nonnumeric, nonfinite and out-of-range metrics instead of defaulting to zero" do
      invalid = [
        {},
        { mismatch_pct: nil },
        { "mismatch_pct" => "15.0" },
        { mismatch_pct: Float::NAN },
        { mismatch_pct: Float::INFINITY },
        { mismatch_pct: -0.01 },
        { mismatch_pct: 100.01 }
      ]
      invalid.each do |diff_result|
        result = described_class.build_status(diff_result, threshold: 8)
        expect(result[:status]).to eq("BLOCKED"), diff_result.inspect
        expect(result[:code]).to eq("DIFF_METRIC_INVALID")
      end
    end

    it "blocks an invalid threshold" do
      ["not-a-number", -0.01, 100.01, Float::NAN].each do |threshold|
        result = described_class.build_status({ mismatch_pct: 1.0 }, threshold: threshold)
        expect(result[:status]).to eq("BLOCKED")
        expect(result[:code]).to eq("DIFF_THRESHOLD_INVALID")
      end
    end

    it "builds NEEDS_FIX status when over threshold" do
      diff_result = { mismatch_pct: 15.0, diff_image: "diff.png" }
      result = described_class.build_status(diff_result, threshold: 8)
      expect(result[:status]).to eq("NEEDS_FIX")
      expect(result[:code]).to eq("DIFF_THRESHOLD_EXCEEDED")
      expect(result).to have_key(:top_regions)
    end

    it "analyzes regions with attribution" do
      diff_result = {
        mismatch_pct: 10.0,
        regions: [
          { bbox: [0, 0, 100, 50], description: "位置偏移", mismatch_pct: 5.0 },
          { bbox: [0, 50, 100, 50], description: "颜色色差", mismatch_pct: 5.0 }
        ]
      }
      regions = described_class.analyze(diff_result)
      expect(regions.length).to eq(2)
      expect(regions[0][:kind]).to eq("offset")
      expect(regions[1][:kind]).to eq("color")
    end
  end
end
