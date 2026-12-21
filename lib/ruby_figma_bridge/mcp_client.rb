# lib/mcp_client.rb
# 极简 MCP "Streamable HTTP" 客户端（JSON-RPC 2.0 over POST，兼容 SSE 响应）。
# 只依赖 Ruby 标准库 net/http + json。
# 这正是 Codex 在 config.toml 里配了 [mcp_servers.figma] url=... 后内部做的事：
#   initialize → notifications/initialized → tools/list → tools/call
# 鉴权：远程 https://mcp.figma.com/mcp 只接受 OAuth access token（scope mcp:connect；
# figd_ PAT 实测 401，两种头都不行，见 McpClient::AUTH_STYLES 注释）：
#   OAuth token → Authorization: Bearer
#   figd_ PAT   → X-Figma-Token（适用于 Figma REST API 及接受 PAT 的端点）
# 本地桌面 http://127.0.0.1:3845/mcp 免 token（Figma 桌面端 Dev Mode 里启用 MCP server）。

require "net/http"
require "json"
require "uri"

module RubyFigmaBridge
  class McpError < StandardError; end

  class McpClient
    # MCP 协议版本：默认 2025-06-18，可用环境变量 MCP_PROTOCOL_VERSION 覆盖
    # （server 升级协议后握手失败时无需改代码）
    PROTOCOL_VERSION = ENV["MCP_PROTOCOL_VERSION"] || "2025-06-18"

    # 鉴权头样式（auth_header 配置项，默认 auto）：
    #   auto          → figd_ 开头的个人访问令牌走 X-Figma-Token，其余走 Authorization: Bearer
    #   bearer        → Authorization: Bearer <token>（OAuth token，codex bearer_token_env_var 同款）
    #   x-figma-token → X-Figma-Token: <token>（Figma 个人访问令牌 figd_*；适用于 REST API 等
    #                   接受 PAT 的端点——远程 mcp.figma.com 只接受 OAuth，PAT 实测 401）
    #   none          → 不发送任何鉴权头（本地桌面 server）
    AUTH_STYLES = {
      "auto" => :auto,
      "bearer" => :bearer,
      "authorization" => :bearer,
      "x-figma-token" => :figma_token,
      "figma-token" => :figma_token,
      "none" => :none
    }.freeze

    attr_reader :session_id, :server_info

    # proxy: "env"（默认，尊重 HTTP_PROXY/HTTPS_PROXY/NO_PROXY 环境变量）
    #        | "none"（无视环境变量直连）| 显式代理 URL（http://host:port）
    def initialize(url:, bearer_token: nil, auth_header: "auto", name: "figma-bridge", version: "0.1.0", proxy: "env")
      style = AUTH_STYLES[auth_header.to_s.downcase.strip]
      unless style
        raise McpError, "未知的 auth_header: #{auth_header.inspect}（可选 auto / bearer / x-figma-token / none）"
      end
      @uri = URI.parse(url)
      @bearer_token = bearer_token
      @auth_style = style
      @proxy_opt = proxy.to_s.strip
      if %w[env none].include?(@proxy_opt.downcase)
        @proxy_opt = @proxy_opt.downcase
      elsif !@proxy_opt.empty?
        begin
          URI.parse(@proxy_opt)
        rescue URI::InvalidURIError
          raise McpError, "无效的 proxy 值: #{@proxy_opt.inspect}（可选 env / none / http://host:port）"
        end
      end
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
      res = post(body) # 服务器对通知应返回 202，无内容
      code = res.code.to_i
      warn "MCP notify #{method} 返回 HTTP #{code}（期望 2xx）：#{res.body.to_s[0, 200]}" unless code >= 200 && code < 300
      nil
    end

    # 注意：每次 post 新建 Net::HTTP 连接，不复用。CLI 单次命令调用次数少时没问题；
    # 如需批量高频调用（如 brief 串行补拉），可改为复用连接——当前 @next_id 非原子，暂不支持多线程并发。
    # 解析生效代理：proxy="none" 直连；显式 URL 优先；"env"（默认）按目标 scheme 查
    # HTTPS_PROXY/HTTP_PROXY（大小写都认），NO_PROXY 命中目标主机则直连。
    def proxy_for_target
      return nil if @proxy_opt == "none"
      unless @proxy_opt.empty? || @proxy_opt == "env"
        return URI.parse(@proxy_opt)
      end
      env_key = @uri.scheme == "https" ? %w[HTTPS_PROXY https_proxy] : %w[HTTP_PROXY http_proxy]
      raw = env_key.map { |k| ENV[k] }.find { |v| v && !v.strip.empty? }
      return nil unless raw
      return nil if no_proxy_hit?
      URI.parse(raw.strip)
    rescue URI::InvalidURIError
      warn "忽略无法解析的 proxy 配置: #{(@proxy_opt.empty? ? raw : @proxy_opt).to_s[0, 120]}"
      nil
    end

    # NO_PROXY 匹配：* 全匹配；条目支持 .example.com / example.com / 前缀点省略 与端口剥离
    def no_proxy_hit?
      pattern = (%w[NO_PROXY no_proxy].map { |k| ENV[k] }.find { |v| v && !v.strip.empty? }) || ""
      host = @uri.host.to_s.downcase
      pattern.split(",").map(&:strip).reject(&:empty?).any? do |entry|
        entry = entry.downcase
        next true if entry == "*"
        entry = entry.sub(/^\./, "")
        host == entry || host.end_with?(".#{entry}")
      end
    end

    def post(body)
      pr = proxy_for_target
      http = if pr
               Net::HTTP.new(@uri.host, @uri.port, pr.host, pr.port)
             else
               Net::HTTP.new(@uri.host, @uri.port)
             end
      if pr && pr.user && !pr.user.empty?
        http.proxy_user = URI.decode_www_form_component(pr.user)
        http.proxy_pass = pr.password ? URI.decode_www_form_component(pr.password) : nil
      end
      http.use_ssl = (@uri.scheme == "https")
      http.read_timeout = 120
      req = Net::HTTP::Post.new(@uri.request_uri.empty? ? "/" : @uri.request_uri)
      req["Content-Type"] = "application/json"
      req["Accept"] = "application/json, text/event-stream"
      if @bearer_token && !@bearer_token.empty? && @auth_style != :none
        style = @auth_style
        style = @bearer_token.start_with?("figd_") ? :figma_token : :bearer if style == :auto
        case style
        when :bearer then req["Authorization"] = "Bearer #{@bearer_token}"
        when :figma_token then req["X-Figma-Token"] = @bearer_token
        end
      end
      req["Mcp-Session-Id"] = @session_id if @session_id
      req.body = body
      res = http.request(req)
      sid = res["mcp-session-id"]
      @session_id = sid if sid && !sid.empty?
      res
    end

    # 兼容两种响应：application/json 直接解析；text/event-stream 取 data: 行的 JSON。
    # 非 2xx 一律先抛带状态码的 McpError（body 前 500 字符），避免 JSON::ParserError 淹没真实错误。
    # SSE 说明：当前按«单个 JSON-RPC 响应»处理——取第一个可解析的 data: 行。
    # 若 server 在单次响应里发多事件、或 data: 多行拼接同一个 JSON，此处会漏；
    # 遇到这类 server 再改为«按空行切事件、事件内合并 data: 行»。
    def parse_response(res)
      code = res.code.to_i
      body = res.body.to_s
      unless code >= 200 && code < 300
        raise McpError, "HTTP #{code} #{res.message}：#{body[0, 500]}"
      end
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
      begin
        JSON.parse(body)
      rescue JSON::ParserError => e
        raise McpError, "响应体不是合法 JSON（HTTP #{code}）：#{e.message}；body 前 500 字符：#{body[0, 500]}"
      end
    end
  end
end
