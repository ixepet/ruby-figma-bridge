# test/test_layer_lint.rb — 图层组织体检引擎测试：每条规则 R1-R8 都有 fixture 覆盖。
# 运行: ruby test/test_layer_lint.rb
require "minitest/autorun"
require "tempfile"
require_relative "../lib/ruby_figma_bridge"

class TestLayerLint < Minitest::Test
  Lint = RubyFigmaBridge::LayerLint

  # 规范合规的屏幕：分区前缀齐全且有序，背景区内允许默认名（降级 info）
  FIXTURE_CLEAN = <<~XML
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

  # 违规集合：R1 缺前缀 / R2 前缀乱序 / R3 内容区默认名 / R5 浮层后出现背景 / R6 toast 不置顶 / R7 根下文本 / R8 空帧
  FIXTURE_VIOLATIONS = <<~XML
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

  # 弹窗页缺少背景克隆帧（R4）
  FIXTURE_MODAL_NO_BG = <<~XML
    <frame id="3:1" name="弹窗-增加萌宠币" x="0" y="0" width="402" height="874">
      <rounded-rectangle id="3:2" name="遮罩/50%" x="0" y="0" width="402" height="874" />
      <frame id="3:3" name="弹窗卡片" x="31" y="232" width="340" height="384" />
    </frame>
  XML

  # 规范的弹窗页：背景克隆帧 + 遮罩 + 弹窗卡片 + toast（R4/R5/R6 全通过，浮层命名豁免 R1）
  FIXTURE_MODAL_OK = <<~XML
    <frame id="4:1" name="弹窗-确认更换" x="0" y="0" width="402" height="874">
      <frame id="4:2" name="背景/养宠情况列表页" x="0" y="0" width="402" height="874" />
      <rounded-rectangle id="4:3" name="遮罩/50%" x="0" y="0" width="402" height="874" />
      <frame id="4:4" name="弹窗卡片" x="41" y="331" width="320" height="212" />
      <rounded-rectangle id="4:5" name="toast/输入值为空底" x="126" y="184" width="150" height="36" />
      <text id="4:6" name="toast/输入值为空文字" x="126" y="184" width="100" height="36" />
    </frame>
  XML

  # 隐藏节点 + 尾部说明文本
  FIXTURE_HIDDEN_TAIL = <<~XML
    <canvas id="5:1" name="页面" x="0" y="0" width="0" height="0">
      <frame id="5:2" name="Rectangle 1" x="0" y="0" width="100" height="100" hidden="true">
        <rounded-rectangle id="5:3" name="Rectangle 2" x="0" y="0" width="10" height="10" />
      </frame>
    </canvas>IMPORTANT: After you call this tool, you MUST call get_design_context.
  XML

  def issues_of(report, rule, severity = nil)
    report[:issues].select { |i| i.rule == rule && (severity.nil? || i.severity == severity) }
  end

  def test_extract_xml_strips_trailing_text
    xml = Lint.extract_xml(FIXTURE_HIDDEN_TAIL)
    assert xml.end_with?("</canvas>"), "应裁掉 </canvas> 之后的说明文本"
    refute_includes xml, "IMPORTANT"
  end

  def test_parse_tree_builds_hierarchy_and_path
    root = Lint.parse_tree(FIXTURE_CLEAN)
    assert_equal "屏幕A", root.name
    card = root.children[2].children[0]
    assert_equal "学生卡片/张小明-RENO", card.name
    assert_equal root, card.parent.parent
    assert_includes card.path, "屏幕A / 02_内容/卡片组 / 学生卡片/张小明-RENO"
  end

  def test_clean_fixture_has_no_error_or_warn
    report = Lint.lint_metadata(FIXTURE_CLEAN)
    assert_empty issues_of(report, "R1"), "合规屏幕不应触发 R1: #{report[:issues].map(&:message)}"
    assert_empty issues_of(report, "R2")
    assert_empty report[:issues].select { |i| i.severity == "error" }
    assert_empty report[:issues].select { |i| i.severity == "warn" }
    # 背景区默认名降级为 info
    assert_equal 1, issues_of(report, "R3", "info").length
  end

  def test_r1_zone_prefix_missing
    report = Lint.lint_metadata(FIXTURE_VIOLATIONS)
    r1 = issues_of(report, "R1", "warn")
    assert_equal 2, r1.length, "学生卡片/甲、学生卡片/乙 应缺前缀告警"
    assert r1.any? { |i| i.node_name == "学生卡片/甲" }
  end

  def test_r1_single_frame_container_not_checked
    report = Lint.lint_metadata(FIXTURE_MODAL_NO_BG)
    assert_empty issues_of(report, "R1"), "单帧子容器不检查 R1"
  end

  def test_r1_modal_overlay_names_exempt
    report = Lint.lint_metadata(FIXTURE_MODAL_OK)
    assert_empty issues_of(report, "R1"), "背景/弹窗卡片 等浮层模式命名应豁免 R1"
  end

  def test_r2_prefix_order_inversion
    report = Lint.lint_metadata(FIXTURE_VIOLATIONS)
    assert_equal 2, issues_of(report, "R2", "warn").length, "02 后出现 01、00 应各告警一次"
  end

  def test_r3_default_name_content_zone_warns
    report = Lint.lint_metadata(FIXTURE_VIOLATIONS)
    r3 = issues_of(report, "R3", "warn")
    assert_equal 1, r3.length
    assert_equal "Rectangle 999", r3[0].node_name
  end

  def test_r4_modal_without_background_frame
    report = Lint.lint_metadata(FIXTURE_MODAL_NO_BG)
    r4 = issues_of(report, "R4", "warn")
    assert_equal 1, r4.length
    assert_includes r4[0].message, "背景"
  end

  def test_r4_modal_with_background_clone_passes
    report = Lint.lint_metadata(FIXTURE_MODAL_OK)
    assert_empty issues_of(report, "R4")
    assert_empty report[:issues].select { |i| i.severity == "error" }
    assert_empty issues_of(report, "R5")
    assert_empty issues_of(report, "R6")
  end

  def test_r5_overlay_followed_by_background_is_error
    report = Lint.lint_metadata(FIXTURE_VIOLATIONS)
    r5 = issues_of(report, "R5", "error")
    assert r5.length >= 1, "遮罩之后出现 00_背景 应报 error"
    assert r5.any? { |i| i.node_name == "遮罩/50%" }
  end

  def test_r6_toast_not_on_top
    report = Lint.lint_metadata(FIXTURE_VIOLATIONS)
    r6 = issues_of(report, "R6", "warn")
    assert_equal 1, r6.length
    assert_equal "toast/早提示", r6[0].node_name
  end

  def test_r7_root_text_and_r8_empty_frame_are_info
    report = Lint.lint_metadata(FIXTURE_VIOLATIONS)
    assert_equal 1, issues_of(report, "R7", "info").length
    assert issues_of(report, "R8", "info").length >= 1
    assert_empty report[:issues].select { |i| i.severity == "error" && i.rule == "R7" }
  end

  def test_hidden_nodes_are_skipped
    report = Lint.lint_metadata(FIXTURE_HIDDEN_TAIL)
    assert_equal 1, report[:stats][:nodes], "隐藏节点及其子树应被跳过"
    assert_empty report[:issues]
  end

  def test_strict_escalates_warn_to_error
    report = Lint.lint_metadata(FIXTURE_VIOLATIONS, strict: true)
    assert report[:issues].any? { |i| i.rule == "R1" && i.severity == "error" }, "strict 下 R1 warn 应升级为 error"
    assert report[:strict]
  end

  def test_stats_addressable_ratio
    report = Lint.lint_metadata(FIXTURE_CLEAN)
    stats = report[:stats]
    assert stats[:nodes] > 0
    assert_equal stats[:nodes], stats[:addressable] + stats[:default_names]
  end

  def test_format_markdown_renders_summary_and_rules
    report = Lint.lint_metadata(FIXTURE_VIOLATIONS)
    md = Lint.format_markdown(report, title: "测试报告")
    assert_includes md, "# 测试报告"
    assert_includes md, "问题汇总"
    assert_includes md, "R5"
    assert_includes md, "通过的检查"
  end

  def test_lint_file_offline_mode
    Tempfile.create(["meta", ".xml"]) do |f|
      f.write(FIXTURE_CLEAN)
      f.flush
      report = Lint.lint_file(f.path)
      assert_equal "屏幕A", report[:root].name
      assert_empty report[:issues].select { |i| i.severity == "error" }
    end
  end

  def test_invalid_input_raises
    assert_raises(ArgumentError) { Lint.lint_metadata("不是 XML 的内容") }
  end

  def test_r2_duplicate_prefix_warns
    xml = <<~XML
      <frame id="d:1" name="屏幕" x="0" y="0" width="402" height="874">
        <frame id="d:2" name="02_内容/甲" x="0" y="0" width="100" height="100" />
        <frame id="d:3" name="02_内容/乙" x="0" y="100" width="100" height="100" />
        <frame id="d:4" name="03_底栏/丙" x="0" y="200" width="100" height="100" />
      </frame>
    XML
    report = Lint.lint_metadata(xml)
    dups = issues_of(report, "R2", "warn").select { |i| i.message.include?("重复") }
    assert_equal 1, dups.length, "02 前缀重复应告警一次"
    assert_includes dups[0].message, "02_内容/甲"
  end

  def test_english_overlay_and_modal_names_recognized
    xml = <<~XML
      <frame id="e:1" name="Modal-Confirm" x="0" y="0" width="402" height="874">
        <frame id="e:2" name="background/list" x="0" y="0" width="402" height="874" />
        <rounded-rectangle id="e:3" name="mask/50%" x="0" y="0" width="402" height="874" />
        <frame id="e:4" name="modal-card" x="41" y="331" width="320" height="212" />
        <rounded-rectangle id="e:5" name="toast/msg" x="126" y="184" width="150" height="36" />
        <text id="e:6" name="toast/msg-text" x="126" y="184" width="100" height="36" />
      </frame>
    XML
    report = Lint.lint_metadata(xml)
    assert_empty issues_of(report, "R4"), "英文 modal 命名+background 子帧应通过 R4"
    assert_empty issues_of(report, "R5"), "英文 mask/toast 命名应被 R5 识别且 z 序正确"
    assert_empty issues_of(report, "R6"), "英文 toast应在最后两位"
  end

  def test_english_overlay_zorder_violation_detected
    xml = <<~XML
      <frame id="f:1" name="屏幕" x="0" y="0" width="402" height="874">
        <rounded-rectangle id="f:2" name="mask/50%" x="0" y="0" width="402" height="874" />
        <frame id="f:3" name="background/late" x="0" y="0" width="402" height="874" />
      </frame>
    XML
    report = Lint.lint_metadata(xml)
    assert_equal 1, issues_of(report, "R5", "error").length, "英文 mask 后出现 background 应报 error"
  end

  def test_extract_xml_with_prefix_text_containing_lt
    xml = Lint.extract_xml('说明：见 <https://example.com/a?b=<c> 然后 <canvas id="1:1" name="页面"><text id="1:2" name="t" /></canvas>尾部说明')
    assert xml.start_with?("<canvas"), "应跳过说明文本中的 <，从 <canvas 开始"
    assert xml.end_with?("</canvas>")
  end

  def test_extract_xml_with_xml_declaration
    xml = Lint.extract_xml('<?xml version="1.0"?><canvas id="1:1" name="页面"><text id="1:2" name="t" /></canvas>尾部')
    assert xml.start_with?("<canvas"), "应跳过 <?xml?> 声明"
    root = Lint.parse_tree(xml)
    assert_equal "页面", root.name
  end

  def test_long_names_are_truncated_in_report
    long_name = "很长的备注文本" * 20
    xml = <<~XML
      <canvas id="9:1" name="页面" x="0" y="0" width="0" height="0">
        <text id="9:2" name="#{long_name}" x="0" y="0" width="100" height="20" />
      </canvas>
    XML
    md = Lint.format_markdown(Lint.lint_metadata(xml), title: "截断测试")
    assert_includes md, "…", "超长名称应以省略号截断"
    refute_includes md, long_name, "完整超长名称不应出现在报告中"
  end
end
