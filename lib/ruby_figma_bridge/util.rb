# lib/util.rb
# 小工具：从 MCP 返回里捞 base64 图片 / 收集下载 URL（脚本间复用）。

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
  end
end
