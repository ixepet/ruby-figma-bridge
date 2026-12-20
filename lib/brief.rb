# lib/brief.rb
# 把会话里手动跑通的 design-to-code 流程固化成一条调用：
# get_design_context(skillNames) → sparse 批量补拉 → variables → code_connect → interactions/motion → screenshot
# 与官方 figma-design-to-code skill 的步骤一一对应（见 docs/research-notes.md）。

require "json"

module FigmaBridge
  def self.build_brief(figma, node_id:, languages: "typescript", frameworks: "react",
                         with_motion: false, child_batch_limit: 20)
    target = { file_key: figma.file_key, node_id: node_id }
    brief = { target: target, generated_at: Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ") }

    design = figma.get_design_context(node_id: node_id, clientLanguages: languages,
                                      clientFrameworks: frameworks, skillNames: "figma-design-to-code")
    brief[:design_context] = design

    # sparse 响应：用 metadata 拿子节点 id，批量补拉高保真上下文（官方 skill 原文）
    if JSON.generate(design).include?("sparse")
      meta = figma.get_metadata(node_id: node_id)
      child_ids = meta.to_s.scan(/id="([^"]+)"/).flatten.uniq.reject { |x| x == node_id }
      extra = child_ids.first(child_batch_limit).map do |cid|
        begin
          figma.get_design_context(node_id: cid, skillNames: "figma-design-to-code")
        rescue StandardError
          nil
        end
      end.compact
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
    brief[:screenshot] = figma.get_screenshot(node_id: node_id, max_dimension: 2048, enable_base64: true)
    brief[:fidelity_checklist] = FIDELITY_CHECKLIST
    brief
  end
end
