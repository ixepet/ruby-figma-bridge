#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-sync-code
# @desc 【代码→Figma】对应 Codex↔Figma 联动的 code-to-design 方向。
#       html_to_figma 把自包含 HTML（CSS 内联、图片 base64）转成 Figma 图层；
#       返回单次 POST 地址，脚本自动把 HTML POST 过去（需本机能访问该地址，或改用手动 curl）。
#       整仓库导入用 send_code_to_figma（git/github/upload 三种方式）。
# @usage ruby scripts/figma-sync-code.rb
require_relative "../lib/ruby_figma_bridge"
require "json"
require "net/http"
require "securerandom"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName",
  "css_selector" => "", # 如 ".btn"：只抓匹配的元素，每个匹配变成一个 frame
  "html" => "<!doctype html><html><head><style>body{font-family:sans-serif}</style></head><body><button class='btn'>Hello</button></body></html>"
}

def find_post_url(obj)
  case obj
  when Hash
    obj.each do |k, v|
      return v if k =~ /url/i && v.is_a?(String) && v.start_with?("http") && k =~ /post|upload|single.?use/i
      r = find_post_url(v)
      return r if r
    end
  when Array
    obj.each { |v| r = find_post_url(v); return r if r }
  end
  nil
end

def main
  p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "把代码/HTML 同步进 Figma")
  prompt_id = SecureRandom.uuid # 每个用户意图一个新 promptId，不要复用
  info = figma.html_to_figma(node_id: p.node_id,
                             css_selector: ARGS["css_selector"].to_s.empty? ? nil : ARGS["css_selector"],
                             prompt_id: prompt_id)
  post_url = find_post_url(info)
  posted = nil
  if post_url
    uri = URI.parse(post_url)
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https") do |http|
      req = Net::HTTP::Post.new(uri.request_uri)
      req["Content-Type"] = "text/html"
      req.body = ARGS["html"]
      http.request(req)
    end
    posted = { status: res.code, body: res.body.to_s[0, 2000] }
  end
  puts JSON.pretty_generate({ file_key: p.file_key, upload_info: info, posted: posted })
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
