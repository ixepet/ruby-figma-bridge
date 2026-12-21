# spec/session_diff_spec.rb — 会话快照差异引擎（从 test/test_session_diff.rb 迁移）
require "spec_helper"

RSpec.describe RubyFigmaBridge::SessionDiff do
  let(:old_xml) do
    <<~XML
      <canvas id="0:1" name="页面" x="0" y="0" width="0" height="0">
        <frame id="1:1" name="屏幕A" x="0" y="0" width="402" height="874">
          <frame id="1:2" name="00_背景/山水" x="0" y="0" width="402" height="874" />
          <text id="1:3" name="nav/标题" x="165" y="50" width="71" height="25" />
          <frame id="1:4" name="弹窗卡片" x="41" y="331" width="320" height="212">
            <text id="1:5" name="按钮/确定文字" x="200" y="380" width="40" height="20" />
          </frame>
        </frame>
      </canvas>
    XML
  end

  describe ".diff" do
    it "produces empty diff for identical states" do
      result = described_class.diff(old_xml, old_xml)
      expect(result.added).to be_empty
      expect(result.removed).to be_empty
      expect(result.modified).to be_empty
      expect(result.rebuilt).to be_empty
      expect(result.stats[:old_nodes]).to eq(6)
    end

    it "detects field modification" do
      new_xml = old_xml.sub('y="50"', 'y="70"').sub('name="nav/标题"', 'name="nav/主标题"')
      result = described_class.diff(old_xml, new_xml)
      expect(result.modified.length).to eq(1)
      m = result.modified[0]
      expect(m[:id]).to eq("1:3")
      fields = m[:changes].map { |c| c[:field] }.sort
      expect(fields).to eq(%w[name y])
      y_change = m[:changes].find { |c| c[:field] == "y" }
      expect(y_change[:old]).to eq(50.0)
      expect(y_change[:new]).to eq(70.0)
    end

    it "tolerates float epsilon noise" do
      new_xml = old_xml.sub('y="50"', 'y="50.005"')
      result = described_class.diff(old_xml, new_xml)
      expect(result.modified).to be_empty
    end

    it "detects meaningful float change" do
      new_xml = old_xml.sub('y="50"', 'y="50.5"')
      result = described_class.diff(old_xml, new_xml)
      expect(result.modified.length).to eq(1)
    end

    it "detects added and removed nodes" do
      new_xml = <<~XML
        <canvas id="0:1" name="页面" x="0" y="0" width="0" height="0">
          <frame id="1:1" name="屏幕A" x="0" y="0" width="402" height="874">
            <text id="1:3" name="nav/标题" x="165" y="50" width="71" height="25" />
            <frame id="1:4" name="弹窗卡片" x="41" y="331" width="320" height="212">
              <text id="1:5" name="按钮/确定文字" x="200" y="380" width="40" height="20" />
            </frame>
            <text id="1:9" name="toast/新提示" x="0" y="0" width="10" height="10" />
          </frame>
        </canvas>
      XML
      result = described_class.diff(old_xml, new_xml)
      expect(result.added.length).to eq(1)
      expect(result.added[0].id).to eq("1:9")
      expect(result.removed.length).to eq(1)
      expect(result.removed[0].id).to eq("1:2")
    end

    it "pairs rebuilt nodes by name when id changes" do
      new_xml = old_xml.sub('id="1:4"', 'id="9:4"').sub('id="1:5"', 'id="9:5"')
      result = described_class.diff(old_xml, new_xml)
      expect(result.added).to be_empty
      expect(result.removed).to be_empty
      expect(result.rebuilt.length).to eq(1)
      r = result.rebuilt[0]
      expect(r[:old_id]).to eq("1:4")
      expect(r[:new_id]).to eq("9:4")
      expect(r[:structure_same]).to be_truthy
    end

    it "detects structure change in rebuilt nodes" do
      new_xml = old_xml.sub('id="1:4"', 'id="9:4"').sub('id="1:5"', 'id="9:5"')
      new_xml = new_xml.sub('name="按钮/确定文字"', 'name="按钮/确认文字"')
      result = described_class.diff(old_xml, new_xml)
      expect(result.rebuilt.length).to eq(1)
      expect(result.rebuilt[0][:structure_same]).to be_falsey
      expect(result.rebuilt[0][:structure_diff_count]).to be > 0
    end

    it "tolerates trailing text in XML" do
      result = described_class.diff(old_xml + "IMPORTANT: blah", old_xml)
      expect(result.modified).to be_empty
    end
  end

  describe ".format_markdown" do
    it "always includes protocol block" do
      result = described_class.diff(old_xml, old_xml)
      md = described_class.format_markdown(result, meta: { node_id: "0:1", node_name: "页面" })
      expect(md).to include("本轮操作协议")
      expect(md).to include("新建 frame")
      expect(md).to include("永不覆盖")
      expect(md).not_to include("深思考模式：意图分析提示")
    end

    it "adds intent block in deep mode" do
      result = described_class.diff(old_xml, old_xml)
      md = described_class.format_markdown(result, meta: { node_id: "0:1", node_name: "页面", deep: true })
      expect(md).to include("深思考模式：意图分析提示")
      expect(md).to include("意图")
      expect(md).to include("本轮操作协议")
    end

    it "shows change details in report" do
      new_xml = old_xml.sub('y="50"', 'y="70"')
      result = described_class.diff(old_xml, new_xml)
      md = described_class.format_markdown(result, meta: { node_id: "0:1", node_name: "页面", snapshot_desc: "snap1", current_desc: "now" })
      expect(md).to include("人类修改检测")
      expect(md).to include("Δ+20")
      expect(md).to include("样式层提示")
    end
  end
end
