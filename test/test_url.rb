# test/test_url.rb — parse_figma_url / resolve_target 单测（不需要连 Figma）。
# 运行: ruby test/test_url.rb
require "minitest/autorun"
require_relative "../lib/ruby_figma_bridge/figma_url"

class TestFigmaUrl < Minitest::Test
  def test_design_with_dash_node_id
    p = RubyFigmaBridge.parse_figma_url("https://www.figma.com/design/pR8mNv5KqXzGwY2JtCfL4D/Dashboard?node-id=10-5")
    assert_equal "pR8mNv5KqXzGwY2JtCfL4D", p.file_key
    assert_equal "10:5", p.node_id
    assert_equal "design", p.kind
    refute p.is_make
    refute p.is_branch
  end

  def test_encoded_colon_node_id
    p = RubyFigmaBridge.parse_figma_url("https://figma.com/design/ABC123/MyFile?node-id=123%3A456")
    assert_equal "123:456", p.node_id
  end

  def test_no_node_id_is_nil
    assert_nil RubyFigmaBridge.parse_figma_url("https://www.figma.com/design/ABC123/MyFile").node_id
  end

  def test_branch_url_uses_branch_key
    p = RubyFigmaBridge.parse_figma_url("https://www.figma.com/design/ABC123/branch/XYZ789/MyFile?node-id=1-2")
    assert_equal "XYZ789", p.file_key
    assert_equal "1:2", p.node_id
    assert p.is_branch
  end

  def test_make_url
    p = RubyFigmaBridge.parse_figma_url("https://www.figma.com/make/MAKEKEY/SomeApp?node-id=5-6")
    assert_equal "MAKEKEY", p.file_key
    assert p.is_make
    assert_equal "make", p.kind
  end

  def test_resolve_target_make_defaults_to_0_1
    assert_equal({ file_key: "MAKEKEY", node_id: "0:1" },
                 RubyFigmaBridge.resolve_target("https://www.figma.com/make/MAKEKEY/SomeApp"))
  end

  def test_resolve_target_design_without_node_id_raises
    assert_raises(ArgumentError) do
      RubyFigmaBridge.resolve_target("https://www.figma.com/design/ABC123/File")
    end
  end

  def test_non_figma_host_raises
    assert_raises(ArgumentError) do
      RubyFigmaBridge.parse_figma_url("https://example.com/design/ABC/File?node-id=1-2")
    end
  end

  def test_board_and_slides
    assert_equal "board", RubyFigmaBridge.parse_figma_url("https://www.figma.com/board/BBB/Board?node-id=3-4").kind
    assert_equal "7:8", RubyFigmaBridge.parse_figma_url("https://www.figma.com/slides/Skey/x?node-id=7-8").node_id
  end
end
