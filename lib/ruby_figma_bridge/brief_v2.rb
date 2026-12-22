# lib/ruby_figma_bridge/brief_v2.rb
# Brief v2（Phase 7）：压缩输出，模型只按骨架实现，不再读整图自由发挥。
# 输出：布局骨架 + tokens 映射 + 组件映射 + 待实现清单 + 验收点
# 不含整图 base64。

require "json"

module RubyFigmaBridge
  module BriefV2
    # 从 metadata XML 构建布局骨架
    def self.build_layout_skeleton(xml)
      tree = LayerLint.parse_tree(xml)
      skeleton = node_to_skeleton(tree)
      skeleton
    end

    def self.node_to_skeleton(node, depth = 0)
      return nil if node.nil?

      skeleton = {
        name: node.name,
        type: node.type,
        depth: depth
      }

      # 几何信息（LayerLint::Node 使用 w/h 字段名）
      if node.respond_to?(:w) && node.w
        skeleton[:rect] = {
          x: node.x.to_f.round(1),
          y: node.y.to_f.round(1),
          width: node.w.to_f.round(1),
          height: node.h.to_f.round(1)
        }
      end

      # Auto-layout 信息（v0.11.0 增强：提取官方推荐的布局属性）
      # LayerLint::Node 的 XML 属性中可能包含 layoutMode等信息
      if node.respond_to?(:layout_mode) && node.layout_mode
        skeleton[:auto_layout] = {
          direction: node.layout_mode,
          gap: node.respond_to?(:item_spacing) ? node.item_spacing : nil,
          padding: node.respond_to?(:padding) ? node.padding : nil
        }
      end

      # 从 XML 属性中提取 auto-layout 信息（metadata XML 可能包含这些属性）
      # 格式如：layoutMode="VERTICAL" itemSpacing="16" paddingTop="24"
      if node.respond_to?(:raw_attributes) && node.raw_attributes
        attrs = node.raw_attributes
        al = {}
        al[:direction] = attrs["layoutMode"] if attrs["layoutMode"] && attrs["layoutMode"] != "NONE"
        al[:item_spacing] = attrs["itemSpacing"].to_f if attrs["itemSpacing"]
        al[:padding_top] = attrs["paddingTop"].to_f if attrs["paddingTop"]
        al[:padding_right] = attrs["paddingRight"].to_f if attrs["paddingRight"]
        al[:padding_bottom] = attrs["paddingBottom"].to_f if attrs["paddingBottom"]
        al[:padding_left] = attrs["paddingLeft"].to_f if attrs["paddingLeft"]
        al[:primary_sizing] = attrs["primaryAxisSizingMode"] if attrs["primaryAxisSizingMode"]
        al[:counter_sizing] = attrs["counterAxisSizingMode"] if attrs["counterAxisSizingMode"]
        al[:primary_align] = attrs["primaryAxisAlignItems"] if attrs["primaryAxisAlignItems"]
        al[:counter_align] = attrs["counterAxisAlignItems"] if attrs["counterAxisAlignItems"]
        skeleton[:auto_layout] = al unless al.empty?
      end

      # 子节点
      children = (node.children || []).map { |c| node_to_skeleton(c, depth + 1) }.compact
      skeleton[:children] = children unless children.empty?

      skeleton
    end

    # 从 design_context 提取 tokens 映射
    def self.extract_tokens(design_context)
      tokens = {
        colors: [],
        fonts: [],
        radii: [],
        shadows: []
      }

      return tokens unless design_context.is_a?(Hash)

      # 颜色变量
      if design_context["variables"] || design_context["variableDefs"]
        vars = design_context["variables"] || design_context["variableDefs"] || {}
        vars.each do |name, val|
          tokens[:colors] << { name: name, value: val } if val.is_a?(String) && val.start_with?("#")
        end
      end

      tokens
    end

    # 生成待实现清单
    def self.build_checklist(skeleton)
      items = []
      walk_skeleton(skeleton) do |node|
        items << {
          name: node[:name],
          type: node[:type],
          implemented: false,
          notes: ""
        }
      end
      items
    end

    def self.walk_skeleton(node, &block)
      return unless node
      yield node
      (node[:children] || []).each { |c| walk_skeleton(c, &block) }
    end

    # 生成完整 brief v2
    def self.generate(xml, design_context: nil)
      skeleton = build_layout_skeleton(xml)
      tokens = extract_tokens(design_context || {})
      checklist = build_checklist(skeleton)

      Status.done(
        code: "BRIEF_V2_OK",
        message: "Brief v2 生成成功",
        next_action: "按 layout_skeleton 实现，逐项勾选 checklist",
        evidence: [],
        brief_v2: {
          layout_skeleton: skeleton,
          tokens: tokens,
          checklist: checklist,
          acceptance_points: build_acceptance_points(skeleton)
        }
      )
    end

    def self.build_acceptance_points(skeleton)
      points = []
      walk_skeleton(skeleton) do |node|
        next unless node[:rect]
        points << "#{node[:name]}: 尺寸 #{node[:rect][:width]}x#{node[:rect][:height]}，位置 (#{node[:rect][:x]}, #{node[:rect][:y]})"
      end
      points
    end

    # 响应式 frame 命名约定（借鉴 FigmaToCode）：同一布局的多个断点版本命名为
    # "<基名> @ <宽度>"（如 "Catalog @ 360" / "Catalog @768px"）。
    # 从 LayerLint 解析树收集，≥2 个同基名才成组；最小宽度为 fallback（窄屏兜底）。
    RESPONSIVE_NAME_RE = /\A(.+?)\s*@\s*(\d+)\s*(?:px)?\s*\z/i

    def self.detect_responsive_variants(root_node)
      groups = {}
      walk_layer(root_node) do |n|
        m = n.name.to_s.match(RESPONSIVE_NAME_RE)
        next unless m
        (groups[m[1].strip] ||= []) << { name: n.name, id: n.id, width: m[2].to_i }
      end
      groups.select { |_base, vs| vs.size >= 2 }.map do |base, vs|
        sorted = vs.sort_by { |v| v[:width] }
        { base: base, fallback_width: sorted.first[:width], variants: sorted }
      end
    end

    def self.walk_layer(node, &blk)
      return unless node
      yield node
      (node.children || []).each { |c| walk_layer(c, &blk) }
    end
  end
end
