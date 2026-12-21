# spec/mcp_client_spec.rb — MCP 客户端端到端（mock server，从 test/test_mcp_client.rb 迁移）
require "spec_helper"
require "socket"
require "json"

# Mock MCP Server：本地 TCPServer 模拟 MCP Streamable-HTTP
class MockMcpServer
  attr_reader :port, :requests

  def initialize
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.addr[1]
    @requests = []
    @thread = Thread.new { loop { handle(@server.accept) } }
  end

  def stop
    @thread.kill
    @server.close
  end

  private

  def handle(sock)
    request_line = sock.gets
    return sock.close unless request_line
    headers = {}
    while (line = sock.gets) && line != "\r\n"
      k, v = line.chomp.split(": ", 2)
      headers[k.downcase] = v
    end
    body = sock.read(headers["content-length"].to_i) || ""
    req = JSON.parse(body)
    @requests << { method: req["method"], headers: headers, params: req["params"] }

    case req["method"]
    when "initialize"
      respond(sock, 200, "application/json", JSON.generate({
        "jsonrpc" => "2.0", "id" => req["id"],
        "result" => { "protocolVersion" => "2025-06-18",
                       "serverInfo" => { "name" => "mock-figma", "version" => "0.0.1" },
                       "capabilities" => { "tools" => {} } }
      }), { "mcp-session-id" => "mock-session-abc" })
    when "notifications/initialized"
      respond(sock, 202, "application/json", "", {})
    when "tools/list"
      respond(sock, 200, "application/json", JSON.generate({
        "jsonrpc" => "2.0", "id" => req["id"],
        "result" => { "tools" => [
          { "name" => "get_design_context", "description" => "mock", "inputSchema" => { "type" => "object" } },
          { "name" => "sse_tool", "description" => "返回 SSE", "inputSchema" => { "type" => "object" } }
        ] }
      }))
    when "tools/call"
      name = req["params"]["name"]
      if name == "sse_tool"
        data = JSON.generate({ "jsonrpc" => "2.0", "id" => req["id"],
                               "result" => { "content" => [{ "type" => "text", "text" => "{\"ok\":true}" }] } })
        respond(sock, 200, "text/event-stream", "event: message\ndata: #{data}\n\n")
      elsif name == "unauthorized_tool"
        respond(sock, 401, "text/plain", "Unauthorized: bad token")
      elsif name == "server_error_tool"
        respond(sock, 500, "text/html", "<html><body>Internal Server Error</body></html>")
      elsif name == "bad_json_tool"
        respond(sock, 200, "application/json", "this is not json")
      else
        text = JSON.generate({ "echo" => req["params"]["arguments"],
                               "session_seen" => headers["mcp-session-id"] })
        respond(sock, 200, "application/json", JSON.generate({
          "jsonrpc" => "2.0", "id" => req["id"],
          "result" => { "content" => [{ "type" => "text", "text" => text }] }
        }))
      end
    else
      respond(sock, 200, "application/json", JSON.generate({
        "jsonrpc" => "2.0", "id" => req["id"], "error" => { "code" => -32601, "message" => "unknown method" }
      }))
    end
    sock.close
  rescue => e
    warn "mock server error: #{e.message}"
    sock.close rescue nil
  end

  def respond(sock, code, content_type, body, extra = {})
    reason = { 200 => "OK", 202 => "Accepted", 401 => "Unauthorized", 500 => "Internal Server Error" }[code] || "OK"
    sock.write "HTTP/1.1 #{code} #{reason}\r\n"
    sock.write "Content-Type: #{content_type}\r\n"
    sock.write "Content-Length: #{body.bytesize}\r\n"
    extra.each { |k, v| sock.write "#{k}: #{v}\r\n" }
    sock.write "Connection: close\r\n\r\n"
    sock.write body
  end
end

RSpec.describe RubyFigmaBridge::McpClient do
  before(:each) do
    @server = MockMcpServer.new
    @client = described_class.new(url: "http://127.0.0.1:#{@server.port}/mcp",
                                   bearer_token: "TEST_TOKEN")
  end

  after(:each) do
    @server.stop
  end

  describe "initialize handshake" do
    it "captures server info and session id" do
      @client.connect!
      expect(@client.server_info).to eq({ "name" => "mock-figma", "version" => "0.0.1" })
      expect(@client.session_id).to eq("mock-session-abc")
    end

    it "sends Authorization header" do
      @client.connect!
      init_req = @server.requests.find { |r| r[:method] == "initialize" }
      expect(init_req[:headers]["authorization"]).to eq("Bearer TEST_TOKEN")
    end
  end

  describe "tools/call" do
    before { @client.connect! }

    it "sends session id and unwraps result" do
      result = @client.call_tool("get_design_context", "fileKey" => "K", "nodeId" => "1:2")
      data = described_class.unwrap(result)
      expect(data["echo"]).to eq({ "fileKey" => "K", "nodeId" => "1:2" })
      expect(data["session_seen"]).to eq("mock-session-abc")
    end

    it "parses SSE response" do
      result = @client.call_tool("sse_tool", {})
      expect(described_class.unwrap(result)).to eq({ "ok" => true })
    end

    it "raises McpError for JSON-RPC error" do
      expect { @client.send(:rpc, "no/such_method", {}) }.to raise_error(RubyFigmaBridge::McpError)
    end
  end

  describe "tools/list" do
    it "returns tool list" do
      @client.connect!
      tools = @client.list_tools
      expect(tools.map { |t| t["name"] }).to eq(%w[get_design_context sse_tool])
    end
  end

  describe "HTTP error handling" do
    before { @client.connect! }

    it "raises McpError with status for 401 non-JSON" do
      expect { @client.call_tool("unauthorized_tool", {}) }
        .to raise_error(RubyFigmaBridge::McpError) { |err|
          expect(err.message).to include("401")
          expect(err.message).to include("Unauthorized")
          expect(err.message).not_to include("JSON::ParserError")
        }
    end

    it "raises McpError with status for 500 HTML body" do
      expect { @client.call_tool("server_error_tool", {}) }
        .to raise_error(RubyFigmaBridge::McpError) { |err|
          expect(err.message).to include("500")
          expect(err.message).to include("Internal Server Error")
        }
    end

    it "raises friendly McpError for 200 with invalid JSON" do
      expect { @client.call_tool("bad_json_tool", {}) }
        .to raise_error(RubyFigmaBridge::McpError) { |err|
          expect(err.message).to include("不是合法 JSON")
        }
    end
  end

  describe "auth header styles (v0.12.7)" do
    def client_with(style, token = "TEST_TOKEN")
      described_class.new(url: "http://127.0.0.1:#{@server.port}/mcp",
                          bearer_token: token, auth_header: style)
    end

    it "defaults to bearer for backward compatibility" do
      c = described_class.new(url: "http://127.0.0.1:#{@server.port}/mcp", bearer_token: "T")
      c.connect!
      init_req = @server.requests.find { |r| r[:method] == "initialize" }
      expect(init_req[:headers]["authorization"]).to eq("Bearer T")
    end

    it "auto detects figd_* personal access tokens" do
      client_with("auto", "figd_TEST").connect!
      init_req = @server.requests.find { |r| r[:method] == "initialize" }
      expect(init_req[:headers]["x-figma-token"]).to eq("figd_TEST")
      expect(init_req[:headers]).not_to have_key("authorization")
    end

    it "explicit bearer stays strict even for figd_* tokens" do
      client_with("bearer", "figd_TEST").connect!
      init_req = @server.requests.find { |r| r[:method] == "initialize" }
      expect(init_req[:headers]["authorization"]).to eq("Bearer figd_TEST")
      expect(init_req[:headers]).not_to have_key("x-figma-token")
    end

    it "sends X-Figma-Token for figd_* personal access tokens" do
      client_with("x-figma-token", "figd_TEST").connect!
      init_req = @server.requests.find { |r| r[:method] == "initialize" }
      expect(init_req[:headers]["x-figma-token"]).to eq("figd_TEST")
      expect(init_req[:headers]).not_to have_key("authorization")
    end

    it "sends no auth header with none" do
      client_with("none").connect!
      init_req = @server.requests.find { |r| r[:method] == "initialize" }
      expect(init_req[:headers]).not_to have_key("authorization")
      expect(init_req[:headers]).not_to have_key("x-figma-token")
    end

    it "raises McpError for unknown style" do
      expect { client_with("magick") }.to raise_error(RubyFigmaBridge::McpError, /auth_header/)
    end
  end

  describe "proxy resolution (v0.13.0)" do
    PROXY_KEYS = %w[HTTP_PROXY HTTPS_PROXY http_proxy https_proxy NO_PROXY no_proxy].freeze
    around(:each) do |ex|
      saved = PROXY_KEYS.to_h { |k| [k, ENV[k]] }
      PROXY_KEYS.each { |k| ENV.delete(k) }
      ex.run
    ensure
      saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    end

    def client_for(url, proxy: "env")
      described_class.new(url: url, proxy: proxy)
    end

    it "no proxy env means direct connection" do
      expect(client_for("https://mcp.figma.com/mcp").send(:proxy_for_target)).to be_nil
    end

    it "picks HTTPS_PROXY for https targets" do
      ENV["HTTPS_PROXY"] = "http://127.0.0.1:7890"
      pr = client_for("https://mcp.figma.com/mcp").send(:proxy_for_target)
      expect([pr.host, pr.port]).to eq(["127.0.0.1", 7890])
    end

    it "picks HTTP_PROXY for http targets" do
      ENV["HTTP_PROXY"] = "http://proxy.internal:8080"
      pr = client_for("http://127.0.0.1:3845/mcp").send(:proxy_for_target)
      expect(pr.host).to eq("proxy.internal")
    end

    it "NO_PROXY suffix match bypasses proxy" do
      ENV["HTTPS_PROXY"] = "http://127.0.0.1:7890"
      ENV["NO_PROXY"] = "localhost,.figma.com"
      expect(client_for("https://mcp.figma.com/mcp").send(:proxy_for_target)).to be_nil
    end

    it "NO_PROXY * bypasses everything" do
      ENV["HTTPS_PROXY"] = "http://127.0.0.1:7890"
      ENV["NO_PROXY"] = "*"
      expect(client_for("https://mcp.figma.com/mcp").send(:proxy_for_target)).to be_nil
    end

    it "proxy=none ignores env vars" do
      ENV["HTTPS_PROXY"] = "http://127.0.0.1:7890"
      expect(client_for("https://mcp.figma.com/mcp", proxy: "none").send(:proxy_for_target)).to be_nil
    end

    it "explicit proxy URL wins over env" do
      ENV["HTTPS_PROXY"] = "http://127.0.0.1:7890"
      pr = client_for("https://mcp.figma.com/mcp", proxy: "http://user:pass@explicit.test:3128").send(:proxy_for_target)
      expect([pr.host, pr.port, pr.user]).to eq(["explicit.test", 3128, "user"])
    end

    it "rejects invalid explicit proxy" do
      expect { client_for("https://mcp.figma.com/mcp", proxy: "ht tp://::bad") }
        .to raise_error(RubyFigmaBridge::McpError, /proxy/)
    end
  end

  describe "protocol version" do
    it "defaults to 2025-06-18" do
      expect(described_class::PROTOCOL_VERSION).to eq("2025-06-18")
    end

    it "can be overridden via environment variable" do
      begin
        ENV["MCP_PROTOCOL_VERSION"] = "2099-01-01"
        load File.expand_path("../lib/ruby_figma_bridge/mcp_client.rb", __dir__)
        expect(described_class::PROTOCOL_VERSION).to eq("2099-01-01")
      ensure
        ENV.delete("MCP_PROTOCOL_VERSION")
        load File.expand_path("../lib/ruby_figma_bridge/mcp_client.rb", __dir__)
      end
      expect(described_class::PROTOCOL_VERSION).to eq("2025-06-18")
    end
  end
end
