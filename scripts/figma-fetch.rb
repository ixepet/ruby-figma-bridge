#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-fetch
# @desc Figma REST API 直读（PAT 即可，不占 MCP 额度，任何套餐可用）。
#       Direct read of Figma REST API with a PAT — no MCP quota consumed, works on any plan.
#       支持 nodes 结构 / meta 元数据 / styles / components / variables / images 渲染 URL，
#       可把渲染图直接下载到本地目录（--download=true）。
# @usage ruby scripts/figma-fetch.rb "https://www.figma.com/design/KEY/F?node-id=1-2" --what=nodes
#        ruby scripts/figma-fetch.rb "<url>" --what=images --download=true --out_dir=./figma-assets --scale=2
#        figma-bridge fetch "<url>" --what=meta --depth=2 --out=meta.json
#        figma-bridge fetch "<url>" --output_format=tree   # 省 token：globalVars 去重 + 位置编码
#        figma-bridge fetch "<url>" --output_format=tree --budget=2000   # 按重要性排序装预算、超限折叠子树 / rank & fold to fit context
require_relative "../lib/ruby_figma_bridge"
require "json"
require "fileutils"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "file_key" => "",        # 覆盖旗标：直接指定 fileKey（可省略 url）
  "node_id" => "",         # 覆盖旗标：覆盖 URL 解析出的节点 ID
  "depth" => nil,          # nodes/meta: 限制遍历深度
  "what" => "nodes",       # nodes | meta | styles | components | variables | images
  "ids" => "",             # 逗号分隔节点 ID 列表，缺省用 URL/node_id 的单个节点
  "format" => "png",       # images: png | jpg | svg | pdf
  "scale" => 1,            # images: 导出倍率
  "branches" => nil,       # meta: true/false 透传给 REST
  "output_format" => "json", # what=nodes 的输出格式：json | yaml | tree（省 token，见 DesignFormat）
  "budget" => nil,       # what=nodes 上下文预算（近似 token 数）：按重要性排序装预算，超限逐级折叠子树
                          # context budget in approx tokens; over-budget subtrees fold to [collapsed:] lines
  "token" => "",           # 覆盖 PAT（一般用 FIGMA_API_KEY 即可）
  "config" => "",          # 配置文件路径（多级查找见 Config.find）
  "out" => "",             # 非空则把 JSON 写入该文件（默认 stdout）
  "download" => false,     # true 且 what=images：把渲染图下载到 out_dir
  "out_dir" => "./figma-assets"
}

module FigmaFetch
  WHATS = %w[nodes meta styles components variables images].freeze

  module_function

  # 位置参数 URL（走 resolve_target）+ 覆盖旗标 → {file_key:, node_id:}（纯函数，供测试）
  # file_key 旗标非空则完全忽略 url；URL 缺 node-id 时不报错（meta/styles 等文件级 what 用得上），
  # 需要节点 ID 的 what 由 dispatch 再校验。
  def target(url:, file_key:, node_id:)
    fk = file_key.to_s.strip
    nid = node_id.to_s.strip
    if fk.empty?
      begin
        t = RubyFigmaBridge.resolve_target(url)
        fk = t[:file_key]
        nid = t[:node_id].to_s if nid.empty?
      rescue ArgumentError => e
        raise e unless e.message.include?("node-id")
        fk = RubyFigmaBridge.parse_figma_url(url).file_key
      end
    end
    raise ArgumentError, "缺少 file_key：请给出 Figma URL 或 --file_key" if fk.empty?
    { file_key: fk, node_id: nid.empty? ? nil : nid.tr("-", ":") }
  end

  def split_ids(v)
    return [] if v.nil?
    Array(v).flat_map { |x| x.to_s.split(",") }.map(&:strip).reject(&:empty?)
  end

  # 按 what 分发到 RestClient 对应端点（client 只要鸭子类型响应即可，供测试注入假对象）
  def dispatch(client, tgt, args)
    what = (args["what"] || "nodes").to_s
    ids = split_ids(args["ids"])
    ids = [tgt[:node_id]].compact if ids.empty?
    case what
    when "nodes"
      require_ids!(ids, what)
      client.file_nodes(tgt[:file_key], ids: ids, depth: args["depth"])
    when "meta"
      client.file_meta(tgt[:file_key], depth: args["depth"], branches: args["branches"])
    when "styles"
      client.styles(tgt[:file_key])
    when "components"
      client.components(tgt[:file_key])
    when "variables"
      client.variables(tgt[:file_key])
    when "images"
      require_ids!(ids, what)
      client.images(tgt[:file_key], ids: ids,
                    format: args["format"].to_s.empty? ? "png" : args["format"].to_s,
                    scale: args["scale"] || 1)
    else
      raise ArgumentError, "未知 --what=#{what}（可选: #{WHATS.join(" | ")}）"
    end
  end

  def require_ids!(ids, what)
    return unless ids.empty?
    raise ArgumentError, "what=#{what} 需要节点 ID：用带 ?node-id= 的 URL，或传 --node_id / --ids"
  end

  # images 响应 → {nodeId => 渲染URL}
  def render_urls(data)
    h = data.is_a?(Hash) ? data["images"] : nil
    raise RubyFigmaBridge::RestError, "images 响应缺少 images 映射: #{data.inspect[0, 200]}" unless h.is_a?(Hash)
    h
  end

  # 节点 ID 转安全文件名："1:2" → "1-2"
  def safe_name(node_id)
    node_id.to_s.gsub(%r{[^A-Za-z0-9._-]}, "-")
  end

  def truthy?(v)
    [true, 1, "true", "1", "yes"].include?(v.is_a?(String) ? v.downcase : v)
  end

  # 主流程；client 可注入（测试用假 RestClient）
  def main(args, client: nil)
    tgt = target(url: args["url"], file_key: args["file_key"], node_id: args["node_id"])
    client ||= RubyFigmaBridge::RestClient.new(
      token: (args["token"].to_s.empty? ? nil : args["token"]),
      config_path: (args["config"].to_s.empty? ? nil : args["config"])
    )
    what = (args["what"] || "nodes").to_s
    data = dispatch(client, tgt, args)

    # what=nodes 支持省 token 输出（yaml/tree 走 DesignFormat：CSS 对齐属性名 + globalVars 去重）；
    # --budget 时 json 也走 DesignFormat，输出附带 budget/folded 元数据（见 spec/budget_spec.rb）
    ofmt = (args["output_format"] || "json").to_s
    budget = args["budget"]
    budget = nil if budget == false || budget.to_s.strip.empty?
    if what != "nodes" && !budget.nil?
      warn "⚠️  --budget 仅配合 --what=nodes 生效，已忽略"
      budget = nil
    end
    rendered =
      if what == "nodes" && (%w[yaml tree].include?(ofmt) || !budget.nil?)
        out = RubyFigmaBridge::DesignFormat.convert(data, format: ofmt, budget: budget)
        out.is_a?(String) ? out : JSON.pretty_generate(out)
      else
        JSON.pretty_generate(data)
      end
    out = args["out"].to_s
    if out.empty?
      puts rendered
    else
      FileUtils.mkdir_p(File.dirname(File.expand_path(out)))
      File.write(out, rendered.end_with?("\n") ? rendered : rendered + "\n")
      warn "✓ 已写入 #{out}"
    end

    if truthy?(args["download"])
      if what == "images"
        dir = args["out_dir"].to_s
        dir = "./figma-assets" if dir.empty?
        ext = args["format"].to_s.empty? ? "png" : args["format"].to_s
        count = 0
        render_urls(data).each do |nid, u|
          next unless u.is_a?(String) && u.start_with?("http")
          path = client.download_to(u, dir, "#{safe_name(nid)}.#{ext}")
          warn "✓ 已下载 #{path}"
          count += 1
        end
        warn "⚠️  images 响应里没有可下载的 URL" if count.zero?
      else
        warn "⚠️  --download 仅配合 --what=images 生效，已忽略"
      end
    end
    data
  end
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  begin
    FigmaFetch.main(ARGS)
  rescue RubyFigmaBridge::RestError => e
    warn "✗ REST 失败: #{e.message}"
    exit 3
  rescue RubyFigmaBridge::DesignFormat::Error => e
    warn "✗ 格式/预算错误: #{e.message}"
    exit 1
  rescue ArgumentError => e
    warn "✗ 参数错误: #{e.message}"
    exit 1
  end
end
