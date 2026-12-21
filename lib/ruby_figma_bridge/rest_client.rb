# lib/ruby_figma_bridge/rest_client.rb
# Figma REST API 直读通道：纯 PAT（figd_*）+ https://api.figma.com，
# 不占 MCP 额度、任何套餐可用（借鉴 Framelink/figma-developer-mcp 的做法）。
# 与 mcp_client.rb 的 MCP server 通道互补：远程 MCP 要 OAuth、本地 MCP 要开桌面 Dev Mode，
# 本类只走 REST，鉴权头 X-Figma-Token: <PAT>（REST API 不接受 OAuth token，PAT 实测可用）。
# 仅依赖 stdlib net/http + json（与 mcp_client.rb 同风格）。
#
# token 解析顺序：显式参数 > ENV["FIGMA_API_KEY"] > 配置文件 [figma] 段
#   （api_key_env 指向的环境变量 > api_key 字面量，见 config/mcp.example.toml）。
# 测试注入点：http_factory（假 http 对象，签名 host, port, proxy_host, proxy_port, use_ssl）
#   与 sleeper（429 退避计时），spec 不发真实网络。

require "net/http"
require "json"
require "uri"
require "fileutils"
require_relative "mcp_client" # McpError 依赖链（Config 会抛它）
require_relative "config"

module RubyFigmaBridge
  # REST 通道专用错误类型（与 McpError 区分，调用方可按通道分别捕获）
  class RestError < StandardError; end

  class RestClient
    BASE = "https://api.figma.com".freeze
    PAT_PREFIX = "figd_".freeze
    ENV_TOKEN_KEY = "FIGMA_API_KEY".freeze
    MAX_SLEEP = 30      # 单次重试 sleep 上限（秒）
    MAX_REDIRECTS = 5   # download_to 跟随重定向上限
    REDIRECT_CODES = [301, 302, 303, 307, 308].freeze

    attr_reader :token

    # max_retries: 429 限流后的重试次数上限（不含首次请求）
    # read_timeout: 60s（REST 大文件 JSON 较慢）；open_timeout: 10s
    # 代理：尊重 HTTPS_PROXY/HTTP_PROXY/NO_PROXY（大小写都查）；不支持代理认证
    def initialize(token: nil, config_path: nil, max_retries: 3,
                   open_timeout: 10, read_timeout: 60, http_factory: nil, sleeper: nil)
      @token = self.class.resolve_token(token, config_path: config_path)
      unless self.class.pat?(@token)
        warn "⚠️  token 不以 #{PAT_PREFIX} 开头：Figma REST API 只接受个人访问令牌（PAT），OAuth token 会 401。"
      end
      @max_retries = max_retries
      @open_timeout = open_timeout
      @read_timeout = read_timeout
      @http_factory = http_factory || method(:default_http_factory)
      @sleeper = sleeper || ->(s) { sleep(s) }
    end

    # ---- token 解析 ----

    def self.pat?(token)
      token.to_s.start_with?(PAT_PREFIX)
    end

    # 显式参数 > ENV["FIGMA_API_KEY"] > 配置文件 [figma] 段
    def self.resolve_token(explicit = nil, config_path: nil)
      found = [explicit.to_s, ENV[ENV_TOKEN_KEY].to_s, token_from_config(config_path)]
                .find { |t| !t.empty? }
      return found if found
      raise RestError, <<~MSG
        未找到 Figma 个人访问令牌（PAT）。请任选其一：
          1. RestClient.new(token: "figd_…")
          2. export #{ENV_TOKEN_KEY}="figd_…"
          3. 配置文件 [figma] 段加 api_key / api_key_env（见 config/mcp.example.toml）
        PAT 获取：Figma → Settings → Security → Personal access tokens
      MSG
    end

    # 读配置文件 [figma] 段；配置缺失/解析器缺失时静默返回 ""（不阻断 env 路径）
    def self.token_from_config(config_path = nil)
      path, _source = Config.find(config_path)
      return "" unless path
      cfg = Config.load(path)
      section = cfg["figma"]
      return "" unless section.is_a?(Hash)
      env_name = Config.cfg_get(section, "api_key_env", "apiKeyEnv").to_s
      t = env_name.empty? ? "" : ENV[env_name].to_s
      t.empty? ? Config.cfg_get(section, "api_key", "apiKey").to_s : t
    rescue StandardError
      ""
    end

    # ---- 端点方法（返回解析后的 JSON Hash）----

    # GET /v1/me — 当前 PAT 的用户信息（含 email/handle）
    def whoami
      get("/v1/me")
    end

    # GET /v1/files/:key/nodes?ids=1:2,3:4&depth=N — 节点子树
    def file_nodes(file_key, ids:, depth: nil)
      query = { "ids" => join_ids(ids) }
      query["depth"] = depth unless depth.nil?
      get("/v1/files/#{file_key}/nodes", query)
    end

    # GET /v1/files/:key?depth=N&branches=true — 文件元数据/文档树
    def file_meta(file_key, depth: nil, branches: nil)
      query = {}
      query["depth"] = depth unless depth.nil?
      query["branches"] = branches unless branches.nil?
      get("/v1/files/#{file_key}", query)
    end

    # GET /v1/images/:key?ids=&format=&scale= — 渲染图临时 URL
    # 响应形如 {"err"=>nil, "images"=>{"1:2"=>"https://…"}}
    def images(file_key, ids:, format: "png", scale: 1)
      get("/v1/images/#{file_key}", { "ids" => join_ids(ids), "format" => format, "scale" => scale })
    end

    def styles(file_key)
      get("/v1/files/#{file_key}/styles")
    end

    def components(file_key)
      get("/v1/files/#{file_key}/components")
    end

    # GET /v1/files/:key/variables
    # 注意：Figma Variables REST API 仅 Enterprise 套餐开放；
    # 非 Enterprise 实测返回 403，http_error 会给出友好提示（可退回 MCP 通道 get_variable_defs）。
    def variables(file_key)
      get("/v1/files/#{file_key}/variables")
    end

    # 通用 GET（path 以 / 开头，query 为 Hash，nil 值自动忽略）
    def get(path, query = nil)
      url = "#{BASE}#{path}"
      pairs = (query || {}).reject { |_k, v| v.nil? }
      url = "#{url}?#{URI.encode_www_form(pairs)}" unless pairs.empty?
      fetch_json(url)
    end

    # 下载 url 到 dir/filename 并写盘（供 images 渲染图落地，典型目标是 S3 临时 URL，不带 token）。
    # 跟随重定向（最多 MAX_REDIRECTS 次）；路径沙箱：拒绝写出 dir 之外。返回落地文件绝对路径。
    def download_to(url, dir, filename)
      base = File.expand_path(dir)
      dest = File.expand_path(File.join(base, filename.to_s))
      unless dest.start_with?(base + File::SEPARATOR)
        raise RestError, "拒绝下载到目标目录之外的路径: #{dest}（允许范围: #{base}/）"
      end
      FileUtils.mkdir_p(base)
      cur = url
      (MAX_REDIRECTS + 1).times do
        uri = URI.parse(cur)
        final = nil
        # block 形式：body 未预读，可在块内流式写盘（重定向时不读 body）
        http_for(uri).request(Net::HTTP::Get.new(uri.request_uri)) do |res|
          code = res.code.to_i
          if REDIRECT_CODES.include?(code)
            loc = res["Location"]
            raise RestError, "HTTP #{code} 重定向缺少 Location 头: #{cur}" unless loc
            cur = URI.parse(loc).absolute? ? loc : URI.join(cur, loc).to_s
          elsif code >= 200 && code < 300
            File.open(dest, "wb") { |f| res.read_body { |chunk| f.write(chunk) } }
            final = dest
          else
            raise RestError, "下载失败 HTTP #{code}: #{cur}"
          end
        end
        return final if final
      end
      raise RestError, "重定向次数超过上限（#{MAX_REDIRECTS}）: #{url}"
    end

    # ---- 代理 ----

    # 按标准环境变量选代理：https 走 HTTPS_PROXY，http 走 HTTP_PROXY（大小写都查）。
    # NO_PROXY 命中则返回 nil；否则返回 [proxy_host, proxy_port]，无代理返回 nil。
    def proxy_for(uri)
      return nil if no_proxy?(uri.host)
      names = uri.scheme == "https" ? %w[HTTPS_PROXY https_proxy] : %w[HTTP_PROXY http_proxy]
      raw = names.map { |n| ENV[n] }.find { |v| v && !v.strip.empty? }
      parse_proxy(raw)
    end

    private

    def no_proxy?(host)
      np = ENV["NO_PROXY"] || ENV["no_proxy"]
      return false if np.nil? || np.strip.empty?
      h = host.to_s.downcase
      np.split(",").map { |e| e.strip.downcase }.reject(&:empty?).any? do |e|
        next true if e == "*"
        e = e.delete_prefix(".")
        h == e || h.end_with?(".#{e}")
      end
    end

    # "http://user@host:port" / "host:port" 都接受；忽略用户名密码（不支持代理认证）
    def parse_proxy(raw)
      s = raw.to_s.strip
      return nil if s.empty?
      s = "http://#{s}" unless s.match?(%r{\A[a-zA-Z][a-zA-Z0-9+.\-]*://})
      u = URI.parse(s)
      return nil unless u.host
      [u.host, u.port || (u.scheme == "https" ? 443 : 80)]
    rescue URI::InvalidURIError
      warn "⚠️  忽略无法解析的代理设置: #{raw}"
      nil
    end

    def http_for(uri)
      phost, pport = proxy_for(uri) || [nil, nil]
      @http_factory.call(uri.host, uri.port, phost, pport, uri.scheme == "https")
    end

    def default_http_factory(host, port, proxy_host, proxy_port, use_ssl)
      http = Net::HTTP.new(host, port, proxy_host, proxy_port)
      http.use_ssl = use_ssl
      http.open_timeout = @open_timeout
      http.read_timeout = @read_timeout
      http
    end

    def fetch_json(url, retries_left: @max_retries)
      uri = URI.parse(url)
      req = Net::HTTP::Get.new(uri.request_uri)
      req["X-Figma-Token"] = @token
      req["Accept"] = "application/json"
      res = http_for(uri).request(req)
      code = res.code.to_i
      return parse_json(res, url) if code >= 200 && code < 300
      if code == 429 && retries_left > 0
        used = @max_retries - retries_left
        delay = retry_delay(res, used)
        warn "⏳ HTTP 429 限流，#{delay}s 后重试（第 #{used + 1}/#{@max_retries} 次）: #{uri.path}"
        @sleeper.call(delay)
        return fetch_json(url, retries_left: retries_left - 1)
      end
      raise http_error(code, res, url)
    end

    # 优先 Retry-After（纯秒数），否则指数退避 1/2/4…；单次上限 MAX_SLEEP
    def retry_delay(res, attempt)
      ra = res["Retry-After"].to_s.strip
      return [[ra.to_i, MAX_SLEEP].min, 1].max if ra.match?(/\A\d+\z/)
      [2**attempt, MAX_SLEEP].min
    end

    def http_error(code, res, url)
      path = URI.parse(url).path
      body = res.body.to_s[0, 300]
      hint = case code
             when 401
               "PAT 无效或已过期（REST 需要 figd_ 开头的个人访问令牌，OAuth token 不收）。"
             when 403
               if path.include?("/variables")
                 "Variables REST API 仅 Enterprise 套餐开放；非 Enterprise 请改用 MCP 通道 get_variable_defs。"
               else
                 "PAT 对该资源无权限（文件未共享给你 / 套餐限制）。"
               end
             when 404
               "file_key 或节点不存在，或 PAT 无访问权限。"
             when 429
                 "重试 #{@max_retries} 次后仍限流，请稍后再试或加大间隔。"
             else
               code >= 500 ? "Figma 服务端错误，请稍后重试。" : ""
             end
      RestError.new("GET #{path} 返回 HTTP #{code}#{hint.empty? ? "" : "：#{hint}"}\n响应: #{body}")
    end

    def parse_json(res, url)
      body = res.body.to_s
      return {} if body.empty?
      JSON.parse(body)
    rescue JSON::ParserError => e
      raise RestError, "GET #{URI.parse(url).path} 响应不是合法 JSON（HTTP #{res.code}）：#{e.message}；body 前 300 字符：#{body[0, 300]}"
    end

    def join_ids(ids)
      s = Array(ids).flatten.map(&:to_s).map(&:strip).reject(&:empty?).join(",")
      raise RestError, "ids 不能为空（节点 ID 列表，如 \"1:2\" 或 [\"1:2\", \"3:4\"]）" if s.empty?
      s
    end
  end
end
