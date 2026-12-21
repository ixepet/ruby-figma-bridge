# spec/rest_client_spec.rb — REST 直读通道（不发真实网络：注入假 http_factory / sleeper）
require "spec_helper"
require "tmpdir"
require "fileutils"

# 假响应：模拟 Net::HTTPResponse 用到的接口（code/body/[]/read_body）
class FakeRestResponse
  attr_reader :code, :body

  def initialize(code, body = "", headers = {})
    @code = code.to_s
    @body = body
    @headers = headers
  end

  def [](name)
    @headers[name] || @headers[name.to_s.downcase]
  end

  def message
    "FAKE"
  end

  def read_body
    yield @body
  end
end

# 假连接：按脚本顺序吐响应，并记录收到的请求
class FakeRestHttp
  attr_reader :requests

  def initialize(responses)
    @responses = responses
    @requests = []
  end

  # 与 Net::HTTP 语义一致：给 block 时把响应交给 block（body 未预读）
  def request(req)
    @requests << req
    r = @responses.shift
    raise "FakeRestHttp 响应已用尽" unless r
    yield r if block_given?
    r
  end
end

RSpec.describe RubyFigmaBridge::RestClient do
  # 构造注入假 http/sleep 的客户端；返回 [client, fake_http, conns, sleeps]
  def build(responses, **kwargs)
    http = FakeRestHttp.new(responses)
    conns = []
    sleeps = []
    factory = lambda do |host, port, phost, pport, use_ssl|
      conns << { host: host, port: port, proxy: [phost, pport], use_ssl: use_ssl }
      http
    end
    client = described_class.new(**{ token: "figd_test", config_path: "/nonexistent-isolated",
                                     http_factory: factory, sleeper: ->(s) { sleeps << s } }.merge(kwargs))
    [client, http, conns, sleeps]
  end

  def query_pairs(request_uri)
    URI.decode_www_form(URI.parse("http://x#{request_uri}").query.to_s)
  end

  describe "端点 URL / 参数拼装与鉴权头" do
    it "whoami 走 GET /v1/me 并带 X-Figma-Token 头" do
      client, http, conns, = build([FakeRestResponse.new(200, '{"handle":"me"}')])
      expect(client.whoami).to eq({ "handle" => "me" })
      req = http.requests.first
      expect(req.path).to eq("/v1/me")
      expect(req["X-Figma-Token"]).to eq("figd_test")
      expect(req["Accept"]).to eq("application/json")
      expect(conns.first).to eq(host: "api.figma.com", port: 443, proxy: [nil, nil], use_ssl: true)
    end

    it "file_nodes 拼装 ids 逗号列表与 depth" do
      client, http, = build([FakeRestResponse.new(200, '{"nodes":[]}')])
      client.file_nodes("KEY", ids: ["1:2", "3:4"], depth: 2)
      expect(http.requests.first.path).to start_with("/v1/files/KEY/nodes?")
      expect(query_pairs(http.requests.first.path))
        .to eq([["ids", "1:2,3:4"], ["depth", "2"]])
    end

    it "file_nodes 拒绝空 ids" do
      client, = build([])
      expect { client.file_nodes("KEY", ids: []) }.to raise_error(RubyFigmaBridge::RestError, /ids/)
    end

    it "file_meta 省略 nil 参数、透传 depth/branches" do
      ok = FakeRestResponse.new(200, '{"name":"f"}')
      client, http, = build([ok, ok.dup])
      client.file_meta("KEY")
      expect(http.requests.first.path).to eq("/v1/files/KEY")
      client.file_meta("KEY", depth: 1, branches: true)
      expect(query_pairs(http.requests.last.path)).to eq([["depth", "1"], ["branches", "true"]])
    end

    it "images 带 ids/format/scale" do
      client, http, = build([FakeRestResponse.new(200, '{"images":{}}')])
      client.images("KEY", ids: "1:2", format: "svg", scale: 2)
      expect(http.requests.first.path).to start_with("/v1/images/KEY?")
      expect(query_pairs(http.requests.first.path))
        .to eq([["ids", "1:2"], ["format", "svg"], ["scale", "2"]])
    end

    it "styles/components/variables 走文件级端点" do
      ok = FakeRestResponse.new(200, "{}")
      client, http, = build([ok, ok, ok])
      client.styles("KEY")
      client.components("KEY")
      client.variables("KEY")
      expect(http.requests.map(&:path))
        .to eq(["/v1/files/KEY/styles", "/v1/files/KEY/components", "/v1/files/KEY/variables"])
    end
  end

  describe "错误处理" do
    it "404 抛 RestError 带状态码与 file_key 提示" do
      client, = build([FakeRestResponse.new(404, '{"status":404,"err":"Not found"}')])
      expect { client.whoami }.to raise_error(RubyFigmaBridge::RestError, /HTTP 404/)
    end

    it "401 提示 PAT 无效" do
      client, = build([FakeRestResponse.new(401, "Unauthorized")])
      expect { client.whoami }.to raise_error(RubyFigmaBridge::RestError, /PAT 无效/)
    end

    it "variables 403 给出 Enterprise-only 友好报错" do
      client, = build([FakeRestResponse.new(403, '{"status":403}')])
      expect { client.variables("KEY") }.to raise_error(RubyFigmaBridge::RestError, /Enterprise/)
    end

    it "非 variables 的 403 提示权限" do
      client, = build([FakeRestResponse.new(403, "forbidden")])
      expect { client.styles("KEY") }.to raise_error(RubyFigmaBridge::RestError, /无权限/)
    end

    it "200 但非法 JSON 抛 RestError" do
      client, = build([FakeRestResponse.new(200, "not json")])
      expect { client.whoami }.to raise_error(RubyFigmaBridge::RestError, /不是合法 JSON/)
    end
  end

  describe "429 退避重试" do
    it "优先读 Retry-After 秒数" do
      client, http, _conns, sleeps = build([
        FakeRestResponse.new(429, "slow down", "Retry-After" => "7"),
        FakeRestResponse.new(200, '{"ok":true}')
      ])
      expect(client.whoami).to eq({ "ok" => true })
      expect(sleeps).to eq([7])
      expect(http.requests.size).to eq(2)
    end

    it "Retry-After 超过上限时钳制到 30s" do
      client, _http, _conns, sleeps = build([
        FakeRestResponse.new(429, "", "retry-after" => "120"),
        FakeRestResponse.new(200, "{}")
      ])
      client.whoami
      expect(sleeps).to eq([30])
    end

    it "无 Retry-After 时指数退避 1/2/4，重试耗尽后抛 RestError" do
      client, http, _conns, sleeps = build([
        FakeRestResponse.new(429, ""), FakeRestResponse.new(429, ""),
        FakeRestResponse.new(429, ""), FakeRestResponse.new(429, "")
      ])
      expect { client.whoami }.to raise_error(RubyFigmaBridge::RestError, /429/)
      expect(sleeps).to eq([1, 2, 4])          # 默认 max_retries=3
      expect(http.requests.size).to eq(4)      # 首次 + 3 次重试
    end

    it "max_retries=0 时不重试直接抛" do
      client, http, _conns, sleeps = build([FakeRestResponse.new(429, "")], max_retries: 0)
      expect { client.whoami }.to raise_error(RubyFigmaBridge::RestError, /429/)
      expect(sleeps).to eq([])
      expect(http.requests.size).to eq(1)
    end
  end

  describe "token 解析优先级（显式 > ENV[FIGMA_API_KEY] > 配置）" do
    around(:each) do |ex|
      @saved = { "FIGMA_API_KEY" => ENV["FIGMA_API_KEY"], "MY_PAT" => ENV["MY_PAT"] }
      ENV.delete("FIGMA_API_KEY"); ENV.delete("MY_PAT")
      ex.run
      @saved.each { |k, v| v ? ENV[k] = v : ENV.delete(k) }
    end

    def write_config(hash)
      dir = Dir.mktmpdir
      path = File.join(dir, "mcp.json") # Config.load 对非 .toml 走 JSON
      File.write(path, JSON.generate(hash))
      path
    end

    it "显式参数压过 env 与配置" do
      ENV["FIGMA_API_KEY"] = "figd_env"
      cfg = write_config("figma" => { "api_key" => "figd_cfg" })
      expect(described_class.resolve_token("figd_exp", config_path: cfg)).to eq("figd_exp")
    end

    it "ENV[FIGMA_API_KEY] 压过配置" do
      ENV["FIGMA_API_KEY"] = "figd_env"
      cfg = write_config("figma" => { "api_key" => "figd_cfg" })
      expect(described_class.resolve_token(nil, config_path: cfg)).to eq("figd_env")
    end

    it "配置 api_key_env 指向的变量优先于 api_key 字面量" do
      ENV["MY_PAT"] = "figd_via_env_name"
      cfg = write_config("figma" => { "api_key_env" => "MY_PAT", "api_key" => "figd_literal" })
      expect(described_class.resolve_token(nil, config_path: cfg)).to eq("figd_via_env_name")
    end

    it "都没有时回退配置 api_key" do
      cfg = write_config("figma" => { "api_key" => "figd_cfg" })
      expect(described_class.resolve_token(nil, config_path: cfg)).to eq("figd_cfg")
    end

    it "全部缺失时抛 RestError 并给出获取指引" do
      expect { described_class.resolve_token(nil, config_path: "/nonexistent.toml") }
        .to raise_error(RubyFigmaBridge::RestError, /FIGMA_API_KEY/)
    end

    it "非 figd_ 前缀 token 警告但不阻断" do
      expect {
        c = described_class.new(token: "oauth_like_token", config_path: "/nonexistent-isolated",
                                http_factory: ->(*) { raise "不该发请求" }, sleeper: ->(_) {})
        expect(c.token).to eq("oauth_like_token")
      }.to output(/figd_/).to_stderr
    end
  end

  describe "代理环境变量（HTTPS_PROXY/HTTP_PROXY/NO_PROXY，大小写都查）" do
    around(:each) do |ex|
      @saved = ENV.to_hash.slice("HTTP_PROXY", "http_proxy", "HTTPS_PROXY", "https_proxy", "NO_PROXY", "no_proxy")
      %w[HTTP_PROXY http_proxy HTTPS_PROXY https_proxy NO_PROXY no_proxy].each { |k| ENV.delete(k) }
      ex.run
      %w[HTTP_PROXY http_proxy HTTPS_PROXY https_proxy NO_PROXY no_proxy].each { |k| ENV.delete(k) }
      @saved.each { |k, v| ENV[k] = v }
    end

    let(:client) { build([]).first }
    let(:https_uri) { URI.parse("https://api.figma.com/v1/me") }
    let(:http_uri) { URI.parse("http://example.com/x") }

    it "https 请求用 HTTPS_PROXY（小写也认）" do
      ENV["https_proxy"] = "http://proxy.internal:8080"
      expect(client.proxy_for(https_uri)).to eq(["proxy.internal", 8080])
    end

    it "http 请求用 HTTP_PROXY，host:port 简写也可解析" do
      ENV["HTTP_PROXY"] = "proxy.internal:3128"
      expect(client.proxy_for(http_uri)).to eq(["proxy.internal", 3128])
    end

    it "https 请求不吃 HTTP_PROXY" do
      ENV["HTTP_PROXY"] = "http://proxy.internal:8080"
      expect(client.proxy_for(https_uri)).to be_nil
    end

    it "NO_PROXY 精确域名命中则跳过" do
      ENV["HTTPS_PROXY"] = "http://proxy.internal:8080"
      ENV["NO_PROXY"] = "figma.com"
      expect(client.proxy_for(https_uri)).to be_nil
    end

    it "NO_PROXY 后缀匹配子域（带点前缀写法）" do
      ENV["HTTPS_PROXY"] = "http://proxy.internal:8080"
      ENV["no_proxy"] = ".other.com,figma.com"
      expect(client.proxy_for(URI.parse("https://cdn.figma.com/x"))).to be_nil
    end

    it "NO_PROXY=* 全部跳过" do
      ENV["HTTPS_PROXY"] = "http://proxy.internal:8080"
      ENV["NO_PROXY"] = "*"
      expect(client.proxy_for(https_uri)).to be_nil
    end

    it "NO_PROXY 不匹配的域名仍走代理" do
      ENV["HTTPS_PROXY"] = "http://proxy.internal:8080"
      ENV["NO_PROXY"] = "internal.example"
      expect(client.proxy_for(https_uri)).to eq(["proxy.internal", 8080])
    end
  end

  describe "download_to（重定向 + 路径沙箱）" do
    around(:each) do |ex|
      @dir = Dir.mktmpdir
      begin
        ex.run
      ensure
        FileUtils.remove_entry(@dir)
      end
    end

    it "写出目录之外的路径被拒绝（../ 逃逸）" do
      client, http, = build([])
      expect { client.download_to("https://s3.example/a.png", @dir, "../evil.png") }
        .to raise_error(RubyFigmaBridge::RestError, /目录之外/)
      expect(http.requests).to be_empty # 校验先于发请求
    end

    it "正常下载流式写盘，且不携带 token 头" do
      client, http, = build([FakeRestResponse.new(200, "PNGDATA")])
      dest = client.download_to("https://s3.example/a.png", @dir, "1-2.png")
      expect(File.read(dest)).to eq("PNGDATA")
      expect(http.requests.first["X-Figma-Token"]).to be_nil
    end

    it "跟随 302 重定向到 Location" do
      client, http, = build([
        FakeRestResponse.new(302, "", "Location" => "https://cdn.example/final.png"),
        FakeRestResponse.new(200, "OK")
      ])
      dest = client.download_to("https://s3.example/a.png", @dir, "a.png")
      expect(File.read(dest)).to eq("OK")
      expect(http.requests.size).to eq(2)
      expect(http.requests.last.path).to eq("/final.png")
    end

    it "非 2xx 抛 RestError" do
      client, = build([FakeRestResponse.new(403, "denied")])
      expect { client.download_to("https://s3.example/a.png", @dir, "a.png") }
        .to raise_error(RubyFigmaBridge::RestError, /下载失败 HTTP 403/)
    end
  end
end
