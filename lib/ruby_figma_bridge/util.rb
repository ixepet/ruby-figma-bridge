# lib/util.rb
# 小工具：从 MCP 返回里捞 base64 图片 / 收集下载 URL / 直接落盘下载（脚本间复用）。

require "net/http"
require "uri"
require "fileutils"

module RubyFigmaBridge
  module Util
    module_function

    # 递归找第一个像 base64 的长字符串字段
    def find_base64(obj)
      case obj
      when Hash
        obj.each do |k, v|
          return v if k.to_s =~ /base64/i && v.is_a?(String) && v.length > 100
          r = find_base64(v)
          return r if r
        end
      when Array
        obj.each { |v| r = find_base64(v); return r if r }
      end
      nil
    end

    # 递归收集所有 http(s) URL（去重）
    def collect_urls(obj, out = [])
      case obj
      when Hash
        obj.each do |k, v|
          if k.to_s =~ /url/i && v.is_a?(String) && v.start_with?("http")
            out << v
          else
            collect_urls(v, out)
          end
        end
      when Array
        obj.each { |v| collect_urls(v, out) }
      end
      out.uniq
    end

    # 借鉴 Framelink download_figma_images：URL 直接落盘（不再只生成 curl 命令）。
    # 跟随重定向（Figma 临时 URL 是 S3 302）；只允许写入 dir 内（沙箱校验）；
    # filename 无扩展名时按 default_ext → Content-Type 顺序补。
    # 返回写盘的绝对路径。失败 raise RuntimeError（调用方决定跳过还是中断）。
    def download_file(url, dir, filename, default_ext: nil, max_redirects: 5)
      dir_abs = File.expand_path(dir)
      target = File.expand_path(File.join(dir_abs, filename))
      raise "非法输出路径（越出目录沙箱）: #{filename}" unless target.start_with?(dir_abs + File::SEPARATOR)
      uri = URI.parse(url)
      raise "只支持 http(s) 下载: #{url}" unless %w[http https].include?(uri.scheme)

      body, content_type = http_get(uri, max_redirects)
      if File.extname(filename).empty?
        ext = default_ext ? ".#{default_ext.to_s.sub(/^\./, "")}" : ext_from_content_type(content_type)
        target += ext unless ext.to_s.empty?
      end
      FileUtils.mkdir_p(File.dirname(target))
      File.binwrite(target, body)
      target
    end

    def http_get(uri, max_redirects)
      redirects = 0
      loop do
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = (uri.scheme == "https")
        http.open_timeout = 30
        http.read_timeout = 120
        res = http.get(uri.request_uri.empty? ? "/" : uri.request_uri)
        case res
        when Net::HTTPSuccess
          return [res.body, res["content-type"]]
        when Net::HTTPRedirection
          redirects += 1
          raise "重定向次数超过 #{max_redirects}: #{uri}" if redirects > max_redirects
          uri = URI.parse(res["location"])
        else
          raise "HTTP #{res.code} #{res.message}: #{uri}"
        end
      end
    end

    def ext_from_content_type(ct)
      case ct.to_s
      when %r{image/png} then ".png"
      when %r{image/jpeg} then ".jpg"
      when %r{image/svg} then ".svg"
      when %r{image/gif} then ".gif"
      when %r{image/webp} then ".webp"
      when %r{application/pdf} then ".pdf"
      else ""
      end
    end
  end
end
