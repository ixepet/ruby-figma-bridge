# lib/ruby_figma_bridge/status.rb
# 状态机 JSON 输出（Phase 10，执行文稿 §11.4）：
# 所有命令 --json 统一返回 {status, code, message, next_action, evidence}
#
# status 取值：
#   DONE          — 成功完成
#   NEEDS_FIX     — 有问题需要修复（如 diff 超阈值、lint 有 error）
#   NEEDS_CONFIRM — 需要用户确认（如写操作、铺展确认）
#   BLOCKED       — 被阻断（如配置缺失、MCP 连接失败、schema 校验失败）
#
# 铁律：Agent 只读 JSON 决策，不解析 Markdown。

module RubyFigmaBridge
  module Status
    DONE          = "DONE"
    NEEDS_FIX     = "NEEDS_FIX"
    NEEDS_CONFIRM = "NEEDS_CONFIRM"
    BLOCKED       = "BLOCKED"

    ALL = [DONE, NEEDS_FIX, NEEDS_CONFIRM, BLOCKED].freeze

    # 构建标准状态机响应
    def self.build(status:, code:, message: "", next_action: nil, evidence: [], **extra)
      raise ArgumentError, "Invalid status: #{status}" unless ALL.include?(status)
      result = {
        status: status,
        code: code,
        message: message,
        next_action: next_action,
        evidence: evidence
      }
      result.merge!(extra)
      result
    end

    def self.done(code:, message: "", next_action: nil, evidence: [], **extra)
      build(status: DONE, code: code, message: message, next_action: next_action, evidence: evidence, **extra)
    end

    def self.needs_fix(code:, message: "", next_action: nil, evidence: [], **extra)
      build(status: NEEDS_FIX, code: code, message: message, next_action: next_action, evidence: evidence, **extra)
    end

    def self.needs_confirm(code:, message: "", next_action: nil, evidence: [], **extra)
      build(status: NEEDS_CONFIRM, code: code, message: message, next_action: next_action, evidence: evidence, **extra)
    end

    def self.blocked(code:, message: "", next_action: nil, evidence: [], **extra)
      build(status: BLOCKED, code: code, message: message, next_action: next_action, evidence: evidence, **extra)
    end

    # 从异常构建 BLOCKED 响应
    def self.from_error(error, code: "INTERNAL_ERROR", next_action: nil)
      blocked(
        code: code,
        message: error.message[0, 500],
        next_action: next_action || "run figma-bridge doctor --json"
      )
    end
  end
end
