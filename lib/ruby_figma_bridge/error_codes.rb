# lib/ruby_figma_bridge/error_codes.rb
# 错误码注册表（执行文稿 §23）：
# code 稳定给 Agent 程序化分支，message 面向人；只增不删旧 code。

module RubyFigmaBridge
  module ErrorCodes
    # 错误码注册表：code => { description, default_next_action }
    REGISTRY = {
      # --- 环境/配置 ---
      "CONFIG_NOT_FOUND" => {
        description: "未找到配置文件",
        default_next_action: "run figma-bridge doctor --json"
      },
      "CONFIG_INVALID" => {
        description: "配置文件格式错误",
        default_next_action: "run figma-bridge doctor --json"
      },
      "MCP_CONNECT_FAILED" => {
        description: "MCP 连接失败",
        default_next_action: "run figma-bridge doctor --ping=true"
      },
      "MCP_PROTOCOL_ERROR" => {
        description: "MCP 协议错误",
        default_next_action: "run figma-bridge doctor --json"
      },

      # --- 参数/输入 ---
      "INVALID_ARGS" => {
        description: "参数错误",
        default_next_action: "run figma-bridge help"
      },
      "URL_PARSE_ERROR" => {
        description: "Figma URL 解析失败",
        default_next_action: "check the URL format: https://www.figma.com/design/KEY/F?node-id=1-2"
      },
      "FILE_NOT_FOUND" => {
        description: "文件不存在",
        default_next_action: "check the file path"
      },

      # --- Schema 校验（第三篇）---
      "SCHEMA_INVALID" => {
        description: "JSON Schema 校验失败",
        default_next_action: "fix the input according to the error field/rule"
      },
      "UNSUPPORTED_SCHEMA_VERSION" => {
        description: "不支持的 schema_version",
        default_next_action: "upgrade figma-bridge or convert the input"
      },
      "INVALID_RECIPE" => {
        description: "recipe 格式错误",
        default_next_action: "fix the recipe according to schemas/recipe-v1.json"
      },
      "RECIPE_COMPILE_ERROR" => {
        description: "recipe 编译失败",
        default_next_action: "check the recipe ops and targets"
      },

      # --- 业务门禁 ---
      "WRITE_NOT_CONFIRMED" => {
        description: "写操作未确认",
        default_next_action: "rerun with --confirm=true after user confirmation"
      },
      "DIFF_THRESHOLD_EXCEEDED" => {
        description: "像素 diff 超阈值",
        default_next_action: "review diff heatmap and fix visual differences"
      },
      "LINT_HAS_ERRORS" => {
        description: "图层 lint 存在 error",
        default_next_action: "fix layer organization issues from lint report"
      },
      "SYNC_NEEDS_CONFIRM" => {
        description: "sync 检测到需要确认的改动",
        default_next_action: "review the human modification report and confirm"
      },
      "PROTOCOL_BLOCK" => {
        description: "安全协议阻断（检测到铺展请求）",
        default_next_action: "ask user: 新建 frame 还是覆盖原图？"
      },

      # --- Recipe 语义校验 ---
      "TARGET_NOT_FOUND" => {
        description: "recipe target 节点不存在",
        default_next_action: "check the target path in the recipe"
      },
      "TARGET_OUT_OF_SCOPE" => {
        description: "recipe target 超出当前 snapshot 范围",
        default_next_action: "limit targets to the current snapshot"
      },
      "INVALID_COLOR" => {
        description: "颜色值不合法",
        default_next_action: "use #RGB or #RRGGBB format"
      },

      # --- 评测（第四篇）---
      "BRIEF_INCOMPLETE" => {
        description: "brief 信息不完整",
        default_next_action: "re-run brief with --with_motion=true"
      },
      "MODEL_HALLUCINATION" => {
        description: "模型幻觉（生成了不存在的字段/节点）",
        default_next_action: "review model output against schema"
      },
      "DIFF_MISATTRIBUTED" => {
        description: "diff 归因不准确",
        default_next_action: "update heuristics/diff_attribution.yml"
      },
      "RENDER_ENV_DIFF" => {
        description: "渲染环境差异导致的像素差异",
        default_next_action: "align render environment with design"
      },
      "CONTEXT_OVERFLOW" => {
        description: "上下文溢出",
        default_next_action: "reduce input size or use top_regions only"
      },
      "TOOL_UNSTABLE" => {
        description: "工具不稳定",
        default_next_action: "retry or check MCP server status"
      },

      # --- 编排（v0.15.0 会话状态/state/run）---
      "SESSION_NOT_INITIALIZED" => {
        description: "会话状态文件不存在",
        default_next_action: "figma-bridge state --init \"<url>\" --goal=\"...\""
      },
      "SESSION_CORRUPT" => {
        description: "session.json 解析失败（已备份为 .corrupt-<ts>，不静默清空）",
        default_next_action: "figma-bridge state --init \"<url>\" --goal=\"...\" 重新初始化"
      },
      "SESSION_EXISTS" => {
        description: "session 已初始化，拒绝覆盖",
        default_next_action: "figma-bridge state --reset=true --init \"<url>\" --goal=\"...\" 归档重开"
      },
      "SESSION_NEEDS_FIX" => {
        description: "会话状态显示上次 diff 未过验收线",
        default_next_action: "按 open_regions/recipe 草案修复后重跑 figma-bridge run"
      },
      "RUN_MISSING_INPUT" => {
        description: "run 流水线缺少必需输入（render/design）",
        default_next_action: "figma-bridge run --render=render.png [--design=design.png]"
      },
      "RUN_DIFF_ERROR" => {
        description: "run 流水线像素 diff 执行失败",
        default_next_action: "run figma-bridge doctor --json"
      },

      # --- 通用 ---
      "INTERNAL_ERROR" => {
        description: "内部错误",
        default_next_action: "run figma-bridge doctor --json"
      },
      "NOT_IMPLEMENTED" => {
        description: "功能尚未实现",
        default_next_action: "check CHANGELOG for planned phases"
      }
    }.freeze

    def self.registered?(code)
      REGISTRY.key?(code)
    end

    def self.description(code)
      REGISTRY.dig(code, :description) || "未知错误码"
    end

    def self.default_next_action(code)
      REGISTRY.dig(code, :default_next_action)
    end

    def self.all_codes
      REGISTRY.keys.sort
    end
  end
end
