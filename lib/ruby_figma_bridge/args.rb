# lib/args.rb
# 命令行参数解析：让脚本既能直接跑（改 ARGS），也能通过 bin/ruby-figma 传参。
#   第一个裸参数视为 url；--key=value 覆盖任意 ARGS 键，值自动尝试 JSON 解析（数字/布尔/数组/对象）
#   裸 --flag（无 =value）视为布尔 true（v0.8.1 起）
# 例: ruby bin/ruby-figma figma-screenshot "https://www.figma.com/design/KEY/F?node-id=1-2" --max_dimension=4096 --out=shot.png

require "json"

module RubyFigmaBridge
  module Args
    def self.parse(argv)
      out = {}
      argv.each do |a|
        if a.start_with?("--")
          k, v = a[2..-1].split("=", 2)
          abort "参数格式应为 --key=value: #{a}" if k.nil? || k.empty?
          # 裸 --flag（无 =value）视为布尔 true；--key=value 走 JSON coerce
          out[k.tr("-", "_")] = v.nil? ? true : coerce(v)
        elsif out["url"].nil?
          out["url"] = a
        end
      end
      out
    end

    def self.coerce(v)
      return nil if v.nil?
      JSON.parse(v)
    rescue JSON::ParserError
      v
    end
  end
end
