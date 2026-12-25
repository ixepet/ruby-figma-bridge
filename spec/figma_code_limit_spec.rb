require "spec_helper"
require "open3"
require "rbconfig"
require "tempfile"

class CodeLimitFakeClient
  attr_reader :calls

  def initialize
    @calls = []
  end

  def call_tool(name, args)
    @calls << [name, args]
    name == "create_session" ? { "sessionId" => "test-session" } : { "ok" => true }
  end
end

RSpec.describe RubyFigmaBridge::Figma do
  it "accepts exactly 50,000 characters and sends the final code" do
    client = CodeLimitFakeClient.new
    figma = described_class.new(client, "KEY")
    code = "a" * 50_000
    result = figma.use_figma(code: code, description: "boundary")
    expect(result).to eq("ok" => true)
    expect(client.calls.map(&:first)).to eq(%w[create_session use_figma])
    expect(client.calls.last[1]["code"]).to eq(code)
  end

  it "rejects 50,001 characters before any MCP tool call" do
    client = CodeLimitFakeClient.new
    figma = described_class.new(client, "KEY")
    expect { figma.use_figma(code: "a" * 50_001, description: "overflow") }
      .to raise_error(RubyFigmaBridge::McpError, /50001.*50000/)
    expect(client.calls).to be_empty
  end

  it "counts UTF-8 characters rather than bytes and supports an explicit lower limit" do
    client = CodeLimitFakeClient.new
    figma = described_class.new(client, "KEY")
    code = "界" * 50_000
    expect(code.bytesize).to be > 50_000
    expect { figma.use_figma(code: code, description: "multibyte") }.not_to raise_error
    expect { figma.use_figma(code: "123456", description: "small", code_limit: 5) }
      .to raise_error(RubyFigmaBridge::McpError, /长度 6 超过.*上限 5/)
  end

  it "preflights an oversized code file before attempting a connection" do
    Tempfile.create(["overflow", ".js"]) do |file|
      file.write("a" * 50_001)
      file.flush
      out, err, status = Open3.capture3(
        RbConfig.ruby, "bin/ruby-figma-bridge", "write",
        "https://www.figma.com/design/KEY/File?node-id=1-2",
        "--code_file=#{file.path}", "--confirm=true"
      )
      expect(status.success?).to be(false)
      expect(out + err).to include("50001")
      expect(out + err).not_to include("连不上")
    end
  end
end
