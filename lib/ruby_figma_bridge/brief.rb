# lib/brief.rb
# 把会话里手动跑通的 design-to-code 流程固化成一条调用：
# get_design_context(skillNames) → sparse 批量补拉 → variables → code_connect → interactions/motion → screenshot
# 与官方 figma-design-to-code skill 的步骤一一对应（见 docs/research-notes.md）。

require "json"
require "base64"
require "fileutils"

module RubyFigmaBridge
  # sparse 响应判定：只认明确字段，避免「JSON 里任意文本出现 sparse 就误触发补拉」。
  # 兼容几种常见形态：顶层 sparse/isSparse 布尔、meta.sparse/meta.isSparse。
  def self.sparse_response?(design)
    return false unless design.is_a?(Hash)
    design["sparse"] == true || design["isSparse"] == true ||
      design["is_sparse"] == true ||
      design.dig("meta", "sparse") == true || design.dig("meta", "isSparse") == true
  end

  # 从 get_metadata XML 中提取子节点 ID（复用 LayerLint 的解析，替代正则扫描，不受尾部说明文本干扰）
  def self.metadata_child_ids(meta_xml, root_id)
    root = LayerLint.parse_tree(LayerLint.extract_xml(meta_xml))
    ids = []
    root.each_descendant { |n| ids << n.id if n.id }
    ids.uniq.reject { |x| x == root_id || x == root.id }
  end

  def self.build_brief(figma, node_id:, languages: "typescript", frameworks: "react",
                         with_motion: false, child_batch_limit: 20, screenshot_out: nil,
                         responsive_check: false)
    target = { file_key: figma.file_key, node_id: node_id }
    brief = { target: target, generated_at: Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ") }
    meta = nil

    design = figma.get_design_context(node_id: node_id, clientLanguages: languages,
                                      clientFrameworks: frameworks, skillNames: "figma-design-to-code")
    brief[:design_context] = design

    # sparse 响应：用 metadata 拿子节点 id，批量补拉高保真上下文（官方 skill 原文）
    if sparse_response?(design)
      meta = figma.get_metadata(node_id: node_id)
      child_ids = metadata_child_ids(meta, node_id)
      total = [child_ids.length, child_batch_limit].min
      extra = []
      child_ids.first(child_batch_limit).each_with_index do |cid, i|
        warn format("  sparse 补拉 %d/%d: %s", i + 1, total, cid) # 串行调用，进度可见
        begin
          extra << figma.get_design_context(node_id: cid, skillNames: "figma-design-to-code")
        rescue StandardError => e
          warn "  补拉失败 #{cid}: #{e.message[0, 120]}"
        end
      end
      brief[:sparse_children_batch] = extra
      brief[:sparse_note] = "父节点响应 sparse，已批量补拉 #{extra.length} 个子节点"
    end

    brief[:design_tokens] = begin
      figma.get_variable_defs(node_id: node_id)
    rescue StandardError
      nil
    end
    brief[:code_connect_map] = begin
      figma.get_code_connect_map(node_id: node_id)
    rescue StandardError
      nil
    end
    brief[:interactions] = begin
      figma.get_interaction_context(node_id: node_id, mode: "overview")
    rescue StandardError
      nil
    end
    brief[:motion] = if with_motion
                       begin
                         figma.get_motion_context(node_id: node_id, recursive: true)
                       rescue StandardError
                         nil
                       end
                     end

    # 截图：传 screenshot_out 时 base64 落地为 PNG，brief 里只存元数据（路径/尺寸），避免 brief.json 膨胀；
    # 不传时保留原始响应（兼容旧调用方），但提示调用方传 screenshot_out。
    shot = figma.get_screenshot(node_id: node_id, max_dimension: 2048, enable_base64: true)
    if screenshot_out
      b64 = Util.find_base64(shot)
      if b64
        FileUtils.mkdir_p(File.dirname(screenshot_out))
        File.binwrite(screenshot_out, Base64.decode64(b64))
        # 响应可能是 Hash 或「JSON+说明文本」字符串，两种形态都尽量提取尺寸
        width = shot.is_a?(Hash) ? shot["width"] : shot.to_s[/"width":\s*(\d+)/, 1]
        height = shot.is_a?(Hash) ? shot["height"] : shot.to_s[/"height":\s*(\d+)/, 1]
        brief[:screenshot] = {
          path: screenshot_out,
          width: width.to_i > 0 ? width.to_i : nil,
          height: height.to_i > 0 ? height.to_i : nil
        }
      else
        brief[:screenshot] = { path: nil, note: "响应中没有内联 base64，截图未落地" }
      end
    else
      warn "build_brief: 未传 screenshot_out，截图 base64 保留在返回结构中（可能很大）；建议传 screenshot_out 落地为文件"
      brief[:screenshot] = shot
    end
    # 响应式 frame 命名识别（"<基名> @ 360" 约定，借鉴 FigmaToCode）。
    # 默认关闭：非 sparse 路径要多打一次 get_metadata，远程额度稀缺时按需开启。
    if responsive_check
      begin
        meta ||= figma.get_metadata(node_id: node_id)
        root = LayerLint.parse_tree(LayerLint.extract_xml(meta))
        variants = BriefV2.detect_responsive_variants(root)
        brief[:responsive_variants] = variants unless variants.empty?
      rescue StandardError => e
        warn "  响应式变体识别跳过: #{e.message[0, 120]}"
      end
    end

    brief[:fidelity_checklist] = FIDELITY_CHECKLIST
    brief
  end
end
