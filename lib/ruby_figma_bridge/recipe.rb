# lib/ruby_figma_bridge/recipe.rb
# Recipe 编译器（Phase 9 + 第三篇 + 附篇）：
# 模型只填声明式 recipe（JSON/TOML），编译器负责：
#   - Schema 校验（schemas/recipe-v1.json）
#   - 语义校验（target 存在、颜色合法、不越权）
#   - 编译为 JS_KIT 可执行的 JS 代码
#   - dry_run 预览（不写 Figma）
#
# 支持的 op：
#   set_text    — 修改文本内容
#   set_fill    — 修改填充颜色
#   move        — 移动节点
#   resize      — 调整尺寸
#   cover_text  — 组件实例内文字遮盖+叠字
#   clear_text  — 清空文本（唯一清空通道）
#   clear_fill  — 清空填充（唯一清空通道）
#
# 四层校验管道（§22）：
#   shape（JSON Schema）→ semantic（语义）→ compile（JS_KIT）→ dry_run（pixel diff）

require "json"

module RubyFigmaBridge
  module Recipe
    SUPPORTED_OPS = %w[set_text set_fill move resize cover_text clear_text clear_fill set_auto_layout set_padding set_item_spacing remove_node flag_manual convert_to_auto_layout wrap_in_frame reparent reorder_children set_sizing].freeze
    SUPPORTED_EXTENSIONS = %w[.json .toml].freeze

    # --- 输入加载（按扩展名分发，不做内容嗅探）---

    def self.load_file(path)
      ext = File.extname(path).downcase
      unless SUPPORTED_EXTENSIONS.include?(ext)
        raise McpError, "不支持的 recipe 格式: #{ext}（支持: #{SUPPORTED_EXTENSIONS.join(', ')}）"
      end

      case ext
      when ".json"
        JSON.parse(File.read(path))
      when ".toml"
        load_toml(path)
      end
    end

    def self.load_toml(path)
      begin
        require "toml-rb"
      rescue LoadError
        raise McpError, "解析 TOML recipe 需要 toml-rb：gem install --user-install toml-rb"
      end
      data = TomlRB.load_file(path)
      deep_stringify(data)
    end

    # toml-rb 解析后的 key 可能是符号，需要深层转字符串以匹配 JSON Schema
    def self.deep_stringify(obj)
      case obj
      when Hash
        obj.each_with_object({}) { |(k, v), h| h[k.to_s] = deep_stringify(v) }
      when Array
        obj.map { |v| deep_stringify(v) }
      else
        obj
      end
    end

    # --- Schema 校验（shape 层）---

    def self.validate_schema(data)
      errors = []

      # schema_version 检查
      unless data.is_a?(Hash)
        errors << { field: "", rule: "type", message: "recipe 必须是对象" }
        return errors
      end

      sv = data["schema_version"]
      if sv.nil?
        errors << { field: "/schema_version", rule: "required", message: "缺少 schema_version" }
      elsif sv.to_s != "1"
        errors << { field: "/schema_version", rule: "const", message: "不支持的 schema_version: #{sv}（期望: 1）" }
      end

      # ops 检查
      ops = data["ops"]
      if ops.nil?
        errors << { field: "/ops", rule: "required", message: "缺少 ops 数组" }
        return errors
      end

      unless ops.is_a?(Array)
        errors << { field: "/ops", rule: "type", message: "ops 必须是数组" }
        return errors
      end

      # 逐个 op 校验（按 op 分发，错误定位到具体字段）
      ops.each_with_index do |op, i|
        op_errors = validate_op(op, i)
        errors.concat(op_errors)
      end

      # 未知顶层字段
      known_keys = %w[schema_version ops]
      data.keys.each do |k|
        next if known_keys.include?(k)
        errors << { field: "/#{k}", rule: "additionalProperties", message: "未知字段: #{k}" }
      end

      errors
    end

    def self.validate_op(op, index)
      errors = []
      prefix = "/ops/#{index}"

      unless op.is_a?(Hash)
        errors << { field: prefix, rule: "type", message: "op 必须是对象" }
        return errors
      end

      op_name = op["op"]
      if op_name.nil?
        errors << { field: "#{prefix}/op", rule: "required", message: "缺少 op 字段" }
        return errors
      end

      unless SUPPORTED_OPS.include?(op_name)
        errors << { field: "#{prefix}/op", rule: "enum", message: "不支持的 op: #{op_name}（支持: #{SUPPORTED_OPS.join(', ')})" }
        return errors
      end

      # 按 op类型校验字段
      case op_name
      when "set_text"
        validate_required(op, "target", prefix, errors)
        validate_required(op, "value", prefix, errors)
        check_unknown_fields(op, %w[op target value], prefix, errors)
      when "set_fill"
        validate_required(op, "target", prefix, errors)
        validate_required(op, "hex", prefix, errors)
        validate_hex(op["hex"], "#{prefix}/hex", errors) if op["hex"]
        check_unknown_fields(op, %w[op target hex], prefix, errors)
      when "move"
        validate_required(op, "target", prefix, errors)
        validate_required(op, "dx", prefix, errors)
        validate_required(op, "dy", prefix, errors)
        check_unknown_fields(op, %w[op target dx dy], prefix, errors)
      when "resize"
        validate_required(op, "target", prefix, errors)
        validate_required(op, "width", prefix, errors)
        validate_required(op, "height", prefix, errors)
        check_unknown_fields(op, %w[op target width height], prefix, errors)
      when "cover_text"
        validate_required(op, "target", prefix, errors)
        validate_required(op, "value", prefix, errors)
        validate_required(op, "bg", prefix, errors)
        validate_hex(op["bg"], "#{prefix}/bg", errors) if op["bg"]
        check_unknown_fields(op, %w[op target value bg], prefix, errors)
      when "clear_text"
        validate_required(op, "target", prefix, errors)
        check_unknown_fields(op, %w[op target], prefix, errors)
      when "clear_fill"
        validate_required(op, "target", prefix, errors)
        check_unknown_fields(op, %w[op target], prefix, errors)
      when "set_auto_layout"
        validate_required(op, "target", prefix, errors)
        validate_required(op, "direction", prefix, errors)
        unless %w[HORIZONTAL VERTICAL].include?(op["direction"])
          errors << { field: "#{prefix}/direction", rule: "enum", message: "direction 必须是 HORIZONTAL 或 VERTICAL" }
        end
        if op["primary_align"] && !%w[MIN CENTER MAX SPACE_BETWEEN].include?(op["primary_align"])
          errors << { field: "#{prefix}/primary_align", rule: "enum", message: "primary_align 必须是 MIN/CENTER/MAX/SPACE_BETWEEN" }
        end
        if op["counter_align"] && !%w[MIN CENTER MAX BASELINE].include?(op["counter_align"])
          errors << { field: "#{prefix}/counter_align", rule: "enum", message: "counter_align 必须是 MIN/CENTER/MAX/BASELINE" }
        end
        check_unknown_fields(op, %w[op target direction item_spacing padding primary_sizing counter_sizing primary_align counter_align], prefix, errors)
      when "set_padding"
        validate_required(op, "target", prefix, errors)
        check_unknown_fields(op, %w[op target top right bottom left], prefix, errors)
      when "set_item_spacing"
        validate_required(op, "target", prefix, errors)
        validate_required(op, "spacing", prefix, errors)
        check_unknown_fields(op, %w[op target spacing], prefix, errors)
      when "remove_node"
        validate_required(op, "target", prefix, errors)
        check_unknown_fields(op, %w[op target reason], prefix, errors)
      when "flag_manual"
        # 像素 diff 只能证明"设计有渲染无"，造什么节点无法从差异推断（v0.15.1 设计决策）：
        # 校验通过、dry_run 可见，但编译 JS 时跳过，next_action 引导走 figma-write 人工通道
        validate_required(op, "target", prefix, errors)
        validate_required(op, "reason", prefix, errors)
        check_unknown_fields(op, %w[op target reason bbox], prefix, errors)
      when "convert_to_auto_layout"
        validate_required(op, "target", prefix, errors)
        if op["direction"] && !%w[HORIZONTAL VERTICAL].include?(op["direction"])
          errors << { field: "#{prefix}/direction", rule: "enum", message: "direction 必须是 HORIZONTAL 或 VERTICAL" }
        end
        if op["primary_align"] && !%w[MIN CENTER MAX SPACE_BETWEEN].include?(op["primary_align"])
          errors << { field: "#{prefix}/primary_align", rule: "enum", message: "primary_align 必须是 MIN/CENTER/MAX/SPACE_BETWEEN" }
        end
        if op["counter_align"] && !%w[MIN CENTER MAX BASELINE].include?(op["counter_align"])
          errors << { field: "#{prefix}/counter_align", rule: "enum", message: "counter_align 必须是 MIN/CENTER/MAX/BASELINE" }
        end
        check_unknown_fields(op, %w[op target direction item_spacing padding primary_sizing counter_sizing primary_align counter_align], prefix, errors)
      when "wrap_in_frame"
        validate_required(op, "targets", prefix, errors)
        unless op["targets"].is_a?(Array) && op["targets"].length >= 2
          errors << { field: "#{prefix}/targets", rule: "type", message: "targets 必须是 2+ 个节点路径的数组" }
        end
        if op["layout_mode"] && !%w[HORIZONTAL VERTICAL].include?(op["layout_mode"])
          errors << { field: "#{prefix}/layout_mode", rule: "enum", message: "layout_mode 必须是 HORIZONTAL 或 VERTICAL" }
        end
        check_unknown_fields(op, %w[op targets name layout_mode], prefix, errors)
      when "reparent"
        validate_required(op, "target", prefix, errors)
        validate_required(op, "new_parent", prefix, errors)
        if op["position"] && !%w[first last].include?(op["position"])
          errors << { field: "#{prefix}/position", rule: "enum", message: "position 必须是 first 或 last" }
        end
        check_unknown_fields(op, %w[op target new_parent position], prefix, errors)
      when "reorder_children"
        validate_required(op, "target", prefix, errors)
        validate_required(op, "axis", prefix, errors)
        unless %w[x y center_x center_y].include?(op["axis"])
          errors << { field: "#{prefix}/axis", rule: "enum", message: "axis 必须是 x / y / center_x / center_y" }
        end
        check_unknown_fields(op, %w[op target axis], prefix, errors)
      when "set_sizing"
        validate_required(op, "target", prefix, errors)
        if op["horizontal"] && !%w[AUTO FIXED].include?(op["horizontal"])
          errors << { field: "#{prefix}/horizontal", rule: "enum", message: "horizontal 必须是 AUTO 或 FIXED" }
        end
        if op["vertical"] && !%w[AUTO FIXED].include?(op["vertical"])
          errors << { field: "#{prefix}/vertical", rule: "enum", message: "vertical 必须是 AUTO 或 FIXED" }
        end
        check_unknown_fields(op, %w[op target horizontal vertical], prefix, errors)
      end

      errors
    end

    def self.validate_required(op, field, prefix, errors)
      return if op.key?(field)
      errors << { field: "#{prefix}/#{field}", rule: "required", message: "缺少必填字段: #{field}" }
    end

    def self.validate_hex(value, field, errors)
      return if value.nil?
      unless value.to_s.match?(/\A#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})\z/)
        errors << { field: field, rule: "pattern", message: "非法颜色值: #{value}（期望 #RGB 或 #RRGGBB）" }
      end
    end

    def self.check_unknown_fields(op, allowed, prefix, errors)
      op.keys.each do |k|
        next if allowed.include?(k)
        errors << { field: "#{prefix}/#{k}", rule: "additionalProperties", message: "未知字段: #{k}" }
      end
    end

    # --- 编译为 JS（compile 层）---

    def self.compile(data)
      ops = reorder_ops_for_safety(data["ops"] || [])
      js_lines = []
      js_lines << "// Auto-generated by figma-bridge recipe compiler"
      js_lines << "// schema_version: #{data['schema_version']}"
      js_lines << "// safety: resize 已提前到 sizing modes 之前（Figma resize 会重置 sizing 为 FIXED）" if ops != (data["ops"] || [])
      js_lines << ""

      ops.each_with_index do |op, i|
        js_lines << "// op[#{i}]: #{op['op']} → #{op['target']}"
        js_lines.concat(compile_op(op, i))
        js_lines << ""
      end

      js_lines.join("\n")
    end

    # 跨 op 重排：同一 target 如果既有 resize 又有 set_auto_layout，把 resize 移到 set_auto_layout 之前
    # Figma API 行为：node.resize() 会把 sizing modes 重置为 FIXED
    # 所以先设 sizing 再 resize 会丢 sizing 设置——必须 resize 在前
    def self.reorder_ops_for_safety(ops)
      # 构建 target → { resize_idx, set_auto_layout_idx } 映射
      target_map = {}
      ops.each_with_index do |op, i|
        t = op["target"]
        next unless t
        target_map[t] ||= {}
        target_map[t][op["op"]] = i
      end

      # 找到需要交换的对：resize 排在 set_auto_layout 之后
      swap_pairs = []
      target_map.each do |_t, indices|
        if indices["resize"] && indices["set_auto_layout"] && indices["resize"] > indices["set_auto_layout"]
          swap_pairs << [indices["resize"], indices["set_auto_layout"]]
        end
      end

      return ops if swap_pairs.empty?

      # 对每对，把 resize op 移到 set_auto_layout 的前面一个位置
      new_ops = ops.dup
      swap_pairs.sort.each do |resize_idx, sal_idx|
        resize_op = new_ops.delete_at(resize_idx)
        new_ops.insert(sal_idx, resize_op)
      end

      new_ops
    end

    def self.compile_op(op, index)
      lines = []
      target = op["target"]
      op_name = op["op"]

      # flag_manual 不产生 JS：target 可能还是 TODO 占位，解析它没有意义；
      # 以注释形式保留在编译产物里，供人工/模型转成 figma-write 代码
      if op_name == "flag_manual"
        return ["// NOTE(op[#{index}]): 需人工处理 — #{op['reason']}（target: #{target}）",
                "// 像素差异无法推断应创建的节点内容，请改用 figma-bridge write --code/--code_file 实现"]
      end

      # wrap_in_frame 不需要单个 target——它用 targets[] 数组在自己分支里查节点
      has_target = op_name != "wrap_in_frame"

      # target 解析：限定在当前 page，防止越权
      # 注意：MCP 上下文中 figma.notify 不存在，用 console.warn + throw 替代
      if has_target
        lines << "const target_#{index} = findNodeByPath(#{target.inspect});"
        lines << "if (!target_#{index}) { console.warn('Target not found: #{target}'); throw new Error('Target not found: #{target}'); }"
      end

      case op_name
      when "set_text"
        lines << "await setTextContent(target_#{index}, #{op['value'].inspect});"
      when "set_fill"
        lines << "await setFillColor(target_#{index}, #{op['hex'].inspect});"
      when "move"
        lines << "target_#{index}.x += #{op['dx'].to_f};"
        lines << "target_#{index}.y += #{op['dy'].to_f};"
      when "resize"
        lines << "target_#{index}.resize(#{op['width'].to_f}, #{op['height'].to_f});"
      when "cover_text"
        lines << "await coverText(target_#{index}, #{op['value'].inspect}, #{op['bg'].inspect});"
      when "clear_text"
        lines << "await setTextContent(target_#{index}, '');"
      when "clear_fill"
        lines << "target_#{index}.fills = [];"
      when "set_auto_layout"
        lines << "// 官方顺序：layoutMode → itemSpacing → padding → sizing modes → align"
        lines << "// resize() 会重置 sizing modes 为 FIXED，跨 op 重排见 compile_resize_before_sizing"
        lines << "target_#{index}.layoutMode = #{op['direction'].inspect};"
        lines << "target_#{index}.itemSpacing = #{op['item_spacing'].to_f};" if op["item_spacing"]
        if op["padding"]
          pad = op["padding"]
          lines << "target_#{index}.paddingTop = #{pad['top'] || pad[:top] || 0};"
          lines << "target_#{index}.paddingRight = #{pad['right'] || pad[:right] || 0};"
          lines << "target_#{index}.paddingBottom = #{pad['bottom'] || pad[:bottom] || 0};"
          lines << "target_#{index}.paddingLeft = #{pad['left'] || pad[:left] || 0};"
        end
        lines << "target_#{index}.primaryAxisSizingMode = #{op['primary_sizing'].inspect};" if op["primary_sizing"]
        lines << "target_#{index}.counterAxisSizingMode = #{op['counter_sizing'].inspect};" if op["counter_sizing"]
        lines << "target_#{index}.primaryAxisAlignItems = #{op['primary_align'].inspect};" if op["primary_align"]
        lines << "target_#{index}.counterAxisAlignItems = #{op['counter_align'].inspect};" if op["counter_align"]
      when "set_padding"
        lines << "target_#{index}.paddingTop = #{op['top'].to_f};" if op["top"]
        lines << "target_#{index}.paddingRight = #{op['right'].to_f};" if op["right"]
        lines << "target_#{index}.paddingBottom = #{op['bottom'].to_f};" if op["bottom"]
        lines << "target_#{index}.paddingLeft = #{op['left'].to_f};" if op["left"]
      when "set_item_spacing"
        lines << "target_#{index}.itemSpacing = #{op['spacing'].to_f};"
      when "remove_node"
        # 实战坑位（heuristics/figma_pitfalls.md）：page.remove() 禁止——删除前挡掉 PAGE 类型
        lines << "if (target_#{index}.type === 'PAGE') { console.warn('Refusing to remove PAGE: #{target}'); throw new Error('Refusing to remove a PAGE node'); }"
        lines << "target_#{index}.remove();"
      when "convert_to_auto_layout"
        lines << "// 一键 convert：推断 direction/itemSpacing + 排序子节点 + 设 sizing（js_kit 内建 resize→sizing 顺序保护）"
        opts = {
          direction: op["direction"],
          itemSpacing: op["item_spacing"],
          padding: op["padding"],
          primarySizing: op["primary_sizing"],
          counterSizing: op["counter_sizing"],
          primaryAlign: op["primary_align"],
          counterAlign: op["counter_align"]
        }.compact
        lines << "FB.convertFrameToAutoLayout(target_#{index}, #{opts.to_json});"
      when "wrap_in_frame"
        lines << "// wrap_in_frame: 把 targets[] 包进新 frame，自动转绝对坐标为相对"
        # 需要额外查每个 target 节点
        op["targets"].each_with_index do |t, ti|
          lines << "const wrap_target_#{ti} = findNodeByPath(#{t.inspect});"
          lines << "if (!wrap_target_#{ti}) { console.warn('wrap_in_frame target not found: #{t}'); throw new Error('Target not found: #{t}'); }"
        end
        name = op["name"] ? op["name"].inspect : "null"
        layout = op["layout_mode"] ? op["layout_mode"].inspect : "null"
        target_ids = op["targets"].each_with_index.map { |_, ti| "wrap_target_#{ti}" }.join(", ")
        lines << "const new_frame_#{index} = FB.wrapInFrame([#{target_ids}], #{name}, #{layout});"
      when "reparent"
        lines << "const new_parent_#{index} = findNodeByPath(#{op['new_parent'].inspect});"
        lines << "if (!new_parent_#{index}) { console.warn('reparent new_parent not found: #{op['new_parent']}'); throw new Error('New parent not found'); }"
        position = op["position"] ? op["position"].inspect : "null"
        lines << "FB.reparent(target_#{index}, new_parent_#{index}, #{position});"
      when "reorder_children"
        axis_map = { "x" => "x", "y" => "y", "center_x" => "center_x", "center_y" => "center_y" }
        lines << "FB.sortChildrenByPosition(target_#{index}, #{axis_map[op['axis']].inspect});"
      when "set_sizing"
        lines << "// set_sizing: 设子节点的 layoutSizing（要求父节点是 auto layout）"
        lines << "// AUTO=HUG, FIXED=FIXED（Figma API 枚举值）"
        if op["horizontal"]
          lines << "target_#{index}.layoutSizingHorizontal = #{op['horizontal'].inspect};"
        end
        if op["vertical"]
          lines << "target_#{index}.layoutSizingVertical = #{op['vertical'].inspect};"
        end
      end

      lines
    end

    # --- dry_run 预览 ---

    def self.dry_run(data)
      ops = data["ops"] || []
      preview = ops.each_with_index.map do |op, i|
        {
          index: i,
          op: op["op"],
          target: op["target"],
          detail: op.reject { |k, _| %w[op target].include?(k) }
        }
      end

      manual = ops.count { |o| o["op"] == "flag_manual" }
      Status.done(
        code: "RECIPE_DRY_RUN_OK",
        message: "Recipe 编译成功，共 #{ops.length} 个操作（dry_run，未写入 Figma）" \
                 "#{manual.positive? ? "；其中 #{manual} 个 flag_manual 不产生 JS，需人工通道处理" : ""}",
        next_action: manual.positive? ? "先处理 flag_manual（figma-write 代码通道），再 review 预览并 --apply" : "review the preview, then run with --apply to write",
        evidence: [],
        ops_preview: preview,
        manual_flags: manual,
        compiled_js_lines: compile(data).lines.count
      )
    end
  end
end
