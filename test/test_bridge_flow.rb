# test/test_bridge_flow.rb — v0.4 流程优化产物的测试：JS_KIT 辅助函数齐全、build_brief 可调用、doctor 检查项可用。
# 运行: ruby test/test_bridge_flow.rb
require "minitest/autorun"
require_relative "../lib/figma_bridge"

class TestBridgeFlow < Minitest::Test
  def test_js_kit_contains_battle_tested_helpers
    kit = FigmaBridge::JS_KIT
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
    refute_includes FigmaBridge::JS_KIT, '#{'
  end

  def test_build_brief_respond_to
    assert_respond_to FigmaBridge, :build_brief
  end

  def test_brief_args_of_build_brief
    m = FigmaBridge.method(:build_brief)
    # Ruby 2.6: 必填关键字参数是 :keyreq，可选是 :key
    params = m.parameters
    kw = params.select { |t, _| t == :key || t == :keyreq }.map { |_, n| n }
    assert_includes kw, :node_id
  end

  def test_new_commands_registered_in_config
    cfg = FigmaBridge.load_config
    skills = cfg["skills"] || {}
    %w[figma-brief figma-version figma-doctor].each do |cmd|
      assert skills.key?(cmd), "config 缺少 #{cmd}"
    end
  end

  def test_fidelity_checklist_shared
    assert FigmaBridge::FIDELITY_CHECKLIST.length >= 10
    assert FigmaBridge::FIDELITY_CHECKLIST.any? { |s| s.include?("截图") }
  end
end
