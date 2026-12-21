# lib/figma_url.rb
# Figma URL 解析。规则与官方 Figma MCP 文档一致（Claude Code / Codex 都按同样规则解析用户贴的链接）：
#   https://figma.com/design/:fileKey/:fileName?node-id=1-2        → fileKey, nodeId "1:2"
#   https://figma.com/design/:fileKey/branch/:branchKey/:fileName   → fileKey = branchKey
#   https://figma.com/make/:makeFileKey/:fileName                 → is_make，get_design_context 用 nodeId "0:1"
#   https://figma.com/board|slides|spec/:fileKey/...               → 同理
#   node-id 可能是 "1-2" 或 "1%3A2"，统一转成冒号形式 "1:2"
#   链接不带 node-id → node_id = nil（get_metadata 不传 nodeId 时可列出顶层页面）

require "uri"

module RubyFigmaBridge
  ParsedUrl = Struct.new(:file_key, :node_id, :kind, :is_make, :is_branch)

  def self.parse_figma_url(input)
    s = input.to_s.strip
    m = %r{\Ahttps?://([^/?#]+)([^?#]*)(\?[^#]*)?(#.*)?\z}.match(s)
    raise ArgumentError, "无法解析的 URL: #{input}" unless m
    host = m[1]
    unless /(^|\.)figma\.com\z/.match?(host)
      raise ArgumentError, "不是 figma.com 的链接: #{host}"
    end
    path = m[2] || "/"
    query = m[3] || ""
    parts = path.split("/").reject(&:empty?)
    kind = parts[0] || "unknown"
    file_key = parts[1] || ""
    is_branch = false
    if kind == "design" && parts[2] == "branch"
      file_key = parts[3] || "" # /design/:fileKey/branch/:branchKey/... → branchKey 当 fileKey
      is_branch = true
    end
    qm = /(?:\?|&)node-id=([^&]*)/.match(query)
    node_id = nil
    if qm && !qm[1].empty?
      node_id = URI.decode_www_form_component(qm[1]).tr("-", ":")
    end
    raise ArgumentError, "无法从 URL 提取 fileKey: #{input}" if file_key.empty?
    ParsedUrl.new(file_key, node_id, kind, kind == "make", is_branch)
  end

  # 拿到 get_design_context 可直接用的 {file_key:, node_id:}
  def self.resolve_target(url, default_make_node_id: "0:1")
    p = parse_figma_url(url)
    node_id = p.node_id
    node_id ||= default_make_node_id if p.is_make
    unless node_id
      raise ArgumentError, "URL 缺少 node-id，请使用带 ?node-id= 的节点链接: #{url}"
    end
    { file_key: p.file_key, node_id: node_id }
  end
end
