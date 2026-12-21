# test/test_session_diff.rb — 会话快照差异引擎测试：ID 匹配/增删改/重建配对/浮点容差/报告协议块。
# 运行: ruby test/test_session_diff.rb
require "minitest/autorun"
require_relative "../lib/ruby_figma_bridge"

class TestSessionDiff < Minitest::Test
  Diff = RubyFigmaBridge::SessionDiff

  OLD_XML = <<~XML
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

  def test_identical_states_produce_empty_diff
    result = Diff.diff(OLD_XML, OLD_XML)
    assert_empty result.added
    assert_empty result.removed
    assert_empty result.modified
    assert_empty result.rebuilt
    assert_equal 6, result.stats[:old_nodes]
  end

  def test_detects_field_modification
    new_xml = OLD_XML.sub('y="50"', 'y="70"').sub('name="nav/标题"', 'name="nav/主标题"')
    result = Diff.diff(OLD_XML, new_xml)
    assert_equal 1, result.modified.length
    m = result.modified[0]
    assert_equal "1:3", m[:id]
    fields = m[:changes].map { |c| c[:field] }.sort
    assert_equal %w[name y], fields
    y_change = m[:changes].find { |c| c[:field] == "y" }
    assert_equal 50.0, y_change[:old]
    assert_equal 70.0, y_change[:new]
  end

  def test_float_epsilon_tolerance
    new_xml = OLD_XML.sub('y="50"', 'y="50.005"')
    result = Diff.diff(OLD_XML, new_xml)
    assert_empty result.modified, "0.005 的浮点噪声应在容差内"

    new_xml2 = OLD_XML.sub('y="50"', 'y="50.5"')
    result2 = Diff.diff(OLD_XML, new_xml2)
    assert_equal 1, result2.modified.length, "0.5 的位移应被检测到"
  end

  def test_detects_added_and_removed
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
    result = Diff.diff(OLD_XML, new_xml)
    assert_equal 1, result.added.length
    assert_equal "1:9", result.added[0].id
    assert_equal 1, result.removed.length
    assert_equal "1:2", result.removed[0].id
  end

  def test_rebuilt_pairing_by_name_when_id_changes
    # 模拟整帧重 clone：旧 ID 1:4 消失，新 ID 9:4 出现，名称与子树完全一致
    new_xml = OLD_XML.sub('id="1:4"', 'id="9:4"').sub('id="1:5"', 'id="9:5"')
    result = Diff.diff(OLD_XML, new_xml)
    assert_empty result.added, "重建节点不应被误报为新增"
    assert_empty result.removed, "重建节点不应被误报为删除"
    assert_equal 1, result.rebuilt.length
    r = result.rebuilt[0]
    assert_equal "1:4", r[:old_id]
    assert_equal "9:4", r[:new_id]
    assert r[:structure_same], "子树一致应判定为结构一致的重建"
  end

  def test_rebuilt_with_structure_change
    new_xml = OLD_XML.sub('id="1:4"', 'id="9:4"').sub('id="1:5"', 'id="9:5"')
    new_xml = new_xml.sub('name="按钮/确定文字"', 'name="按钮/确认文字"')
    result = Diff.diff(OLD_XML, new_xml)
    assert_equal 1, result.rebuilt.length
    refute result.rebuilt[0][:structure_same]
    assert result.rebuilt[0][:structure_diff_count] > 0
  end

  def test_format_markdown_always_includes_protocol_block
    result = Diff.diff(OLD_XML, OLD_XML)
    md = Diff.format_markdown(result, meta: { node_id: "0:1", node_name: "页面" })
    assert_includes md, "本轮操作协议"
    assert_includes md, "新建 frame"
    assert_includes md, "永不覆盖"
    refute_includes md, "深思考模式：意图分析提示"
  end

  def test_deep_mode_adds_intent_block
    result = Diff.diff(OLD_XML, OLD_XML)
    md = Diff.format_markdown(result, meta: { node_id: "0:1", node_name: "页面", deep: true })
    assert_includes md, "深思考模式：意图分析提示"
    assert_includes md, "意图"
    assert_includes md, "本轮操作协议"
  end

  def test_report_shows_change_details
    new_xml = OLD_XML.sub('y="50"', 'y="70"')
    result = Diff.diff(OLD_XML, new_xml)
    md = Diff.format_markdown(result, meta: { node_id: "0:1", node_name: "页面", snapshot_desc: "snap1", current_desc: "now" })
    assert_includes md, "人类修改检测"
    assert_includes md, "Δ+20"
    assert_includes md, "样式层提示"
  end

  def test_trailing_text_in_xml_is_tolerated
    result = Diff.diff(OLD_XML + "IMPORTANT: blah", OLD_XML)
    assert_empty result.modified
  end
end
