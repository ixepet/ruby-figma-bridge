# figma_pitfalls.md — Machine-readable version of the JS_KIT iron rules
# Phase 11: these are Figma Plugin API pitfalls distilled from real-world practice.

pitfalls:
  - id: "font_loading"
    title: "Fonts must be loaded before use"
    description: "New text nodes must await figma.loadFontAsync() first, otherwise the change fails silently"
    severity: "high"
    detection: "Text does not render as expected"

  - id: "relative_coordinates"
    title: "Child coordinates are relative to the parent"
    description: "For a child under a parent frame not at the origin, x/y are relative to the parent's top-left corner"
    severity: "high"
    detection: "Elements offset from the expected position"

  - id: "component_instance_text"
    title: "Text inside component instances cannot be edited directly"
    description: "Children of a component instance cannot be removed/appended; cover with a same-color rect and overlay new text instead"
    severity: "high"
    detection: "Error thrown when modifying text in a component instance"
    workaround: "cover_text op"

  - id: "variable_binding"
    title: "Variable binding format is strict"
    description: "paint.boundVariables = { color: { type: 'VARIABLE_ALIAS', id } }"
    severity: "medium"
    detection: "Variable binding has no effect"

  - id: "effects_blend_mode"
    title: "Effects must carry blendMode"
    description: "Shadow/blur effects must include blendMode: 'NORMAL', otherwise the whole call throws"
    severity: "high"
    detection: "Adding a shadow fails silently"

  - id: "silent_catch"
    title: "try/catch must not be silent"
    description: "catch blocks must call console.warn or figma.notify; empty catch is not allowed"
    severity: "medium"
    detection: "Feature broken but no error reported"

  - id: "page_switch"
    title: "Page switching must be awaited"
    description: "figma.setCurrentPageAsync(page) must be awaited"
    severity: "high"
    detection: "Operations applied to the wrong page"

  - id: "clips_content"
    title: "Section frames used as pure grouping containers must set clipsContent=false"
    description: "Otherwise child-node shadows get clipped"
    severity: "medium"
    detection: "Shadows render incompletely"

  - id: "fill_binding_scope"
    title: "bindPaint only supports fills[0] SOLID"
    description: "Binding on multiple fills or on strokes is not supported"
    severity: "low"
    detection: "Binding fails with gradients or multiple fills"

  # === v0.11.0 additions: from the official Figma figma-use gotchas/plugin-api-patterns ===

  - id: "resize_before_sizing_modes"
    title: "Call resize() before setting sizing modes"
    description: "resize() silently resets primaryAxisSizingMode/counterAxisSizingMode to FIXED. Call resize() first, then set AUTO/HUG modes, otherwise the settings get overwritten"
    severity: "high"
    detection: "HUG is set but the frame size stays fixed"
    source: "figma mcp-server-guide plugin-api-patterns.md"

  - id: "create_at_origin_stacking"
    title: "create*() places nodes at (0,0) by default"
    description: "Every figma.create*() call puts the node at (0,0). Appending several nodes directly to the page stacks them all at the origin"
    severity: "medium"
    detection: "Multiple created nodes overlap each other"
    source: "figma mcp-server-guide plugin-api-patterns.md"

  - id: "page_switch_once_per_call"
    title: "Switch pages at most once per use_figma call"
    description: "Never loop page switches inside a single script. Each page switch reloads the file: inefficient and may cause race conditions. Split multi-page tasks into multiple calls"
    severity: "high"
    detection: "Script runs slowly or results are inconsistent"
    source: "figma mcp-server-guide gotchas.md"

  - id: "fill_hug_requires_auto_layout_parent"
    title: "FILL/HUG requires an auto-layout parent"
    description: "A child's layoutSizingHorizontal/Vertical = FILL/HUG only works when the parent is an auto-layout frame. Setting it under a plain frame has no effect"
    severity: "high"
    detection: "FILL is set but the child does not stretch"
    source: "figma mcp-server-guide plugin-api-patterns.md"

  - id: "append_before_sizing"
    title: "appendChild before setting FILL/HUG"
    description: "Append the node to the auto-layout parent with appendChild first, then set layoutSizing. Setting FILL/HUG on a node without a parent throws an error"
    severity: "high"
    detection: "Error thrown when setting sizing"
    source: "figma mcp-server-guide SKILL.md"

  - id: "notify_not_in_mcp"
    title: "figma.notify does not exist in the MCP context"
    description: "figma.notify() is unavailable in the MCP server environment. Use console.warn or throw Error instead"
    severity: "medium"
    detection: "Calling figma.notify throws an error"
    source: "figma mcp-server-guide gotchas.md"

  - id: "node_type_check"
    title: "Check node type before accessing properties"
    description: "Accessing a property a node type does not support throws a TypeError (e.g. TEXT nodes have no .children). Check node.type before operating"
    severity: "medium"
    detection: "TypeError: node.X: no such property"
    source: "figma mcp-server-guide gotchas.md"

  - id: "return_node_ids"
    title: "Must return the affected node IDs"
    description: "There is no state persistence between use_figma calls. Scripts must end by returning createdNodeIds/mutatedNodeIds for later calls to reference"
    severity: "medium"
    detection: "Nodes created in the previous call cannot be found in the next one"
    source: "figma mcp-server-guide plugin-api-patterns.md"

  - id: "layout_positioning_absolute"
    title: "Absolute positioning inside auto-layout requires layoutPositioning"
    description: "Children of an auto-layout frame participate in the layout flow by default and cannot have x/y set directly. Set layoutPositioning = 'ABSOLUTE' first to position freely"
    severity: "medium"
    detection: "Setting x/y inside an auto-layout frame has no effect"
    source: "Figma Plugin API layoutPositioning docs"

  - id: "stretch_requires_fixed_axis"
    title: "STRETCH requires the corresponding axis to be FIXED"
    description: "When setting layoutAlign = 'STRETCH', the parent frame's sizing mode on the corresponding axis must be FIXED; it cannot be HUG at the same time"
    severity: "medium"
    detection: "STRETCH has no effect or the parent frame behaves oddly"
    source: "Figma Plugin API layoutAlign docs"

---

# 中文版
# figma_pitfalls.md — JS_KIT 铁律的机器可读版本
# Phase 11: 这些是从实战中蒸馏出的 Figma Plugin API 坑位。

pitfalls:
  - id: "font_loading"
    title: "字体必须先加载"
    description: "新文字节点必须先 await figma.loadFontAsync()，否则静默失败"
    severity: "high"
    detection: "文字没有按预期显示"

  - id: "relative_coordinates"
    title: "子节点坐标是相对父节点的"
    description: "挂在非原点父 frame 下的子节点，x/y 是相对父节点左上角的"
    severity: "high"
    detection: "元素位置偏移"

  - id: "component_instance_text"
    title: "组件实例内文字不可直接修改"
    description: "组件实例的子节点不能 remove/appendChild，需要用同色遮盖+叠字"
    severity: "high"
    detection: "修改组件实例文字时抛错"
    workaround: "cover_text op"

  - id: "variable_binding"
    title: "变量绑定格式严格"
    description: "paint.boundVariables = { color: { type: 'VARIABLE_ALIAS', id } }"
    severity: "medium"
    detection: "变量绑定不生效"

  - id: "effects_blend_mode"
    title: "effects 必须带 blendMode"
    description: "shadow/blur 等 effect 必须带 blendMode: 'NORMAL'，否则整段抛错"
    severity: "high"
    detection: "添加阴影时静默失败"

  - id: "silent_catch"
    title: "try/catch 不能静默"
    description: "catch 内必须 console.warn 或 figma.notify，不能空 catch"
    severity: "medium"
    detection: "功能不工作但无报错"

  - id: "page_switch"
    title: "切页必须 await"
    description: "figma.setCurrentPageAsync(page) 必须 await"
    severity: "high"
    detection: "操作了错误的页面"

  - id: "clips_content"
    title: "分区帧作纯分组容器必须 clipsContent=false"
    description: "否则子节点的阴影会被裁切"
    severity: "medium"
    detection: "阴影显示不完整"

  - id: "fill_binding_scope"
    title: "bindPaint 只支持 fills[0] SOLID"
    description: "多 fill 或 stroke 绑定不支持"
    severity: "low"
    detection: "渐变或多填充时绑定失败"

  # === v0.11.0 新增：来自 Figma 官方 figma-use gotchas/plugin-api-patterns ===

  - id: "resize_before_sizing_modes"
    title: "先 resize 再设 sizing modes"
    description: "resize() 会静默将 primaryAxisSizingMode/counterAxisSizingMode 重置为 FIXED。必须先调用 resize()，再设置 AUTO/HUG 模式，否则设置被覆盖"
    severity: "high"
    detection: "设置了 HUG 但 frame 尺寸固定不变"
    source: "figma mcp-server-guide plugin-api-patterns.md"

  - id: "create_at_origin_stacking"
    title: "create*() 默认放在 (0,0)"
    description: "每个 figma.create*() 调用都将节点放在 (0,0)。多个节点直接 append 到 page 会全部堆叠在原点"
    severity: "medium"
    detection: "创建的多个节点重叠在一起"
    source: "figma mcp-server-guide plugin-api-patterns.md"

  - id: "page_switch_once_per_call"
    title: "每次 use_figma 只切一次页面"
    description: "禁止在单次脚本中循环切换页面。每次页面切换会重新加载文件，低效且可能产生竞态条件。多页面任务应拆分到多次调用"
    severity: "high"
    detection: "脚本执行缓慢或结果不一致"
    source: "figma mcp-server-guide gotchas.md"

  - id: "fill_hug_requires_auto_layout_parent"
    title: "FILL/HUG 要求父节点是 auto-layout"
    description: "子节点的 layoutSizingHorizontal/Vertical = FILL/HUG 仅在父节点是 auto-layout frame 时有效。父节点是普通 frame 时设置无效"
    severity: "high"
    detection: "设置了 FILL 但子节点没有拉伸"
    source: "figma mcp-server-guide plugin-api-patterns.md"

  - id: "append_before_sizing"
    title: "先 appendChild 再设 FILL/HUG"
    description: "必须先将节点 appendChild 到 auto-layout 父节点，再设置 layoutSizing。对没有父节点的节点设置 FILL/HUG 会报错"
    severity: "high"
    detection: "设置 sizing 时抛错"
    source: "figma mcp-server-guide SKILL.md"

  - id: "notify_not_in_mcp"
    title: "figma.notify 在 MCP 上下文中不存在"
    description: "MCP server 环境中没有 figma.notify()。应使用 console.warn 或 throw Error 替代"
    severity: "medium"
    detection: "调用 figma.notify 时报错"
    source: "figma mcp-server-guide gotchas.md"

  - id: "node_type_check"
    title: "访问属性前检查节点类型"
    description: "访问节点不支持的属性会抛 TypeError（如 TEXT 节点没有 .children）。操作前应检查 node.type"
    severity: "medium"
    detection: "TypeError: node.X: no such property"
    source: "figma mcp-server-guide gotchas.md"

  - id: "return_node_ids"
    title: "必须返回受影响的节点 ID"
    description: "use_figma 调用之间没有状态持久化。脚本末尾必须返回 createdNodeIds/mutatedNodeIds 供后续调用引用"
    severity: "medium"
    detection: "下次调用找不到上次创建的节点"
    source: "figma mcp-server-guide plugin-api-patterns.md"

  - id: "layout_positioning_absolute"
    title: "auto-layout 内绝对定位需 layoutPositioning"
    description: "auto-layout frame 内的子节点默认参与布局流，不能直接设 x/y。需要先设 layoutPositioning = 'ABSOLUTE' 才能自由定位"
    severity: "medium"
    detection: "在 auto-layout 内设置 x/y 没有效果"
    source: "Figma Plugin API layoutPositioning 文档"

  - id: "stretch_requires_fixed_axis"
    title: "STRETCH 要求对应轴为 FIXED"
    description: "设置 layoutAlign = 'STRETCH' 时，父 frame 对应轴的 sizing mode 必须是 FIXED，不能同时 HUG"
    severity: "medium"
    detection: "STRETCH 不生效或父 frame 行为异常"
    source: "Figma Plugin API layoutAlign 文档"
