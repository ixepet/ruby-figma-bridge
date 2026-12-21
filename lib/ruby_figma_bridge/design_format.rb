# lib/ruby_figma_bridge/design_format.rb
# 设计数据省 token 输出（借鉴 Framelink --format=yaml|tree 与 @tmegit 的 CSS 对齐属性名）：
#   - 输入：Figma REST API 的节点树（document / nodes / 单节点均可）
#   - 属性名映射为 CSS 习惯（layoutMode→flexDirection、itemSpacing→gap、cornerRadius→borderRadius…），
#     贴合 LLM 训练分布；Figma 专有元数据（scrollBehavior、constraints 细节等）默认剥离
#   - globalVars 去重：重复出现的样式对象（fills/text style 等）抽到全局表，节点里只留引用
#   - 三种输出：json（默认结构）、yaml（同结构 YAML）、tree（位置编码行 + globalVars 块，最省）
# 纯 stdlib（psych 随 Ruby 提供），不发网络。

require "json"
require "yaml"

module RubyFigmaBridge
  module DesignFormat
    class Error < StandardError; end

    # Figma REST 属性 → CSS 习惯名（值域转换见 convert_value）
    KEY_MAP = {
      "layoutMode" => "flexDirection",
      "itemSpacing" => "gap",
      "counterAxisSpacing" => "rowGap",
      "paddingLeft" => "paddingLeft",
      "paddingRight" => "paddingRight",
      "paddingTop" => "paddingTop",
      "paddingBottom" => "paddingBottom",
      "primaryAxisAlignItems" => "justifyContent",
      "counterAxisAlignItems" => "alignItems",
      "layoutSizingHorizontal" => "widthSizing",
      "layoutSizingVertical" => "heightSizing",
      "cornerRadius" => "borderRadius",
      "rectangleCornerRadii" => "borderRadius",
      "strokeWeight" => "borderWidth",
      "opacity" => "opacity",
      "characters" => "text",
      "style" => "font",
      "absoluteBoundingBox" => "box"
    }.freeze

    # 枚举值 → CSS 值
    VALUE_MAP = {
      "layoutMode" => { "HORIZONTAL" => "row", "VERTICAL" => "column", "NONE" => nil },
      "primaryAxisAlignItems" => { "MIN" => "flex-start", "CENTER" => "center", "MAX" => "flex-end", "SPACE_BETWEEN" => "space-between" },
      "counterAxisAlignItems" => { "MIN" => "flex-start", "CENTER" => "center", "MAX" => "flex-end", "BASELINE" => "baseline" },
      "layoutSizingHorizontal" => { "FIXED" => "fixed", "HUG" => "hug", "FILL" => "fill" },
      "layoutSizingVertical" => { "FIXED" => "fixed", "HUG" => "hug", "FILL" => "fill" }
    }.freeze

    # 保留的节点属性（其余 Figma 元数据剥离以省 token）
    KEEP_KEYS = %w[
      layoutMode itemSpacing counterAxisSpacing primaryAxisAlignItems counterAxisAlignItems
      layoutSizingHorizontal layoutSizingVertical paddingLeft paddingRight paddingTop paddingBottom
      cornerRadius rectangleCornerRadii strokeWeight opacity effects
      fills strokes characters style fontSize fontFamily fontWeight lineHeightText
      absoluteBoundingBox visible type name id
    ].freeze

    # tree 行内进一步压缩的短键（位置编码：id name type 之后跟 k=v）
    TREE_SHORT = {
      "flexDirection" => "dir", "gap" => "gap", "justifyContent" => "jc", "alignItems" => "ai",
      "borderRadius" => "r", "borderWidth" => "bw", "text" => "text", "font" => "font",
      "box" => "box", "fills" => "fill", "strokes" => "stroke", "opacity" => "op"
    }.freeze

    module_function

    # 入口：tree 为 REST 响应 Hash（含 document / nodes / 或直接节点）；format: json|yaml|tree
    def convert(tree, format: "yaml")
      root = normalize_input(tree)
      dedup = {}
      body = walk(root, dedup, compact: format == "tree")
      case format.to_s
      when "json" then JSON.pretty_generate(flatten_result(body, dedup))
      when "yaml" then to_yaml(flatten_result(body, dedup))
      when "tree" then render_tree(body, dedup)
      else raise Error, "未知 format: #{format.inspect}（可选 json / yaml / tree）"
      end
    end

    def normalize_input(tree)
      raise Error, "输入必须是 Hash" unless tree.is_a?(Hash)
      if tree["nodes"].is_a?(Hash) # GET /v1/files/:key/nodes 响应
        subs = tree["nodes"].values.map { |v| v["document"] || v }
        return subs.size == 1 ? subs.first : { "type" => "ROOT", "name" => "selection", "children" => subs.compact }
      end
      tree["document"] || tree
    end

    # 递归简化单节点。style 对象进 globalVars 去重（键 = 内容哈希摘要）。
    def walk(node, dedup, compact:)
      return nil unless node.is_a?(Hash)
      out = {}
      out["id"] = node["id"] if node["id"]
      out["name"] = node["name"] if node["name"]
      out["type"] = node["type"] if node["type"]
      KEEP_KEYS.each do |k|
        next if %w[id name type].include?(k)
        v = node[k]
        next if v.nil? || v == false
        mapped = KEY_MAP[k] || k
        cv = convert_value(k, v)
        next if cv.nil?
        cv = intern(cv, dedup) if interned?(k, cv)
        out[mapped] = cv
      end
      kids = Array(node["children"]).map { |c| walk(c, dedup, compact: compact) }.compact
      out["children"] = kids unless kids.empty?
      out
    end

    def convert_value(key, v)
      if key == "absoluteBoundingBox" && v.is_a?(Hash)
        # 只留整数尺寸/坐标，省小数位 token
        { "x" => v["x"]&.round, "y" => v["y"]&.round, "w" => v["width"]&.round, "h" => v["height"]&.round }
      elsif key == "rectangleCornerRadii" && v.is_a?(Array) && v.uniq.size == 1
        v.first.round(2) # 四角一致退化为标量
      elsif VALUE_MAP.key?(key)
        VALUE_MAP[key][v]
      else
        v
      end
    end

    # fills/strokes/effects/font 这类结构重复率极高 → 进 globalVars
    def interned?(key, v)
      %w[fills strokes effects style].include?(key) && (v.is_a?(Array) || v.is_a?(Hash))
    end

    def intern(v, dedup)
      sig = JSON.generate(v)
      key = dedup[sig] ||= "g#{dedup.size + 1}"
      { "$ref" => key }
    end

    def flatten_result(body, dedup)
      globals = dedup.invert.transform_values { |sig| JSON.parse(sig) }
      globals.empty? ? body : { "globalVars" => globals, "tree" => body }
    end

    def to_yaml(obj)
      obj.to_yaml(line_width: -1).sub(/\A---\n/, "")
    end

    # tree 格式：每节点一行 "缩进 id|name|type k=v k=v"，样式走 g 引用
    def render_tree(body, dedup)
      lines = []
      dedup.invert.each do |key, sig|
        lines << "#{key} = #{compact_json(JSON.parse(sig))}"
      end
      lines << "" unless lines.empty?
      render_node(body, 0, lines)
      lines.join("\n") + "\n"
    end

    def render_node(node, depth, lines)
      return unless node
      pad = "  " * depth
      head = [node["id"], node["name"], node["type"]].compact.join("|")
      attrs = node.reject { |k, _| %w[id name type children].include?(k) }
                  .map { |k, v| "#{TREE_SHORT[k] || k}=#{attr_str(v)}" }
      lines << ([pad + head] + attrs).join(" ")
      Array(node["children"]).each { |c| render_node(c, depth + 1, lines) }
    end

    def attr_str(v)
      case v
      when Hash then v["$ref"] || compact_json(v)
      when Array then compact_json(v)
      else v.to_s
      end
    end

    def compact_json(v)
      JSON.generate(v).gsub(/\s/, "")
    end
  end
end
