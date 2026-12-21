# lib/fidelity.rb
# 设计还原度规则清单 —— 蒸馏自 Figma 官方 skill（figma-design-to-code / figma-use，github.com/figma/mcp-server-guide）
# 与 OpenAI Codex 官方前端工作流（developers.openai.com 前端 prompt 指南 / Figma use-cases）。
# figma-design-to-code 与 figma-verify 共用，保证"生成时的要求"和"验收时的标准"一致。

module RubyFigmaBridge
  FIDELITY_CHECKLIST = [
    "截图是视觉靶子：实现结果必须和 get_design_context 自带截图 / get_screenshot 逐像素对比；截图永远不能当代码里的资产",
    "sparse 响应不能直接拿来实现：用截图对照子节点 ID，并行批量 get_design_context 补拉高保真数据（figma-design-to-code 原文）",
    "返回代码里的绝对定位要翻译成项目原生布局（flex/grid）；设计里可交互的部分要实现为交互代码，不是静态图",
    "Code Connect 映射到的节点必须直接复用已有代码组件，样式/接线工作量不是例外",
    "所有静态资产（图片/SVG）必须按设计里的原位置使用并下载到本地后再引用，禁止在代码里留临时 Figma asset URL；SVG 不改 root width/height，外层容器避免 100%x100%",
    "优先复用项目 design tokens / 组件库 / 字体规范，禁止硬编码颜色、间距、字号",
    "多断点、多状态（hover/focus/error/loading/disabled、桌面+移动端）要分别截图对比验收，每轮 loop: 拉设计 → 生成代码 → 浏览器截图 → 像素对比 → 修复",
    "验收只覆盖本次请求的节点，范围外的已有偏差只记录不修改",
    "每个资产四处核对：本地文件非空、设计槽位、代码调用点、实际渲染几何一致；单个资产错位即判 FAIL",
    "首轮还原度通常 85–90%，最后 10–15%（断点、圆角、阴影、RTL）必须用像素级对比（figma-diff/figma-verify）人工核掉",
    "大文件先 get_metadata 建立结构地图，再按需拉节点，避免上下文截断",
    "交付前必须做过一次真实浏览器渲染截图与设计稿的视觉对比（view_image 双图确认），不能只凭代码自信",
    # --- 以下来自「养宠情况」v1-v4 实战（debug-log / polish-log），设计改图场景适用 ---
    "动工前门禁：参考图必须先采样再动手——色彩用 vips getpoint 实测、尺寸用裁切测量，并输出要素对照表（参考图要素→实现方案→验收标准）；禁止凭印象动手（v2 把深色参考图误读为浅色、整页返工的教训）",
    "还原度分层验收：L1 精确层（色彩/布局/间距/字体/变量绑定）逐项核对实测值；L2 语义层（素材内容）必须声明替代关系与依据；L3 不还原层（参考图自身的 AI 水印/错字/不连贯文案）显式排除，不带进设计",
    "素材必须复用文件内原素材并先截图目检再使用（huaban-* 多为波纹装饰、组件实例内才是真宠物图的教训）；素材内部留白不同，按可见大小归一化，禁止按节点尺寸一刀切",
    "图层组织验收：功能分区带数字前缀（00_背景/01_顶部/02_内容…）、斜杠分级命名可脚本按名寻址、卡片与弹窗各自成帧、遮罩/toast/遮盖块显式置于最上层（z 序即 append 顺序）",
    "设计改动后必截图目检 + save_file_version 存档；涉及付费能力先报价确认"
  ].freeze
end
