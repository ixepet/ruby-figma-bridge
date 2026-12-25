# lib/layer_lint.rb
# 图层组织体检引擎 —— 把 docs/layer-organization.md 的规范变成可执行检查。
# 输入：get_metadata 返回的结构树 XML（尾部可能附带 IMPORTANT 说明文本，会自动裁掉）。
# 输出：{ root:, issues:, stats:, strict: }，用 format_markdown 渲染报告。
#
# 规则（error 影响渲染正确性 / warn 规范偏差 / info 建议）：
#   R1 zone-prefix   warn  屏幕级容器的子帧应带 NN_ 数字前缀（弹窗浮层模式命名 Background/遮罩/弹窗/toast 豁免）
#   R2 prefix-order  warn  数字前缀需与 z 序（children 顺序）一致（非递减）
#   R3 default-name  warn  关键路径残留默认名（Rectangle 123 / Group 45 / image 1 …）
#                           位于 00_背景/背景* 装饰区内降级为 info
#   R4 modal-bg      warn  名含「弹窗」的帧必须有「背景…」子帧（弹窗页标准结构：背景克隆帧+遮罩+弹窗+toast）
#   R5 overlay-z     error 遮罩/toast/遮盖之后不允许再出现背景区节点（否则浮层会被背景盖住）
#   R6 toast-last    warn  toast 节点必须位于父容器最后 2 个子节点内（浮层最高 z 序）
#   R7 root-text     info  文本直接挂在画布根下（未分组）
#   R8 empty-frame   info  空帧（无子节点）
#   R9 auto-layout   warn  仅在明确 layoutMode=NONE 且子节点沿主轴递增时建议 auto layout；缺失属性不误报
#   R9b/R9c          warn/info 负间距与冗余 auto-layout wrapper 检查
#   R10 group-vs-frame info  group 节点承载布局职责时建议改用 frame（官方：group 无 layout/fills/effects）
# strict: true 时 warn 升级为 error（CI 门禁）。隐藏节点（hidden=true）不参与体检。

require "rexml/document"

module RubyFigmaBridge
  module LayerLint
    Node = Struct.new(:id, :type, :name, :x, :y, :w, :h, :hidden, :children, :parent, :raw_attributes) do
      def path_names
        names = []
        n = self
        while n
          names.unshift(n.name.to_s)
          n = n.parent
        end
        names
      end

      def path
        path_names.join(" / ")
      end

      def each_descendant(&blk)
        children.each do |c|
          blk.call(c)
          c.each_descendant(&blk)
        end
      end

      def in_background_zone?
        n = self
        while n
          return true if n.name.to_s =~ /\A(?:\d{2}_背景|背景)/
          n = n.parent
        end
        false
      end

      # Auto Layout 便捷方法（基于 raw_attributes；仅在 metadata 提供这些属性时可用）
      def layout_mode
        raw_attributes && raw_attributes["layoutMode"]
      end

      def has_auto_layout?
        layout_mode && layout_mode != "NONE"
      end

      # metadata 可能来自不含 layoutMode 的离线 XML。未知不等于 NONE，
      # 不能据此断言节点「未使用 Auto Layout」。
      def layout_mode_known?
        !raw_attributes.nil? && raw_attributes.key?("layoutMode")
      end

      def item_spacing
        raw_attributes && raw_attributes["itemSpacing"]&.to_f
      end
    end

    Issue = Struct.new(:rule, :severity, :node_id, :node_name, :path, :message)

    DEFAULT_NAME = /\A(?:Rectangle|Group|Frame|Ellipse|Vector|Star|Line|Polygon|Text|Image|Component|Instance|Section|Boolean)[\s_\-]*\d*\z/i
    # 中英文命名都识别（规范文档见 docs/layer-organization.md）：遮罩/mask/dim/overlay、toast、遮盖、浮层
    OVERLAY_NAME = /遮罩|mask|dim|overlay|toast|遮盖|浮层/i
    BG_ZONE_NAME = /\A(?:\d{2}_(?:背景|bg|background)|背景|bg|background)/i
    ZONE_PREFIX = /\A(\d{2})_/
    MODAL_OVERLAY_EXEMPT = /\A(?:\d{2}_(?:背景|bg|background)|背景|bg|background|遮罩|mask|dim|弹窗|modal|toast)/i
    RULE_NAMES = {
      "R1" => "zone-prefix（分区数字前缀）",
      "R2" => "prefix-order（前缀与 z 序一致）",
      "R3" => "default-name（默认名可寻址性）",
      "R4" => "modal-bg（弹窗页背景克隆帧）",
      "R5" => "overlay-z（浮层 z 序）",
      "R6" => "toast-last（toast 置顶）",
      "R7" => "root-text（根下文本分组）",
      "R8" => "empty-frame（空帧）",
      "R9" => "auto-layout（显式 NONE 且呈流式排列的容器）",
      "R9b" => "negative-auto-layout-gap（auto layout 间距为负）",
      "R9c" => "leftover-frames（auto layout 内不必要的嵌套 auto layout）",
      "R10" => "group-vs-frame（group 承载布局职责应改用 frame）"
    }.freeze

    class << self
      # 裁出纯 XML：get_metadata 尾部可能附带说明文本。
      # 兜底：优先找 <canvas / <?xml / <frame 等真正的标签起点，避免前缀说明文本里的 <（如 URL）被误当作起点。
      def extract_xml(str)
        s = str.to_s.strip
        start = s.index(/<(?:canvas|frame|section|component|instance|board|\?xml)/) || s.index("<")
        return nil unless start
        s = s[start..-1]
        # 跳过 <?xml ...?> 声明，找到真正的根元素
        if s.start_with?("<?xml") && ( decl_end = s.index("?>") )
          s = s[(decl_end + 2)..-1].to_s.lstrip
        end
        root = s[/\A<([A-Za-z][\w-]*)/, 1]
        return nil unless root
        close = s.rindex("</#{root}>")
        if close
          s = s[0, close + root.length + 3] # "</root>" 长度 = root.length + 3
        else
          first = s.index(">")
          s = s[0..first] if first # 自闭合根 <root ... />
        end
        s
      end

      def parse_tree(xml)
        doc = REXML::Document.new(xml)
        raise ArgumentError, "XML 根节点为空" unless doc.root
        build_node(doc.root, nil)
      rescue REXML::ParseException => e
        raise ArgumentError, "metadata XML 解析失败，文件可能被截断或不是完整的 get_metadata 输出：#{e.message}"
      end

      def build_node(el, parent)
        n = Node.new
        n.id = el.attributes["id"]
        n.type = el.name
        n.name = el.attributes["name"] || el.name
        n.x = el.attributes["x"].to_f
        n.y = el.attributes["y"].to_f
        n.w = el.attributes["width"].to_f
        n.h = el.attributes["height"].to_f
        n.hidden = el.attributes["hidden"] == "true"
        n.parent = parent
        n.children = []
        # 保留 XML 全部原始属性（layoutMode / itemSpacing / paddingTop / primaryAxisAlignItems 等）
        # Auto Layout 专项规则（R9/R9b/R9c）需要读这些
        attrs = {}
        el.attributes.each { |k, v| attrs[k] = v }
        n.raw_attributes = attrs
        el.elements.each do |child|
          c = build_node(child, n)
          n.children << c unless c.hidden # 隐藏节点及其子树不参与体检
        end
        n
      end

      def default_name?(name)
        name.to_s =~ DEFAULT_NAME ? true : false
      end

      # 屏幕级容器：root 是画布时取其顶层帧子节点，否则 root 自身
      def screen_containers(root)
        if root.type == "canvas"
          root.children.select { |c| c.type == "frame" }
        else
          [root]
        end
      end

      def lint_metadata(metadata, strict: false)
        xml = extract_xml(metadata)
        raise ArgumentError, "无法从返回内容中提取 XML 结构树" if xml.nil? || xml.empty?
        root = parse_tree(xml)
        issues = []
        all = [root]
        root.each_descendant { |n| all << n }

        stats = { nodes: all.length, frames: 0, texts: 0, default_names: 0, addressable: 0, layout_mode_unknown: 0 }
        all.each do |n|
          if n.type == "frame"
            stats[:frames] += 1
            stats[:layout_mode_unknown] += 1 unless n.layout_mode_known?
          end
          stats[:texts] += 1 if n.type == "text"
          if default_name?(n.name)
            stats[:default_names] += 1
          else
            stats[:addressable] += 1
          end
        end

        # 逐节点规则：R3 / R7 / R8
        all.each do |n|
          next if n.equal?(root)
          if default_name?(n.name)
            sev = n.in_background_zone? ? "info" : "warn"
            msg = "默认名「#{n.name}」无法按名寻址"
            msg += "（背景装饰区，可接受）" if sev == "info"
            add_issue(issues, "R3", sev, n, msg)
          end
          if n.type == "text" && n.parent.equal?(root) && root.type == "canvas"
            add_issue(issues, "R7", "info", n, "文本直接挂在画布根下，建议归入分区帧")
          end
          if n.type == "frame" && n.children.empty?
            add_issue(issues, "R8", "info", n, "空帧（无子节点），建议删除或填充")
          end
        end

        # 屏幕级容器规则：R1 / R2 / R4（R4 只查屏幕级「弹窗…」页，不查弹窗内部卡片）
        screen_containers(root).each do |container|
          check_zone_prefix(container, issues)
          check_prefix_order(container, issues)
          check_modal_bg(container, issues)
        end

        # 所有容器规则：R5 / R6 / R9 / R9b / R9c / R10
        all.each do |n|
          next unless %w[frame canvas section group].include?(n.type)
          check_overlay_zorder(n, issues)
          check_toast_last(n, issues)
          check_auto_layout_suggestion(n, issues)
          check_negative_auto_layout_gap(n, issues)  # R9b
          check_leftover_frames(n, issues)            # R9c
          check_group_vs_frame(n, issues)
        end

        issues = escalate(issues) if strict
        { root: root, issues: issues, stats: stats, strict: strict }
      end

      # 也接受直接传 XML 文件内容（离线模式）
      def lint_file(path, strict: false)
        lint_metadata(File.read(path), strict: strict)
      end

      def add_issue(issues, rule, severity, node, message)
        issues << Issue.new(rule, severity, node.id, node.name, node.path, message)
      end

      def escalate(issues)
        issues.map do |i|
          i.severity == "warn" ? Issue.new(i.rule, "error", i.node_id, i.node_name, i.path, i.message) : i
        end
      end

      # R1：屏幕级容器的子帧应带 NN_ 前缀（弹窗浮层模式命名豁免）
      def check_zone_prefix(container, issues)
        frames = container.children.select { |c| c.type == "frame" }
        return if frames.length < 2 # 单帧容器不检查，避免噪声
        frames.each do |c|
          next if c.name.to_s =~ ZONE_PREFIX
          next if c.name.to_s =~ MODAL_OVERLAY_EXEMPT
          add_issue(issues, "R1", "warn", c, "子帧「#{c.name}」缺少 NN_ 分区前缀（规范：00_背景/01_顶部/02_内容…）")
        end
      end

      # R2：数字前缀需与 children 顺序（z 序）一致，且同一前缀不允许重复出现
      def check_prefix_order(container, issues)
        last = nil
        seen = {}
        container.children.each do |c|
          m = ZONE_PREFIX.match(c.name.to_s)
          next unless m
          num = m[1].to_i
          if seen[num]
            add_issue(issues, "R2", "warn", c, "分区前缀 #{m[1]} 重复出现（先见于「#{seen[num]}」），同级分区前缀应唯一")
          else
            seen[num] = c.name
          end
          if last && num < last[:num]
            add_issue(issues, "R2", "warn", c, "分区前缀 #{m[1]} 排在 #{last[:num]} 之后，前缀与 z 序不一致")
          end
          last = { num: num, name: c.name } if last.nil? || num >= last[:num]
        end
      end

      # R4：名含「弹窗」/modal 的屏幕级帧必须有「背景…」/background 子帧
      def check_modal_bg(container, issues)
        return unless container.name.to_s =~ /弹窗|modal/i
        has_bg = container.children.any? { |c| c.type == "frame" && c.name.to_s =~ /\A(?:背景|bg|background)/i }
        return if has_bg
        add_issue(issues, "R4", "warn", container, "弹窗页缺少「背景…」子帧（规范：整帧 clone 列表页当背景，避免手绘漂移）")
      end

      # R5：浮层（遮罩/toast/遮盖）之后不允许出现背景区节点
      def check_overlay_zorder(container, issues)
        children = container.children
        children.each_with_index do |c, idx|
          next unless c.name.to_s =~ OVERLAY_NAME
          later_bg = children[(idx + 1)..-1].to_a.find { |s| s.name.to_s =~ BG_ZONE_NAME }
          next unless later_bg
          add_issue(issues, "R5", "error", c, "浮层「#{c.name}」之后仍有背景节点「#{later_bg.name}」，浮层会被背景盖住")
        end
      end

      # R6：toast 必须位于父容器最后 2 个子节点内
      def check_toast_last(container, issues)
        children = container.children
        return if children.length < 3
        children.each_with_index do |c, idx|
          next unless c.name.to_s =~ /\Atoast/i
          next if idx >= children.length - 2
          add_issue(issues, "R6", "warn", c, "toast「#{c.name}」不在最上层（位置 #{idx + 1}/#{children.length}，应为最后 2 个）")
        end
      end

      # R9：显式 layoutMode=NONE 的结构化容器建议使用 auto layout。
      # 官方文档：Figma MCP Rule 12a — 有结构关系的子节点优先 createAutoLayout。
      # 重要边界：离线 metadata 可能没有 layoutMode。「未知」不能当作「NONE」，
      # 否则会把已经使用 Auto Layout 的节点误报为 warn（实战报告中的 R9 假阳性）。
      def check_auto_layout_suggestion(container, issues)
        return unless container.type == "frame"
        return unless container.layout_mode_known?
        return unless container.layout_mode == "NONE"
        children = container.children
        return if children.length < 3

        # 跳过浮层/弹窗模式容器（R4/R5/R6 已覆盖）
        return if container.name.to_s =~ MODAL_OVERLAY_EXEMPT

        # 子节点同类型才建议
        types = children.map(&:type).uniq
        return unless types.length == 1

        xs = children.map(&:x)
        ys = children.map(&:y)
        # 只接受真正的流式排列：主轴必须严格递增；仅仅 x 相同或 y 相同
        # 不能证明存在布局职责（也可能是重叠、绝对定位或乱序图层）。
        vertical = (xs.max - xs.min) <= 2 && ys.each_cons(2).all? { |a, b| b > a }
        horizontal = (ys.max - ys.min) <= 2 && xs.each_cons(2).all? { |a, b| b > a }
        return unless vertical || horizontal

        add_issue(issues, "R9", "warn", container,
          "容器「#{truncate(container.name)}」明确为 layoutMode=NONE，且有 #{children.length} 个同类型子节点沿主轴递增排列，" \
          "建议使用 auto layout（官方 MCP Rule 12a：布局容器优先 createAutoLayout）")
      end

      # R9b：frame 已有 auto layout 但 itemSpacing 为负（figma-bridge 实战坑位）
      # 负间距视觉上是重叠，会导致 lint 说"间距为 0 但子节点互相遮盖"这种矛盾描述
      def check_negative_auto_layout_gap(frame, issues)
        return unless frame.type == "frame"
        return unless frame.has_auto_layout?
        spacing = frame.item_spacing
        return if spacing.nil? || spacing >= 0
        add_issue(issues, "R9b", "warn", frame,
          "auto layout 容器「#{truncate(frame.name)}」itemSpacing=#{spacing}（负间距导致子节点重叠），" \
          "建议 ≥ 0")
      end

      # R9c：auto layout 直接子节点又包了一层不必要的 auto layout（UiChemy 叫 Leftover Frames）
      # 典型场景：外层是 VERTICAL auto layout body，里面某个直接子节点又套了个 HORIZONTAL auto layout
      # 如果内层只有一个子节点或内层容器尺寸就是子节点尺寸（无额外间距/padding），那层就是多余的
      def check_leftover_frames(frame, issues)
        return unless frame.type == "frame"
        return unless frame.has_auto_layout?
        # 只查直接子节点
        frame.children.each do |child|
          next unless child.type == "frame" && child.has_auto_layout?
          # 内层 auto layout 的典型冗余：
          # 1. 只有 1 个子节点（这层 frame 除了包东西没起作用）
          if child.children.length == 1
            add_issue(issues, "R9c", "info", child,
              "auto layout 子帧「#{truncate(child.name)}」只有 1 个子节点，" \
              "可考虑把其子节点直接 reparent 到外层（移除这层 wrapper）")
          end
        end
      end

      # R10：group 节点承载布局职责时建议改用 frame（v0.11.0 新增）
      # 官方文档：Group 无 layout/fills/effects/clip，Frame 支持全部
      # 启发式：group 有 2+ 子节点且名字暗示容器职责（含 card/container/list/wrapper 等）→ 建议改用 frame
      def check_group_vs_frame(node, issues)
        return unless node.type == "group"
        return if node.children.length < 2

        # 名字暗示布局容器职责的关键词
        container_keywords = /card|container|list|wrapper|panel|section|group|内容|卡片|列表|容器|面板/i
        return unless node.name.to_s =~ container_keywords

        add_issue(issues, "R10", "info", node,
          "group「#{truncate(node.name)}」承载容器职责但 group 不支持 layout/fills/effects，" \
          "建议改用 frame（官方：Frame vs Group vs Section 中 frame 支持 auto layout 和填充）")
      end

      def truncate(s, n = 30)
        s = s.to_s
        s.length > n ? s[0, n] + "…" : s
      end

      def format_markdown(report, title: "figma-lint 报告")
        issues = report[:issues]
        stats = report[:stats]
        ratio = stats[:nodes] > 0 ? (stats[:addressable] * 100.0 / stats[:nodes]).round(1) : 0
        lines = []
        lines << "# #{title}"
        lines << ""
        lines << "- 根节点：`#{report[:root].id}` #{report[:root].name}（#{report[:root].type}）"
        lines << "- 节点统计：共 #{stats[:nodes]} 个（帧 #{stats[:frames]} / 文本 #{stats[:texts]}），可寻址命名 #{stats[:addressable]} 个（#{ratio}%），默认名 #{stats[:default_names]} 个"
        if stats[:layout_mode_unknown].to_i.positive?
          lines << "- Auto Layout 元数据：#{stats[:layout_mode_unknown]} 个 frame 缺少 `layoutMode`；R9 不将其误判为 `NONE`，请结合线上结构审计"
        end
        lines << "- 模式：#{report[:strict] ? "strict（warn 升级为 error）" : "标准"}"
        counts = issues.group_by { |i| i.severity }
        lines << "- 问题汇总：error #{counts["error"].to_a.length} / warn #{counts["warn"].to_a.length} / info #{counts["info"].to_a.length}"
        lines << ""

        %w[error warn info].each do |sev|
          group = issues.select { |i| i.severity == sev }
          next if group.empty?
          lines << "## #{sev.upcase}（#{group.length}）"
          lines << ""
          group.group_by { |i| i.rule }.each do |rule, items|
            lines << "### #{rule} #{RULE_NAMES[rule]}（#{items.length}）"
            items.first(8).each do |i|
              lines << "- `#{i.node_id}` **#{truncate(i.node_name)}** — #{i.message}"
              lines << "  - 路径：#{truncate(i.path, 80)}"
            end
            lines << "- …其余 #{items.length - 8} 条省略" if items.length > 8
            lines << ""
          end
        end

        passed = RULE_NAMES.keys - issues.map { |i| i.rule }.uniq
        unless passed.empty?
          lines << "## 通过的检查"
          passed.each { |r| lines << "- #{r} #{RULE_NAMES[r]}" }
          lines << ""
        end
        lines << "---"
        lines << "说明：R4 只检查「背景…」子帧是否存在，是否为整帧 clone 需人工确认（metadata 无法区分 clone 与手绘）；规范全文见 docs/layer-organization.md。"
        lines.join("\n") + "\n"
      end
    end
  end
end
