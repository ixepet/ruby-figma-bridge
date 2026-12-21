# test/test_mcp_client.rb — 用本地 TCPServer 起一个 mock MCP server，
# 端到端验证 McpClient 的：initialize 握手、Mcp-Session-Id 透传、Bearer 头、
# tools/list、tools/call（application/json 与 text/event-stream 两种响应）。
# 运行: ruby test/test_mcp_client.rb
require "minitest/autorun"
require "socket"
require "json"
require_relative "../lib/ruby_figma_bridge/mcp_client"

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

class TestMcpClient < Minitest::Test
  def setup
    @server = MockMcpServer.new
    @client = RubyFigmaBridge::McpClient.new(url: "http://127.0.0.1:#{@server.port}/mcp",
                                         bearer_token: "TEST_TOKEN")
  end

  def teardown
    @server.stop
  end

  def test_initialize_and_session_header
    result = @client.connect!
    assert_equal({ "name" => "mock-figma", "version" => "0.0.1" }, @client.server_info)
    assert_equal "mock-session-abc", @client.session_id
    # initialize 请求带了 Authorization 头
    init_req = @server.requests.find { |r| r[:method] == "initialize" }
    assert_equal "Bearer TEST_TOKEN", init_req[:headers]["authorization"]
  end

  def test_tools_call_sends_session_id_and_unwraps
    @client.connect!
    result = @client.call_tool("get_design_context", "fileKey" => "K", "nodeId" => "1:2")
    data = RubyFigmaBridge::McpClient.unwrap(result)
    assert_equal({ "fileKey" => "K", "nodeId" => "1:2" }, data["echo"])
    assert_equal "mock-session-abc", data["session_seen"]
  end

  def test_list_tools
    @client.connect!
    tools = @client.list_tools
    assert_equal %w[get_design_context sse_tool], tools.map { |t| t["name"] }
  end

  def test_sse_response_parsed
    @client.connect!
    result = @client.call_tool("sse_tool", {})
    assert_equal({ "ok" => true }, RubyFigmaBridge::McpClient.unwrap(result))
  end

  def test_error_raises_mcp_error
    @client.connect!
    assert_raises(RubyFigmaBridge::McpError) { @client.send(:rpc, "no/such_method", {}) }
  end

  def test_http_401_non_json_raises_mcp_error_with_status
    @client.connect!
    err = assert_raises(RubyFigmaBridge::McpError) { @client.call_tool("unauthorized_tool", {}) }
    assert_includes err.message, "401"
    assert_includes err.message, "Unauthorized"
    refute_includes err.message, "JSON::ParserError"
  end

  def test_http_500_html_body_raises_mcp_error_with_status
    @client.connect!
    err = assert_raises(RubyFigmaBridge::McpError) { @client.call_tool("server_error_tool", {}) }
    assert_includes err.message, "500"
    assert_includes err.message, "Internal Server Error"
  end

  def test_200_with_invalid_json_raises_friendly_mcp_error
    @client.connect!
    err = assert_raises(RubyFigmaBridge::McpError) { @client.call_tool("bad_json_tool", {}) }
    assert_includes err.message, "不是合法 JSON"
  end

  def test_protocol_version_env_override
    begin
      ENV["MCP_PROTOCOL_VERSION"] = "2099-01-01"
      # PROTOCOL_VERSION 在类加载时读取环境变量，需重新加载类常量验证：
      # 直接验证常量读取逻辑（load 会重新执行类定义）
      load File.expand_path("../lib/ruby_figma_bridge/mcp_client.rb", __dir__)
      assert_equal "2099-01-01", RubyFigmaBridge::McpClient::PROTOCOL_VERSION
    ensure
      ENV.delete("MCP_PROTOCOL_VERSION")
      load File.expand_path("../lib/ruby_figma_bridge/mcp_client.rb", __dir__)
    end
    assert_equal "2025-06-18", RubyFigmaBridge::McpClient::PROTOCOL_VERSION
  end

  # --- auth_header 可配置（v0.12.7）---

  def test_auth_header_x_figma_token_for_pat
    c = RubyFigmaBridge::McpClient.new(url: "http://127.0.0.1:#{@server.port}/mcp",
                                       bearer_token: "figd_TEST", auth_header: "x-figma-token")
    c.connect!
    init_req = @server.requests.find { |r| r[:method] == "initialize" }
    assert_equal "figd_TEST", init_req[:headers]["x-figma-token"]
    refute init_req[:headers].key?("authorization")
  end

  def test_auth_header_auto_detects_figd_prefix
    c = RubyFigmaBridge::McpClient.new(url: "http://127.0.0.1:#{@server.port}/mcp",
                                       bearer_token: "figd_AUTO")
    c.connect!
    init_req = @server.requests.find { |r| r[:method] == "initialize" }
    assert_equal "figd_AUTO", init_req[:headers]["x-figma-token"]
    refute init_req[:headers].key?("authorization")
    # 非 figd_ token 走 Bearer
    c2 = RubyFigmaBridge::McpClient.new(url: "http://127.0.0.1:#{@server.port}/mcp",
                                        bearer_token: "oauth-style")
    c2.connect!
    init2 = @server.requests.select { |r| r[:method] == "initialize" }.last
    assert_equal "Bearer oauth-style", init2[:headers]["authorization"]
  end

  def test_auth_header_none_sends_nothing
    c = RubyFigmaBridge::McpClient.new(url: "http://127.0.0.1:#{@server.port}/mcp",
                                       bearer_token: "TEST_TOKEN", auth_header: "none")
    c.connect!
    init_req = @server.requests.find { |r| r[:method] == "initialize" }
    refute init_req[:headers].key?("authorization")
    refute init_req[:headers].key?("x-figma-token")
  end

  def test_auth_header_unknown_style_raises
    assert_raises(RubyFigmaBridge::McpError) do
      RubyFigmaBridge::McpClient.new(url: "http://127.0.0.1:#{@server.port}/mcp", auth_header: "magick")
    end
  end
end
