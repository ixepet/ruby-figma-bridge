# spec/figma_url_spec.rb — URL 解析（从 test/test_url.rb 迁移）
require "spec_helper"

RSpec.describe "RubyFigmaBridge.parse_figma_url / resolve_target" do
  describe "design URL with dash node-id" do
    subject(:parsed) { RubyFigmaBridge.parse_figma_url("https://www.figma.com/design/pR8mNv5KqXzGwY2JtCfL4D/Dashboard?node-id=10-5") }

    it "extracts file_key" do
      expect(parsed.file_key).to eq("pR8mNv5KqXzGwY2JtCfL4D")
    end

    it "converts dash to colon in node_id" do
      expect(parsed.node_id).to eq("10:5")
    end

    it "identifies kind as design" do
      expect(parsed.kind).to eq("design")
    end

    it "is not make or branch" do
      expect(parsed.is_make).to be_falsey
      expect(parsed.is_branch).to be_falsey
    end
  end

  describe "encoded colon node-id" do
    it "decodes %3A to colon" do
      parsed = RubyFigmaBridge.parse_figma_url("https://figma.com/design/ABC123/MyFile?node-id=123%3A456")
      expect(parsed.node_id).to eq("123:456")
    end
  end

  describe "no node-id" do
    it "returns nil node_id" do
      expect(RubyFigmaBridge.parse_figma_url("https://www.figma.com/design/ABC123/MyFile").node_id).to be_nil
    end
  end

  describe "branch URL" do
    subject(:parsed) { RubyFigmaBridge.parse_figma_url("https://www.figma.com/design/ABC123/branch/XYZ789/MyFile?node-id=1-2") }

    it "uses branch key as file_key" do
      expect(parsed.file_key).to eq("XYZ789")
    end

    it "parses node_id" do
      expect(parsed.node_id).to eq("1:2")
    end

    it "is_branch is true" do
      expect(parsed.is_branch).to be_truthy
    end
  end

  describe "make URL" do
    subject(:parsed) { RubyFigmaBridge.parse_figma_url("https://www.figma.com/make/MAKEKEY/SomeApp?node-id=5-6") }

    it "extracts make key" do
      expect(parsed.file_key).to eq("MAKEKEY")
    end

    it "is_make is true" do
      expect(parsed.is_make).to be_truthy
    end

    it "kind is make" do
      expect(parsed.kind).to eq("make")
    end
  end

  describe "resolve_target" do
    it "defaults make URL to 0:1" do
      expect(RubyFigmaBridge.resolve_target("https://www.figma.com/make/MAKEKEY/SomeApp"))
        .to eq({ file_key: "MAKEKEY", node_id: "0:1" })
    end

    it "raises for design URL without node-id" do
      expect { RubyFigmaBridge.resolve_target("https://www.figma.com/design/ABC123/File") }
        .to raise_error(ArgumentError)
    end
  end

  describe "non-figma host" do
    it "raises ArgumentError" do
      expect { RubyFigmaBridge.parse_figma_url("https://example.com/design/ABC/File?node-id=1-2") }
        .to raise_error(ArgumentError)
    end
  end

  describe "board and slides" do
    it "identifies board kind" do
      expect(RubyFigmaBridge.parse_figma_url("https://www.figma.com/board/BBB/Board?node-id=3-4").kind).to eq("board")
    end

    it "parses slides node_id" do
      expect(RubyFigmaBridge.parse_figma_url("https://www.figma.com/slides/Skey/x?node-id=7-8").node_id).to eq("7:8")
    end
  end
end
