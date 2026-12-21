#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-state
# @desc 【编排外挂·会话状态】读 .ruby-figma-bridge/session.json，按统一 Status 格式输出
#       「当前状态 + 下一步」，把流程记忆从弱模型手里拿到工具侧（Session State / Checkpoint）。
#       --init 初始化会话；--phase 手动改阶段；--reset 归档旧文件重开；
#       --distill=true 只输出三行（目标/现状/下一步），给强 agent 调弱模型的回传格式。
#       Session state file: current phase + next action for weak-model orchestration.
# @usage ruby bin/ruby-figma figma-state --init "https://www.figma.com/design/KEY/F?node-id=1-2" --goal="还原首页"
#        ruby bin/ruby-figma figma-state --json
#        ruby bin/ruby-figma figma-state --phase=diff
#        ruby bin/ruby-figma figma-state --reset=true --init "https://..." --goal="重开一轮"
#        ruby bin/ruby-figma figma-state --distill=true
#        # 默认路径 .ruby-figma-bridge/session.json，--session=PATH 覆盖
require_relative "../lib/ruby_figma_bridge"
require "json"

module FigmaState
  ARGS = {
    "session" => nil,   # session.json 位置覆盖（默认 .ruby-figma-bridge/session.json）
    "init" => false,    # 初始化：URL 走位置参数或 --url
    "url" => nil,
    "goal" => nil,
    "phase" => nil,     # 手动改阶段：brief|implement|diff|fix|verify|archive
    "reset" => false,   # 归档旧 session.json（.archived-<ts>）并重开
    "distill" => false, # 只输出三行：目标/现状/下一步
    "json" => false     # 输出 Status JSON（推荐，供 Agent 消费）
  }

  module_function

  def truthy?(v)
    v == true || v.to_s == "true"
  end

  # phase → 具体下一步命令（编排状态机核心，对齐 docs/sop.md 流程阶段）
  def next_action_for(data)
    url = data["url"] || "<url>"
    case data["phase"]
    when "brief"
      "figma-bridge brief \"#{url}\" --out_dir=brief-out --session=true"
    when "implement"
      "按 brief 的 checklist 实现代码；拿到 render.png 后跑 figma-bridge run --render=render.png（一轮式流水线）"
    when "diff"
      "figma-bridge run --render=render.png" + (data["last_design_png"] ? "" : " --design=design.png")
    when "fix"
      draft = latest_draft(data) || "recipe-draft.json"
      "按 recipe 草案修复：figma-bridge write \"#{url}\" --recipe=#{draft} --dry_run=true → 用户确认后 --confirm=true → 重跑 figma-bridge run"
    when "verify"
      "figma-bridge verify \"#{url}\" --node_ids=... --renders=...；验收通过后存档：figma-bridge version \"#{url}\" --title=\"...\""
    when "archive"
      "figma-bridge version \"#{url}\" --title=\"...\" + figma-bridge snapshot \"#{url}\"（轮末快照）"
    else
      "figma-bridge state --json"
    end
  end

  # 最近一轮 run 记录的 recipe 草案路径（fix 阶段的 next_action 直接指向它）
  def latest_draft(data)
    Array(data["rounds"]).reverse_each do |r|
      d = r["metrics"] && r["metrics"]["recipe_draft"]
      return d if d
    end
    nil
  end

  def rounds_count(data)
    Array(data["rounds"]).count { |r| !r["journal_ref"] }
  end

  # session → Status 格式视图（DONE / NEEDS_FIX，复用 lib/status.rb）
  def status_for(data, path)
    phase = data["phase"] || "brief"
    ld = data["last_diff"]
    regions = Array(data["open_regions"])
    msg = "phase=#{phase}；已记录 #{rounds_count(data)} 轮"
    msg += ld ? "；上次 diff mismatch #{ld["mismatch_pct"]}% #{ld["pass"] ? "pass" : "fail"}" : "；尚无 diff 记录"
    msg += "；#{regions.size} 个未决区域" unless regions.empty?
    extra = {
      phase: phase,
      rounds_count: rounds_count(data),
      open_regions: regions.map do |r|
        { kind: r["kind"], likely_cause: r["likely_cause"], mismatch_pct: r["mismatch_pct"], bbox: r["bbox"] }
      end,
      journal_memory: data["journal_memory"],
      last_diff: ld,
      goal: data["goal"]
    }
    if ld && ld["pass"] == false
      RubyFigmaBridge::Status.needs_fix(code: "SESSION_NEEDS_FIX", message: msg,
                                        next_action: next_action_for(data), evidence: [path], **extra)
    else
      RubyFigmaBridge::Status.done(code: "SESSION_OK", message: msg,
                                   next_action: next_action_for(data), evidence: [path], **extra)
    end
  end

  # 三行蒸馏格式（强 agent 调弱模型的回传）
  def distill_text(data, status)
    ld = data["last_diff"]
    now = "phase=#{data["phase"]}；已记录 #{rounds_count(data)} 轮"
    now += ld ? "；上次 diff mismatch #{ld["mismatch_pct"]}% #{ld["pass"] ? "pass" : "fail"}" : "；尚无 diff 记录"
    goal = data["goal"] || (data["journal_memory"] && data["journal_memory"]["goal"]) || "(未设)"
    "目标: #{goal}\n现状: #{now}\n下一步: #{status[:next_action]}"
  end

  def human_text(data, status)
    lines = []
    lines << status[:message]
    lines << "会话文件: #{status[:evidence].first}"
    lines << "下一步: #{status[:next_action]}"
    todos = data["journal_memory"] && data["journal_memory"]["todos"]
    if todos && !todos.empty?
      lines << "待办（来自未决区域归因）:"
      todos.each { |t| lines << "  - #{t}" }
    end
    lines.join("\n")
  end

  # 主逻辑：返回 [stdout 文本, 退出码]（纯函数化，供 spec 直接调用）
  def run(args)
    path = (args["session"] && !args["session"].to_s.empty?) ? args["session"].to_s : RubyFigmaBridge::SessionState.default_path
    st = nil

    begin
      st = RubyFigmaBridge::SessionState.load(path)
    rescue RubyFigmaBridge::SessionState::CorruptSessionError => e
      status = RubyFigmaBridge::Status.blocked(
        code: "SESSION_CORRUPT", message: e.message,
        next_action: "重新初始化: figma-bridge state --init \"<url>\" --goal=\"...\"",
        evidence: [path]
      )
      return [JSON.pretty_generate(status), 1]
    end

    # --reset：归档旧文件重开（可顺带 --init 给新 url/goal）
    if truthy?(args["reset"])
      RubyFigmaBridge::SessionState.reset!(path)
      init_url = args["url"] || (args["init"].is_a?(String) ? args["init"] : nil)
      st = RubyFigmaBridge::SessionState.init(url: init_url, goal: args["goal"], path: path)
    elsif truthy?(args["init"]) || args["init"].is_a?(String) && !args["init"].to_s.empty?
      if st
        status = RubyFigmaBridge::Status.needs_confirm(
          code: "SESSION_EXISTS",
          message: "session 已初始化: #{path}（phase=#{st.data["phase"]}）",
          next_action: "figma-bridge state --reset=true --init \"<url>\" --goal=\"...\" 归档重开",
          evidence: [path]
        )
        return [JSON.pretty_generate(status), 1]
      end
      url = args["url"] || (args["init"].is_a?(String) ? args["init"] : nil)
      st = RubyFigmaBridge::SessionState.init(url: url, goal: args["goal"], path: path)
    elsif st.nil?
      # 未初始化：给引导而非报错
      status = RubyFigmaBridge::Status.blocked(
        code: "SESSION_NOT_INITIALIZED",
        message: "未找到会话状态文件: #{path}",
        next_action: "figma-bridge state --init \"<url>\" --goal=\"...\"（或 figma-bridge brief \"<url>\" --session=true）",
        evidence: [path]
      )
      return [JSON.pretty_generate(status), 1]
    end

    if args["phase"] && !args["phase"].to_s.empty?
      begin
        st.set_phase(args["phase"])
      rescue ArgumentError => e
        status = RubyFigmaBridge::Status.blocked(
          code: "INVALID_ARGS", message: e.message,
          next_action: "合法 phase: #{RubyFigmaBridge::SessionState::PHASES.join(' → ')}",
          evidence: [path]
        )
        return [JSON.pretty_generate(status), 1]
      end
    end

    status = status_for(st.data, st.path)
    out = if truthy?(args["distill"])
            distill_text(st.data, status)
          elsif truthy?(args["json"])
            JSON.pretty_generate(status)
          else
            human_text(st.data, status)
          end
    code = case status[:status]
           when RubyFigmaBridge::Status::DONE then 0
           when RubyFigmaBridge::Status::NEEDS_FIX then 2
           else 1
           end
    [out, code]
  end

  def main
    out, code = run(ARGS)
    puts out
    exit code
  end
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  FigmaState::ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  FigmaState.main
end
