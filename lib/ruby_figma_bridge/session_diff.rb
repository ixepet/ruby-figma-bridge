# lib/session_diff.rb
# 会话快照差异引擎 —— 比较«上一轮结束时的快照»与«当前状态»， 输出人类修改报告。
# 配合 scripts/figma-snapshot.rb（轮末存快照）与 scripts/figma-sync.rb（轮初对照）使用。
# 安全模型（用户确认）：用户手动修改拥有最高优先级，AI 永不覆盖；
# 检测到«把我的设计修改应用到所有相关页面»类请求时强制先出报告；
# 铺展前必须询问«新建 frame（默认）还是覆盖原图»，未经确认禁止写操作。
#
# 匹配规则：优先按节点 ID 匹配；未匹配的按 (名称, 类型) 配对为«重建/重克隆»候选
# （弹窗背景整帧重 clone 会产生大量 ID 变化，按名称配对可识别为«结构一致的重建»）。
# 比较字段：name / type / x / y / width / height / hidden（浮点容差 0.01）。
# 边界：get_metadata 不含填充色/文字内容/字体 —— 颜色类手动修改本引擎不可见，
# 报告中标注«样式层需用 get_design_context 对变化节点进一步检查»。

module RubyFigmaBridge
  module SessionDiff
    EPSILON = 0.01

    Result = Struct.new(:added, :removed, :modified, :rebuilt, :stats)

    PROTOCOL_BLOCK = <<~MD.freeze
      ## 本轮操作协议（强制，无论是否开启深思考）
      - 检测到«把我的设计修改应用到所有相关页面»类请求时：**强制先输出本报告（或摘要）请用户判断，禁止直接开写**；
      - 铺展方式必须询问用户：**新建 frame（副本，默认，不覆盖原图）还是覆盖原图**；默认新建 frame；
      - 任何写操作前必须获得用户明确确认；**用户手动修改拥有最高优先级，AI 永不覆盖**。
    MD

    DEEP_BLOCK = <<~MD.freeze
      ## 深思考模式：意图分析提示（--deep=true 已开启）
      > 给 AI 的工作指令：
      > 1. 逐条分析«人类修改检测»中每条修改的意图：局部微调 / 错位修复 / 设计语言变化（色彩、圆角、间距体系）？
      > 2. 判断修改是否与设计 token、FIDELITY_CHECKLIST、图层组织规范冲突；
      > 3. 若用户本轮请求属于«把我的修改应用到所有相关页面»类：先向用户展示本报告摘要请其判断，再列出铺展候选（相关页面/节点清单与理由）；
      > 4. 铺展前必须询问用户：新建 frame（副本，默认，不覆盖原图）还是覆盖原图？
      > 5. 任何写操作前必须获得用户明确确认；用户手动修改拥有最高优先级，禁止覆盖。
    MD

    STYLE_HINT = "样式层提示：get_metadata 不含填充色/文字内容/字体，以上检测覆盖结构与几何；颜色、字号、文本内容类手动修改需用 get_design_context 对变化节点补拉确认。"

    class << self
      def flatten(root)
        map = {}
        walk = lambda do |n|
          map[n.id] = n if n.id
          n.children.each { |c| walk.call(c) }
        end
        walk.call(root)
        map
      end

      def diff(old_xml, new_xml)
        old_root = LayerLint.parse_tree(LayerLint.extract_xml(old_xml))
        new_root = LayerLint.parse_tree(LayerLint.extract_xml(new_xml))
        old_map = flatten(old_root)
        new_map = flatten(new_root)

        added = []
        removed = []
        modified = []

        old_map.each do |id, on|
          nn = new_map[id]
          if nn
            changes = compare_nodes(on, nn)
            modified << { id: id, name: nn.name, path: nn.path, changes: changes } unless changes.empty?
          else
            removed << on
          end
        end
        new_map.each do |id, nn|
          added << nn unless old_map.key?(id)
        end

        # 未匹配节点按 (name, type) 配对 → 重建/重克隆候选（配对后整棵子树一并消费，避免父子重复报告）
        rebuilt, consumed_old, consumed_new = pair_rebuilt(removed, added)
        removed = removed.reject { |n| consumed_old[n.id] }
        added = added.reject { |n| consumed_new[n.id] }

        stats = {
          old_nodes: old_map.length,
          new_nodes: new_map.length,
          added: added.length,
          removed: removed.length,
          modified: modified.length,
          rebuilt: rebuilt.length
        }
        Result.new(added, removed, modified, rebuilt, stats)
      end

      def compare_nodes(on, nn)
        changes = []
        changes << { field: "name", old: on.name, new: nn.name } if on.name != nn.name
        changes << { field: "type", old: on.type, new: nn.type } if on.type != nn.type
        %w[x y w h].each do |f|
          ov = on.send(f)
          nv = nn.send(f)
          changes << { field: f, old: ov, new: nv } if (ov - nv).abs > EPSILON
        end
        changes << { field: "hidden", old: on.hidden, new: nn.hidden } if on.hidden != nn.hidden
        changes
      end

      # 按 (name, type) 配对 removed/added，识别整帧重建（重 clone）。
      # 返回 [pairs, consumed_old_ids, consumed_new_ids]：配对成功的节点连同其整棵子树一起消费。
      # 先按 [name, type] 建索引，配对从 O(n*m) 降为 O(n+m)。
      def pair_rebuilt(removed, added)
        pairs = []
        consumed_old = {}
        consumed_new = {}
        mark_subtree = lambda do |node, consumed|
          consumed[node.id] = true
          node.children.each { |c| mark_subtree.call(c, consumed) }
        end
        # 建索引：[name, type] => [candidate nodes]（保持 added 的文档顺序）
        index = Hash.new { |h, k| h[k] = [] }
        added.each { |nn| index[[nn.name, nn.type]] << nn }
        removed.each do |on|
          next if consumed_old[on.id]
          candidates = index[[on.name, on.type]]
          match = candidates.find { |nn| !consumed_new[nn.id] }
          next unless match
          old_sig = subtree_signature(on)
          new_sig = subtree_signature(match)
          pairs << {
            old_id: on.id, new_id: match.id, name: on.name, type: on.type,
            old_path: on.path, new_path: match.path,
            structure_same: old_sig == new_sig,
            structure_diff_count: multiset_diff_count(old_sig, new_sig)
          }
          mark_subtree.call(on, consumed_old)
          mark_subtree.call(match, consumed_new)
        end
        [pairs, consumed_old, consumed_new]
      end

      def subtree_signature(node)
        sig = []
        node.each_descendant { |d| sig << "#{d.type}:#{d.name}" }
        sig.sort
      end

      def multiset_diff_count(a, b)
        counts = Hash.new(0)
        a.each { |x| counts[x] += 1 }
        b.each { |x| counts[x] -= 1 }
        counts.values.map(&:abs).sum
      end

      def format_change(ch)
        ov = ch[:old]
        nv = ch[:new]
        if ov.is_a?(Float) || nv.is_a?(Float)
          delta = (nv.to_f - ov.to_f).round(2)
          format("%s: %s → %s（Δ%+g）", ch[:field], ov.round(2), nv.round(2), delta)
        else
          format("%s: 「%s」 → 「%s」", ch[:field], ov, nv)
        end
      end

      def format_markdown(result, meta: {})
        stats = result.stats
        lines = []
        lines << "# figma-sync 会话对照报告：#{meta[:node_name]} (`#{meta[:node_id]}`)"
        lines << ""
        lines << "- 基准快照：#{meta[:snapshot_desc] || "（未提供）"}"
        lines << "- 当前状态：#{meta[:current_desc] || "（未提供）"}"
        lines << "- 节点统计：基准 #{stats[:old_nodes]} → 当前 #{stats[:new_nodes]}（新增 #{stats[:added]} / 删除 #{stats[:removed]} / 修改 #{stats[:modified]} / 重建 #{stats[:rebuilt]}）"
        lines << ""

        lines << "## 人类修改检测（相对基准快照）"
        lines << ""
        if result.modified.empty? && result.added.empty? && result.removed.empty? && result.rebuilt.empty?
          lines << "- 未检测到任何变化：当前状态与基准快照一致。"
          lines << ""
        end

        unless result.modified.empty?
          lines << "### 修改（#{result.modified.length}）"
          result.modified.each do |m|
            changes = m[:changes].map { |c| format_change(c) }.join("；")
            lines << "- `#{m[:id]}` **#{LayerLint.truncate(m[:name])}** — #{changes}"
            lines << "  - 路径：#{LayerLint.truncate(m[:path], 80)}"
          end
          lines << ""
        end

        unless result.added.empty?
          lines << "### 新增（#{result.added.length}）"
          result.added.first(10).each do |n|
            lines << "- `#{n.id}` **#{LayerLint.truncate(n.name)}**（#{n.type}）"
            lines << "  - 路径：#{LayerLint.truncate(n.path, 80)}"
          end
          lines << "- …其余 #{result.added.length - 10} 条省略" if result.added.length > 10
          lines << ""
        end

        unless result.removed.empty?
          lines << "### 删除（#{result.removed.length}）"
          result.removed.first(10).each do |n|
            lines << "- `#{n.id}` **#{LayerLint.truncate(n.name)}**（#{n.type}）"
            lines << "  - 路径：#{LayerLint.truncate(n.path, 80)}"
          end
          lines << "- …其余 #{result.removed.length - 10} 条省略" if result.removed.length > 10
          lines << ""
        end

        unless result.rebuilt.empty?
          lines << "### 重建/重克隆（#{result.rebuilt.length}，按名称配对，ID 已变化）"
          result.rebuilt.each do |r|
            struct = r[:structure_same] ? "结构一致" : "结构差异 #{r[:structure_diff_count]} 个节点"
            lines << "- `#{r[:old_id]}` → `#{r[:new_id]}` **#{LayerLint.truncate(r[:name])}**（#{r[:type]}）—— #{struct}"
          end
          lines << ""
        end

        lines << STYLE_HINT
        lines << ""
        lines << DEEP_BLOCK if meta[:deep]
        lines << PROTOCOL_BLOCK
        lines.join("\n") + "\n"
      end
    end
  end
end
