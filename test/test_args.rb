# test/test_args.rb — 命令行参数解析单测。
# 运行: ruby test/test_args.rb
require "minitest/autorun"
require_relative "../lib/ruby_figma_bridge/args"

class TestArgs < Minitest::Test
  def test_positional_url
    assert_equal({ "url" => "https://www.figma.com/design/K/F?node-id=1-2" },
                 RubyFigmaBridge::Args.parse(["https://www.figma.com/design/K/F?node-id=1-2"]))
  end

  def test_dash_flags_with_json_coercion
    args = RubyFigmaBridge::Args.parse([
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
    args = RubyFigmaBridge::Args.parse(["--max-dimension=100"])
    assert_equal 100, args["max_dimension"]
  end

  def test_bare_flag_is_true
    # 裸 --flag（无 =value）视为布尔 true（v0.8.1 起）
    args = RubyFigmaBridge::Args.parse(["--json", "--ping", "--verbose"])
    assert_equal true, args["json"]
    assert_equal true, args["ping"]
    assert_equal true, args["verbose"]
  end

  def test_bare_flag_with_value_still_coerces
    # --flag=value 仍走 JSON coerce
    args = RubyFigmaBridge::Args.parse(["--json=true", "--ping=false", "--count=42"])
    assert_equal true, args["json"]
    assert_equal false, args["ping"]
    assert_equal 42, args["count"]
  end

  def test_empty_argv
    assert_equal({}, RubyFigmaBridge::Args.parse([]))
  end
end
