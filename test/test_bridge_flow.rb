# test/test_bridge_flow.rb — v0.4 流程优化产物的测试：JS_KIT 辅助函数齐全、build_brief 可调用、doctor 检查项可用。
# 运行: ruby test/test_bridge_flow.rb
require "minitest/autorun"
require_relative "../lib/ruby_figma_bridge"

class TestBridgeFlow < Minitest::Test
  def test_js_kit_contains_battle_tested_helpers
    kit = RubyFigmaBridge::JS_KIT
    # 来自 debug log 的关键修复手法
    %w[pickFont mkText cloneOf absOf fixChildren bindPaint coverText findPetImages centerText].each do |h|
      assert_includes kit, h, "JS_KIT 缺少 #{h}"
    end
    assert_includes kit, "String.fromCharCode(10)", "JS_KIT 应规避 \\n 转义问题"
    assert_includes kit, "VARIABLE_ALIAS", "JS_KIT 应使用 paint.boundVariables 绑定变量"
    assert_includes kit, "boundVariables", "JS_KIT 应含 boundVariables"
    # v4 坑：effects 缺 blendMode 整段校验失败且被 try/catch 静默吞掉
    assert_includes kit, 'blendMode: "NORMAL"', "JS_KIT shadow 应带 blendMode（v4 静默失败坑）"
    assert_includes kit, "cloneInto", "JS_KIT 应含 cloneInto（v4 整帧 clone 当弹窗背景）"
    assert_includes kit, "byName", "JS_KIT 应含 byName 按名寻址（命名即地址）"
  end

  def test_js_kit_is_heredoc_safe
    # 单引号 heredoc 不应留下 Ruby 插值痕迹
    refute_includes RubyFigmaBridge::JS_KIT, '#{'
  end

  def test_build_brief_respond_to
    assert_respond_to RubyFigmaBridge, :build_brief
  end

  def test_brief_args_of_build_brief
    m = RubyFigmaBridge.method(:build_brief)
    # Ruby 2.6: 必填关键字参数是 :keyreq，可选是 :key
    params = m.parameters
    kw = params.select { |t, _| t == :key || t == :keyreq }.map { |_, n| n }
    assert_includes kw, :node_id
  end

  def test_new_commands_registered_in_config
    cfg = RubyFigmaBridge.load_config
    skills = cfg["skills"] || {}
    %w[figma-brief figma-version figma-doctor].each do |cmd|
      assert skills.key?(cmd), "config 缺少 #{cmd}"
    end
  end

  def test_fidelity_checklist_shared
    assert RubyFigmaBridge::FIDELITY_CHECKLIST.length >= 10
    assert RubyFigmaBridge::FIDELITY_CHECKLIST.any? { |s| s.include?("截图") }
  end

  def test_sparse_response_detection_is_explicit
    assert RubyFigmaBridge.sparse_response?({ "sparse" => true })
    assert RubyFigmaBridge.sparse_response?({ "meta" => { "sparse" => true } })
    assert RubyFigmaBridge.sparse_response?({ "isSparse" => true })
    refute RubyFigmaBridge.sparse_response?({ "note" => "this design is sparse in detail" }), "文本里出现 sparse 不应误触发"
    refute RubyFigmaBridge.sparse_response?({ "sparse" => false })
    refute RubyFigmaBridge.sparse_response?("sparse string response")
    refute RubyFigmaBridge.sparse_response?(nil)
  end

  def test_metadata_child_ids_uses_layer_lint_parser
    xml = <<~XML
      <canvas id="0:1" name="页面" x="0" y="0" width="0" height="0">
        <frame id="1:1" name="屏幕" x="0" y="0" width="402" height="874">
          <text id="1:2" name="nav/标题" x="1" y="2" width="3" height="4" />
          <frame id="1:3" name="卡片" x="0" y="0" width="10" height="10">
            <text id="1:4" name="宠物名" x="0" y="0" width="5" height="5" />
          </frame>
        </frame>
      </canvas>IMPORTANT: 尾部说明文本含有 id="9:9" 不应被提取
    XML
    ids = RubyFigmaBridge.metadata_child_ids(xml, "0:1")
    assert_equal %w[1:1 1:2 1:3 1:4], ids.sort
    refute_includes ids, "9:9", "尾部说明文本里的 id 不应被正则误提取"
  end

  def test_js_kit_hex_supports_three_digit
    kit = RubyFigmaBridge::JS_KIT
    assert_includes kit, "s.length === 3", "JS_KIT hex 应支持 3 位色值展开"
    assert_includes kit, "console.warn", "JS_KIT shadow 失败应告警而非静默"
  end
end
