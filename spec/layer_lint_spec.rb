# spec/layer_lint_spec.rb — 图层组织体检引擎 R1-R8（从 test/test_layer_lint.rb 迁移）
require "spec_helper"
require "tempfile"

RSpec.describe RubyFigmaBridge::LayerLint do
  # 规范合规的屏幕
  let(:fixture_clean) do
    <<~XML
      <frame id="1:1" name="屏幕A" x="0" y="0" width="402" height="874" layoutMode="VERTICAL" itemSpacing="12" paddingTop="0" paddingRight="0" paddingBottom="0" paddingLeft="0">
        <frame id="1:2" name="00_背景/山水" x="0" y="0" width="402" height="874">
          <rounded-rectangle id="1:3" name="Rectangle 100" x="0" y="0" width="402" height="874" />
        </frame>
        <frame id="1:4" name="01_顶部/导航" x="0" y="0" width="402" height="88">
          <text id="1:5" name="nav/标题" x="165" y="50" width="71" height="25" />
        </frame>
        <frame id="1:6" name="02_内容/卡片组" x="0" y="100" width="402" height="700">
          <frame id="1:7" name="学生卡片/张小明-RENO" x="20" y="110" width="362" height="164">
            <text id="1:8" name="宠物名" x="84" y="12" width="55" height="26" />
          </frame>
        </frame>
      </frame>
    XML
  end

  # 违规集合
  let(:fixture_violations) do
    <<~XML
      <canvas id="0:1" name="页面" x="0" y="0" width="0" height="0">
        <frame id="2:1" name="屏幕B" x="0" y="0" width="402" height="874">
          <frame id="2:2" name="学生卡片/甲" x="0" y="0" width="362" height="164" />
          <rounded-rectangle id="2:3" name="toast/早提示" x="0" y="0" width="150" height="36" />
          <frame id="2:4" name="学生卡片/乙" x="0" y="200" width="362" height="164" />
          <frame id="2:5" name="02_内容/后放" x="0" y="400" width="362" height="100" />
          <frame id="2:6" name="01_顶部/导航" x="0" y="500" width="362" height="88" />
          <rounded-rectangle id="2:7" name="Rectangle 999" x="0" y="0" width="10" height="10" />
          <rounded-rectangle id="2:8" name="遮罩/50%" x="0" y="0" width="402" height="874" />
          <frame id="2:9" name="00_背景/晚出现的背景" x="0" y="0" width="402" height="874" />
          <rounded-rectangle id="2:10" name="toast/提示" x="0" y="700" width="150" height="36" />
          <text id="2:11" name="普通文本" x="0" y="0" width="10" height="10" />
        </frame>
        <text id="2:12" name="根下备注" x="0" y="0" width="100" height="20" />
      </canvas>
    XML
  end

  let(:fixture_modal_no_bg) do
    <<~XML
      <frame id="3:1" name="弹窗-增加萌宠币" x="0" y="0" width="402" height="874">
        <rounded-rectangle id="3:2" name="遮罩/50%" x="0" y="0" width="402" height="874" />
        <frame id="3:3" name="弹窗卡片" x="31" y="232" width="340" height="384" />
      </frame>
    XML
  end

  let(:fixture_modal_ok) do
    <<~XML
      <frame id="4:1" name="弹窗-确认更换" x="0" y="0" width="402" height="874">
        <frame id="4:2" name="背景/养宠情况列表页" x="0" y="0" width="402" height="874" />
        <rounded-rectangle id="4:3" name="遮罩/50%" x="0" y="0" width="402" height="874" />
        <frame id="4:4" name="弹窗卡片" x="41" y="331" width="320" height="212" />
        <rounded-rectangle id="4:5" name="toast/输入值为空底" x="126" y="184" width="150" height="36" />
        <text id="4:6" name="toast/输入值为空文字" x="126" y="184" width="100" height="36" />
      </frame>
    XML
  end

  let(:fixture_hidden_tail) do
    <<~XML
      <canvas id="5:1" name="页面" x="0" y="0" width="0" height="0">
        <frame id="5:2" name="Rectangle 1" x="0" y="0" width="100" height="100" hidden="true">
          <rounded-rectangle id="5:3" name="Rectangle 2" x="0" y="0" width="10" height="10" />
        </frame>
      </canvas>IMPORTANT: After you call this tool, you MUST call get_design_context.
    XML
  end

  def issues_of(report, rule, severity = nil)
    report[:issues].select { |i| i.rule == rule && (severity.nil? || i.severity == severity) }
  end

  def structured_layout_xml(layout_mode: nil, ys: [0, 100, 200], item_spacing: nil)
    attrs = []
    attrs << %(layoutMode="#{layout_mode}") if layout_mode
    attrs << %(itemSpacing="#{item_spacing}") if item_spacing
    children = ys.each_with_index.map do |y, i|
      %(  <frame id="r:#{i + 2}" name="0#{i + 1}_内容/卡片" x="0" y="#{y}" width="100" height="50" />)
    end.join("\n")
    <<~XML
      <frame id="r:1" name="屏幕" x="0" y="0" width="400" height="400" #{attrs.join(' ')}>
      #{children}
      </frame>
    XML
  end

  describe ".extract_xml" do
    it "strips trailing text after closing tag" do
      xml = described_class.extract_xml(fixture_hidden_tail)
      expect(xml.end_with?("</canvas>")).to be_truthy
      expect(xml).not_to include("IMPORTANT")
    end

    it "skips prefix text containing <" do
      xml = described_class.extract_xml('说明：见 <https://example.com/a?b=<c> 然后 <canvas id="1:1" name="页面"><text id="1:2" name="t" /></canvas>尾部说明')
      expect(xml.start_with?("<canvas")).to be_truthy
      expect(xml.end_with?("</canvas>")).to be_truthy
    end

    it "skips <?xml?> declaration" do
      xml = described_class.extract_xml('<?xml version="1.0"?><canvas id="1:1" name="页面"><text id="1:2" name="t" /></canvas>尾部')
      expect(xml.start_with?("<canvas")).to be_truthy
      root = described_class.parse_tree(xml)
      expect(root.name).to eq("页面")
    end
  end

  describe ".parse_tree" do
    it "builds hierarchy and path" do
      root = described_class.parse_tree(fixture_clean)
      expect(root.name).to eq("屏幕A")
      card = root.children[2].children[0]
      expect(card.name).to eq("学生卡片/张小明-RENO")
      expect(card.parent.parent).to eq(root)
      expect(card.path).to include("屏幕A / 02_内容/卡片组 / 学生卡片/张小明-RENO")
    end
  end

  describe ".lint_metadata" do
    context "with clean fixture" do
      subject(:report) { described_class.lint_metadata(fixture_clean) }

      it "has no R1 issues" do
        expect(issues_of(report, "R1")).to be_empty
      end

      it "has no R2 issues" do
        expect(issues_of(report, "R2")).to be_empty
      end

      it "has no errors or warns" do
        expect(report[:issues].select { |i| i.severity == "error" }).to be_empty
        expect(report[:issues].select { |i| i.severity == "warn" }).to be_empty
      end

      it "downgrades background default name to info" do
        expect(issues_of(report, "R3", "info").length).to eq(1)
      end
    end

    context "with violations fixture" do
      subject(:report) { described_class.lint_metadata(fixture_violations) }

      it "R1 warns for missing zone prefix" do
        r1 = issues_of(report, "R1", "warn")
        expect(r1.length).to eq(2)
        expect(r1.any? { |i| i.node_name == "学生卡片/甲" }).to be_truthy
      end

      it "R2 warns for prefix order inversion" do
        expect(issues_of(report, "R2", "warn").length).to eq(2)
      end

      it "R3 warns for default name in content zone" do
        r3 = issues_of(report, "R3", "warn")
        expect(r3.length).to eq(1)
        expect(r3[0].node_name).to eq("Rectangle 999")
      end

      it "R5 errors when overlay is followed by background" do
        r5 = issues_of(report, "R5", "error")
        expect(r5.length).to be >= 1
        expect(r5.any? { |i| i.node_name == "遮罩/50%" }).to be_truthy
      end

      it "R6 warns when toast is not on top" do
        r6 = issues_of(report, "R6", "warn")
        expect(r6.length).to eq(1)
        expect(r6[0].node_name).to eq("toast/早提示")
      end

      it "R7 and R8 are info level" do
        expect(issues_of(report, "R7", "info").length).to eq(1)
        expect(issues_of(report, "R8", "info").length).to be >= 1
        expect(report[:issues].select { |i| i.severity == "error" && i.rule == "R7" }).to be_empty
      end
    end

    context "with modal fixtures" do
      it "R4 warns when modal has no background frame" do
        report = described_class.lint_metadata(fixture_modal_no_bg)
        r4 = issues_of(report, "R4", "warn")
        expect(r4.length).to eq(1)
        expect(r4[0].message).to include("背景")
      end

      it "R4/R5/R6 pass for well-formed modal" do
        report = described_class.lint_metadata(fixture_modal_ok)
        expect(issues_of(report, "R4")).to be_empty
        expect(issues_of(report, "R5")).to be_empty
        expect(issues_of(report, "R6")).to be_empty
        expect(report[:issues].select { |i| i.severity == "error" }).to be_empty
      end

      it "R1 exempts single frame container" do
        report = described_class.lint_metadata(fixture_modal_no_bg)
        expect(issues_of(report, "R1")).to be_empty
      end

      it "R1 exempts modal overlay names" do
        report = described_class.lint_metadata(fixture_modal_ok)
        expect(issues_of(report, "R1")).to be_empty
      end
    end

    context "with hidden nodes" do
      it "skips hidden nodes and their subtrees" do
        report = described_class.lint_metadata(fixture_hidden_tail)
        expect(report[:stats][:nodes]).to eq(1)
        expect(report[:issues]).to be_empty
      end
    end

    context "with strict mode" do
      it "escalates warn to error" do
        report = described_class.lint_metadata(fixture_violations, strict: true)
        expect(report[:issues].any? { |i| i.rule == "R1" && i.severity == "error" }).to be_truthy
        expect(report[:strict]).to be_truthy
      end
    end

    context "with duplicate prefix" do
      it "R2 warns for duplicate prefix" do
        xml = <<~XML
          <frame id="d:1" name="屏幕" x="0" y="0" width="402" height="874">
            <frame id="d:2" name="02_内容/甲" x="0" y="0" width="100" height="100" />
            <frame id="d:3" name="02_内容/乙" x="0" y="100" width="100" height="100" />
            <frame id="d:4" name="03_底栏/丙" x="0" y="200" width="100" height="100" />
          </frame>
        XML
        report = described_class.lint_metadata(xml)
        dups = issues_of(report, "R2", "warn").select { |i| i.message.include?("重复") }
        expect(dups.length).to eq(1)
        expect(dups[0].message).to include("02_内容/甲")
      end
    end

    context "with English naming" do
      it "recognizes English overlay and modal names" do
        xml = <<~XML
          <frame id="e:1" name="Modal-Confirm" x="0" y="0" width="402" height="874">
            <frame id="e:2" name="background/list" x="0" y="0" width="402" height="874" />
            <rounded-rectangle id="e:3" name="mask/50%" x="0" y="0" width="402" height="874" />
            <frame id="e:4" name="modal-card" x="41" y="331" width="320" height="212" />
            <rounded-rectangle id="e:5" name="toast/msg" x="126" y="184" width="150" height="36" />
            <text id="e:6" name="toast/msg-text" x="126" y="184" width="100" height="36" />
          </frame>
        XML
        report = described_class.lint_metadata(xml)
        expect(issues_of(report, "R4")).to be_empty
        expect(issues_of(report, "R5")).to be_empty
        expect(issues_of(report, "R6")).to be_empty
      end

      it "detects English overlay z-order violation" do
        xml = <<~XML
          <frame id="f:1" name="屏幕" x="0" y="0" width="402" height="874">
            <rounded-rectangle id="f:2" name="mask/50%" x="0" y="0" width="402" height="874" />
            <frame id="f:3" name="background/late" x="0" y="0" width="402" height="874" />
          </frame>
        XML
        report = described_class.lint_metadata(xml)
        expect(issues_of(report, "R5", "error").length).to eq(1)
      end
    end

    context "with invalid input" do
      it "raises ArgumentError" do
        expect { described_class.lint_metadata("不是 XML 的内容") }.to raise_error(ArgumentError)
      end

      it "reports truncated metadata as ArgumentError with a useful hint" do
        truncated = '<frame id="1:1" name="屏幕" x="0" y="0" width="100" height="100">'
        expect { described_class.lint_metadata(truncated) }
          .to raise_error(ArgumentError, /截断|完整的 get_metadata/)
      end
    end

    context "R9 layout mode evidence" do
      it "does not treat missing layoutMode as NONE" do
        report = described_class.lint_metadata(structured_layout_xml)
        expect(issues_of(report, "R9")).to be_empty
        expect(report[:stats][:layout_mode_unknown]).to eq(4)
        expect(described_class.format_markdown(report)).to include("不将其误判为 `NONE`")
      end

      it "warns only for explicit NONE with an ordered flow" do
        report = described_class.lint_metadata(structured_layout_xml(layout_mode: "NONE"))
        expect(issues_of(report, "R9", "warn").length).to eq(1)
        expect(issues_of(report, "R9", "warn").first.message).to include("layoutMode=NONE")
      end

      it "skips a frame that explicitly uses auto layout" do
        report = described_class.lint_metadata(structured_layout_xml(layout_mode: "VERTICAL"))
        expect(issues_of(report, "R9")).to be_empty
      end

      it "does not infer layout responsibility from unordered absolute layers" do
        report = described_class.lint_metadata(structured_layout_xml(layout_mode: "NONE", ys: [0, 200, 100]))
        expect(issues_of(report, "R9")).to be_empty
      end

      it "keeps negative auto-layout itemSpacing as a real R9b warning" do
        report = described_class.lint_metadata(structured_layout_xml(layout_mode: "VERTICAL", item_spacing: -4))
        expect(issues_of(report, "R9b", "warn").length).to eq(1)
      end
    end

    context "stats" do
      it "addressable + default_names equals total nodes" do
        report = described_class.lint_metadata(fixture_clean)
        stats = report[:stats]
        expect(stats[:nodes]).to be > 0
        expect(stats[:nodes]).to eq(stats[:addressable] + stats[:default_names])
      end
    end
  end

  describe ".format_markdown" do
    it "renders summary and rules" do
      report = described_class.lint_metadata(fixture_violations)
      md = described_class.format_markdown(report, title: "测试报告")
      expect(md).to include("# 测试报告")
      expect(md).to include("问题汇总")
      expect(md).to include("R5")
      expect(md).to include("通过的检查")
    end

    it "truncates long names" do
      long_name = "很长的备注文本" * 20
      xml = <<~XML
        <canvas id="9:1" name="页面" x="0" y="0" width="0" height="0">
          <text id="9:2" name="#{long_name}" x="0" y="0" width="100" height="20" />
        </canvas>
      XML
      md = described_class.format_markdown(described_class.lint_metadata(xml), title: "截断测试")
      expect(md).to include("…")
      expect(md).not_to include(long_name)
    end
  end

  describe ".lint_file" do
    it "works in offline mode" do
      Tempfile.create(["meta", ".xml"]) do |f|
        f.write(fixture_clean)
        f.flush
        report = described_class.lint_file(f.path)
        expect(report[:root].name).to eq("屏幕A")
        expect(report[:issues].select { |i| i.severity == "error" }).to be_empty
      end
    end
  end
end
