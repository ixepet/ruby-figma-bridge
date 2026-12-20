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
