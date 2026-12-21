# spec/args_spec.rb — 命令行参数解析（从 test/test_args.rb 迁移）
require "spec_helper"

RSpec.describe RubyFigmaBridge::Args do
  describe ".parse" do
    it "parses positional url" do
      result = described_class.parse(["https://www.figma.com/design/K/F?node-id=1-2"])
      expect(result).to eq({ "url" => "https://www.figma.com/design/K/F?node-id=1-2" })
    end

    it "parses --key=value with JSON coercion" do
      args = described_class.parse([
        "https://www.figma.com/design/K/F?node-id=1-2",
        "--max_dimension=4096", "--with_motion=true", "--resolved=false",
        "--out=shot.png", "--mappings=[{\"nodeId\":\"1:2\"}]"
      ])
      expect(args["max_dimension"]).to eq(4096)
      expect(args["with_motion"]).to eq(true)
      expect(args["resolved"]).to eq(false)
      expect(args["out"]).to eq("shot.png")
      expect(args["mappings"]).to eq([{ "nodeId" => "1:2" }])
    end

    it "converts dash in key to underscore" do
      args = described_class.parse(["--max-dimension=100"])
      expect(args["max_dimension"]).to eq(100)
    end

    it "treats bare --flag as true" do
      args = described_class.parse(["--json", "--ping", "--verbose"])
      expect(args["json"]).to eq(true)
      expect(args["ping"]).to eq(true)
      expect(args["verbose"]).to eq(true)
    end

    it "still coerces --flag=value" do
      args = described_class.parse(["--json=true", "--ping=false", "--count=42"])
      expect(args["json"]).to eq(true)
      expect(args["ping"]).to eq(false)
      expect(args["count"]).to eq(42)
    end

    it "returns empty hash for empty argv" do
      expect(described_class.parse([])).to eq({})
    end
  end

  describe ".coerce" do
    it "parses JSON values" do
      expect(described_class.coerce("42")).to eq(42)
      expect(described_class.coerce("true")).to eq(true)
      expect(described_class.coerce("[1,2]")).to eq([1, 2])
      expect(described_class.coerce("{\"a\":1}")).to eq({ "a" => 1 })
    end

    it "returns string for non-JSON" do
      expect(described_class.coerce("hello")).to eq("hello")
      expect(described_class.coerce("shot.png")).to eq("shot.png")
    end

    it "returns nil for nil" do
      expect(described_class.coerce(nil)).to be_nil
    end
  end
end
