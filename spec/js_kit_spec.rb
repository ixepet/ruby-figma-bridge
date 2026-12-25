require "spec_helper"
require "open3"
require "tempfile"

RSpec.describe "RubyFigmaBridge::JS_KIT" do
  it "never assigns the read-only Figma children property" do
    expect(RubyFigmaBridge::JS_KIT).not_to match(/\.children\s*=/)
    expect(RubyFigmaBridge::JS_KIT).to include("insertChild")
    expect(RubyFigmaBridge::JS_KIT).to include("layoutMode 转换后验证失败")
  end

  it "passes behavioral tests with a read-only-children Figma mock" do
    skip "node 不可用" unless system("node --version >/dev/null 2>&1")
    harness = File.expand_path("js_kit_harness.js", __dir__)
    Tempfile.create(["js_kit", ".js"]) do |file|
      file.write(RubyFigmaBridge::JS_KIT)
      file.flush
      out, err, status = Open3.capture3("node", harness, file.path)
      expect(status.success?).to be(true), "JS harness failed:\n#{out}\n#{err}"
      expect(out).to include("JS_KIT_BEHAVIOR_OK")
    end
  end
end
