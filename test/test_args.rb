# test/test_args.rb — 命令行参数解析单测。
# 运行: ruby test/test_args.rb
require "minitest/autorun"
require_relative "../lib/figma_bridge/args"

class TestArgs < Minitest::Test
  def test_positional_url
    assert_equal({ "url" => "https://www.figma.com/design/K/F?node-id=1-2" },
                 FigmaBridge::Args.parse(["https://www.figma.com/design/K/F?node-id=1-2"]))
  end

  def test_dash_flags_with_json_coercion
    args = FigmaBridge::Args.parse([
      "https://www.figma.com/design/K/F?node-id=1-2",
      "--max_dimension=4096", "--with_motion=true", "--resolved=false",
      "--out=shot.png", "--mappings=[{\"nodeId\":\"1:2\"}]"
    ])
    assert_equal 4096, args["max_dimension"]
    assert_equal true, args["with_motion"]
    assert_equal false, args["resolved"]
    assert_equal "shot.png", args["out"]
    assert_equal [{ "nodeId" => "1:2" }], args["mappings"]
  end

  def test_dash_in_key_becomes_underscore
    args = FigmaBridge::Args.parse(["--max-dimension=100"])
    assert_equal 100, args["max_dimension"]
  end

  def test_empty_argv
    assert_equal({}, FigmaBridge::Args.parse([]))
  end
end
