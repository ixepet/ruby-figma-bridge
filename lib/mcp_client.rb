# lib/mcp_client.rb
# 极简 MCP "Streamable HTTP" 客户端（JSON-RPC 2.0 over POST，兼容 SSE 响应）。
# 只依赖 Ruby 标准库 net/http + json。
# 这正是 Codex 在 config.toml 里配了 [mcp_servers.figma] url=... 后内部做的事：
#   initialize → notifications/initialized → tools/list → tools/call
# 鉴权：远程 https://mcp.figma.com/mcp 用 Bearer token（对应 bearer_token_env_var = "FIGMA_OAUTH_TOKEN"）；
# 本地桌面 http://127.0.0.1:3845/mcp 免 token（Figma 桌面端 Dev Mode 里启用 MCP server）。

require "net/http"
require "json"
require "uri"

module FigmaBridge
  class McpError < StandardError; end

  class McpClient
    PROTOCOL_VERSION = "2025-06-18"

    attr_reader :session_id, :server_info

    def initialize(url:, bearer_token: nil, name: "figma-bridge", version: "0.1.0")
      @uri = URI.parse(url)
      @bearer_token = bearer_token
      @client_info = { "name" => name, "version" => version }
      @session_id = nil
      @server_info = nil
      @next_id = 0
    end

    # 握手：initialize + initialized 通知，成功后拿到 serverInfo / Mcp-Session-Id
    def connect!
      result = rpc("initialize", {
        "protocolVersion" => PROTOCOL_VERSION,
        "capabilities" => {},
        "clientInfo" => @client_info
      })
      @server_info = result["serverInfo"]
      notify("notifications/initialized")
      result
    end

    def list_tools
      rpc("tools/list", {})["tools"] || []
    end

    # 调用工具，返回 result（含 content 数组）；需要结构化数据时用 unwrap
    def call_tool(name, arguments = {})
      rpc("tools/call", { "name" => name, "arguments" => arguments })
    end

    # tools/call 的 result.content 里通常是 {"type":"text","text":"..."}，若是 JSON 字符串则解析返回
    def self.unwrap(result)
      return result unless result.is_a?(Hash) && result["content"].is_a?(Array)
      texts = result["content"].select { |c| c["type"] == "text" }.map { |c| c["text"] }
      if texts.length == 1
        begin
          return JSON.parse(texts.first)
        rescue JSON::ParserError
          return texts.first
        end
      end
      texts
    end

    private

    def rpc(method, params)
      @next_id += 1
      id = @next_id
      body = JSON.generate({ "jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params })
      data = parse_response(post(body))
      if data.is_a?(Hash) && data["id"] == id && data["error"]
        raise McpError, "MCP #{method} 失败: #{JSON.generate(data['error'])}"
      end
      data["result"] || data
    end

    def notify(method)
      body = JSON.generate({ "jsonrpc" => "2.0", "method" => method })
      post(body) # 服务器对通知返回 202，无内容
      nil
    end

    def post(body)
      http = Net::HTTP.new(@uri.host, @uri.port)
      http.use_ssl = (@uri.scheme == "https")
      http.read_timeout = 120
      req = Net::HTTP::Post.new(@uri.request_uri.empty? ? "/" : @uri.request_uri)
      req["Content-Type"] = "application/json"
      req["Accept"] = "application/json, text/event-stream"
      req["Authorization"] = "Bearer #{@bearer_token}" if @bearer_token && !@bearer_token.empty?
      req["Mcp-Session-Id"] = @session_id if @session_id
      req.body = body
      res = http.request(req)
      sid = res["mcp-session-id"]
      @session_id = sid if sid && !sid.empty?
      res
    end

    # 兼容两种响应：application/json 直接解析；text/event-stream 取 data: 行的 JSON
    def parse_response(res)
      body = res.body.to_s
      return {} if body.empty?
      ct = res["content-type"].to_s
      if ct.include?("text/event-stream")
        res.body.to_s.scan(/^data:[ \t]*(.*)$/).flatten.each do |line|
          line = line.strip
          next if line.empty?
          begin
            return JSON.parse(line)
          rescue JSON::ParserError
            next
          end
        end
        raise McpError, "SSE 响应中没有合法 JSON: #{body[0, 500]}"
      end
      JSON.parse(body)
    end
  end
end
