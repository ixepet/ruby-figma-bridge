#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-state
# @desc 【编排外挂·会话状态】读会话状态文件（v0.16.0 起支持 sessions/ 多节点会话 + 顶层索引），
#       按统一 Status 格式输出「当前状态 + 下一步」，把流程记忆从弱模型手里拿到工具侧
#       （Session State / Checkpoint）。--init 初始化会话（默认落 sessions/<file_key>__<node>.json
#       并登记索引，--legacy=true 保留旧单文件行为）；--all 列出全部会话；--node=1-2 选择既有会话；
#       --migrate=true 把旧 session.json 迁入索引；--phase 手动改阶段；--reset 归档重开并清索引；
#       --distill=true 只输出三行（目标/现状/下一步），给强 agent 调弱模型的回传格式。
#       Session state: per-node sessions with a top-level index for weak-model orchestration.
# @usage ruby bin/ruby-figma figma-state --init "https://www.figma.com/design/KEY/F?node-id=1-2" --goal="还原首页"
#        ruby bin/ruby-figma figma-state --all                # 表格列出全部会话（--json 输出数组）
#        ruby bin/ruby-figma figma-state --node=3-4 --json    # 选择既有会话（--init 时不存在则新建）
#        ruby bin/ruby-figma figma-state --migrate=true       # 旧 session.json → sessions/ 索引
#        ruby bin/ruby-figma figma-state --json
#        ruby bin/ruby-figma figma-state --phase=diff
#        ruby bin/ruby-figma figma-state --reset=true --init "https://..." --goal="重开一轮"
#        ruby bin/ruby-figma figma-state --distill=true
#        # 会话路径解析优先级：--session > --url 精确命中索引 > --node > 唯一会话 > default > legacy session.json
require_relative "../lib/ruby_figma_bridge"
require "json"

module FigmaState
  ARGS = {
    "session" => nil,   # 会话文件位置覆盖（resolve ① 最高优先）
    "init" => false,    # 初始化：URL 走位置参数或 --url
    "url" => nil,
    "goal" => nil,
    "node" => nil,      # v0.16.0 选择既有会话："1-2" / "1:2" 等价
    "all" => false,     # v0.16.0 列出索引里全部会话（表格；--json 输出数组）
    "migrate" => false, # v0.16.0 把 legacy session.json 迁入 sessions/ 并登记索引
    "legacy" => false,  # v0.16.0 --init 保留旧单文件行为（.ruby-figma-bridge/session.json）
    "phase" => nil,     # 手动改阶段：brief|implement|diff|fix|verify|archive
    "reset" => false,   # 归档旧 session（.archived-<ts>）并重开，同时清索引条目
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
      goal: data["goal"],
      node_id: data["node_id"],
      file_key: data["file_key"]
    }
    if ld && ld["pass"] == false
      RubyFigmaBridge::Status.needs_fix(code: "SESSION_NEEDS_FIX", message: msg,
                                        next_action: next_action_for(data), evidence: [path], **extra)
    else
      RubyFigmaBridge::Status.done(code: "SESSION_OK", message: msg,
                                   next_action: next_action_for(data), evidence: [path], **extra)
    end
  end

  # 三行蒸馏格式（强 agent 调弱模型的回传）。
  # v0.16.1：非精确命中（default/newest/legacy）时在"现状"行内嵌警示——三行格式不变，
  # 但模型一定看得到"会话不是按 URL/node 精确选出的"。
  def distill_text(data, status, resolution = nil)
    ld = data["last_diff"]
    now = "phase=#{data["phase"]}；已记录 #{rounds_count(data)} 轮"
    now += ld ? "；上次 diff mismatch #{ld["mismatch_pct"]}% #{ld["pass"] ? "pass" : "fail"}" : "；尚无 diff 记录"
    if resolution && %w[default newest legacy].include?(resolution[:resolved_by])
      n = Array(resolution[:candidates]).size
      now += "；⚠会话按 #{resolution[:resolved_by]} 命中（非精确匹配#{n >= 2 ? "，共 #{n} 个候选，用 --node 指定或先问用户" : ""}）"
    end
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

  # 读取会话：损坏 → 返回 BLOCKED status（已备份），由调用方直接输出
  def load_state(path)
    [RubyFigmaBridge::SessionState.load(path), nil]
  rescue RubyFigmaBridge::SessionState::CorruptSessionError => e
    status = RubyFigmaBridge::Status.blocked(
      code: "SESSION_CORRUPT", message: e.message,
      next_action: "重新初始化: figma-bridge state --init \"<url>\" --goal=\"...\"",
      evidence: [path]
    )
    [nil, status]
  end

  # --migrate=true：legacy session.json → sessions/ 新布局 + 索引登记（幂等，原文件归档）
  def migrate_run(args)
    target =
      begin
        RubyFigmaBridge::SessionState.migrate!
      rescue RubyFigmaBridge::SessionState::CorruptSessionError => e
        status = RubyFigmaBridge::Status.blocked(
          code: "SESSION_CORRUPT", message: e.message,
          next_action: "修复或删除损坏的 session.json 后重试 state --migrate=true",
          evidence: [RubyFigmaBridge::SessionState.default_path]
        )
        return [JSON.pretty_generate(status), 1]
      end
    if target
      msg = "已迁移 legacy 会话 → #{target}，并登记 sessions/index.json"
      out = truthy?(args["json"]) ? JSON.pretty_generate(RubyFigmaBridge::Status.done(
        code: "SESSION_MIGRATED", message: msg,
        next_action: "figma-bridge state --all 查看多节点会话", evidence: [target]
      )) : "#{msg}\n下一步: figma-bridge state --all"
      [out, 0]
    else
      out = truthy?(args["json"]) ? JSON.pretty_generate(RubyFigmaBridge::Status.done(
        code: "SESSION_NO_MIGRATION",
        message: "无需迁移：未发现 #{RubyFigmaBridge::SessionState::DEFAULT_PATH}",
        next_action: "figma-bridge state --all", evidence: []
      )) : "无需迁移：未发现 #{RubyFigmaBridge::SessionState::DEFAULT_PATH}"
      [out, 0]
    end
  end

  # --all：索引里全部会话的进度一览（表格 / --json 数组），标注 default 与当前解析命中
  def all_run(args)
    ss = RubyFigmaBridge::SessionState
    base = ss::DEFAULT_BASE_DIR
    idx = ss.index_load(base)
    sessions = idx ? Array(idx["sessions"]) : []
    explicit = args["session"].to_s.empty? ? nil : args["session"].to_s
    url = args["url"] || (args["init"].is_a?(String) ? args["init"] : nil)
    current = ss.resolve(explicit: explicit, url: url, node: args["node"], base_dir: base, quiet: true)
    legacy = File.join(base, "session.json")
    legacy_unindexed = File.exist?(legacy) && sessions.none? { |s| s["path"] == legacy }

    rows = sessions.map do |s|
      rounds =
        begin
          d = JSON.parse(File.read(s["path"]))
          d.is_a?(Hash) ? rounds_count(d) : nil
        rescue StandardError
          nil
        end
      { "node_id" => s["node_id"], "file_key" => s["file_key"], "goal" => s["goal"],
        "phase" => s["phase"], "rounds" => rounds, "updated_at" => s["updated_at"],
        "path" => s["path"],
        "default" => s["path"] == idx["default"].to_s,
        "current" => !current.nil? && s["path"] == current }
    end

    if truthy?(args["json"])
      return [JSON.pretty_generate(rows), 0]
    end
    if rows.empty?
      msg = "暂无会话：figma-bridge state --init \"<url>\" --goal=\"...\""
      msg += "\n检测到 legacy 单文件会话 #{legacy}（未入索引）：figma-bridge state --migrate=true" if legacy_unindexed
      return [msg, 0]
    end

    header = format("%-8s %-24s %-10s %6s %-21s %s", "NODE", "GOAL", "PHASE", "ROUNDS", "UPDATED_AT", "MARK")
    lines = [header, "-" * 78]
    rows.each do |r|
      mark = [r["default"] ? "default" : nil, r["current"] ? "current" : nil].compact.join(",")
      lines << format("%-8s %-24s %-10s %6s %-21s %s",
                      r["node_id"] || "file", truncate(r["goal"], 24), r["phase"],
                      r["rounds"].nil? ? "?" : r["rounds"], r["updated_at"], mark)
    end
    lines << "检测到 legacy 单文件会话 #{legacy}（未入索引）：figma-bridge state --migrate=true" if legacy_unindexed
    lines << "共 #{rows.size} 个会话；用 --node=1-2 或带节点 URL 选择"
    [lines.join("\n"), 0]
  end

  def truncate(s, n)
    t = s.to_s
    return "(无目标)" if t.empty?
    t.length > n ? "#{t[0, n - 1]}…" : t
  end

  # --init/--reset 重开时：URL 给不出 file_key/node_id（如只有 --node），从 sessions/ 路径名回填，
  # 保证弱模型 state --json 能看到自己站在哪个节点上
  def init_identity(ss, path)
    return {} unless ss.sessions_layout?(path)
    fk, nid = ss.identity_from_path(path)
    { file_key: fk, node_id: nid }
  end

  # 主逻辑：返回 [stdout 文本, 退出码]（纯函数化，供 spec 直接调用）
  def run(args)
    return migrate_run(args) if truthy?(args["migrate"])
    return all_run(args) if truthy?(args["all"])

    ss = RubyFigmaBridge::SessionState
    base = ss::DEFAULT_BASE_DIR
    explicit = args["session"].to_s.empty? ? nil : args["session"].to_s
    url = args["url"] || (args["init"].is_a?(String) && !args["init"].to_s.empty? ? args["init"] : nil)
    node = args["node"]
    init_wanted = truthy?(args["init"]) || (args["init"].is_a?(String) && !args["init"].to_s.empty?)
    reset = truthy?(args["reset"])
    legacy = truthy?(args["legacy"])

    # 路径解析：--session 显式最高；--init/--reset 走 new_session_path（sessions/ 新布局，
    # --legacy=true 保留旧单文件）；其余命令走 resolve 七级兜底。
    # v0.16.1：改用 resolve_info 记录命中方式与候选，随 --json/distill 结构化输出——
    # 弱模型不读 stderr 也能看出"我不是精确命中"，有机会停下来问或补 --node。
    resolution = { resolved_by: "explicit", candidates: [] }
    path =
      if explicit
        explicit
      elsif legacy && (init_wanted || reset)
        resolution = { resolved_by: "legacy_flag", candidates: [] }
        ss.default_path
      elsif init_wanted
        resolution = { resolved_by: "init", candidates: [] }
        ss.new_session_path(base, url: url, node: node)
      else
        resolution = ss.resolve_info(url: url, node: node, base_dir: base)
        resolution[:path] || ss.default_path # 全落空：留给下面 load nil → 未初始化引导（消息用默认路径）
      end

    st, err = load_state(path)
    return [JSON.pretty_generate(err), 1] if err

    if reset
      # 归档旧文件 + 清索引条目，再重开（可顺带 --init 给新 url/goal）
      ss.reset!(path)
      ss.index_remove!(path, base)
      reopen = (!explicit && !legacy && (init_wanted || url || node)) ? ss.new_session_path(base, url: url, node: node) : path
      st = ss.init(url: url, goal: args["goal"], path: reopen, **init_identity(ss, reopen))
    elsif init_wanted
      if st
        status = RubyFigmaBridge::Status.needs_confirm(
          code: "SESSION_EXISTS",
          message: "session 已初始化: #{path}（phase=#{st.data["phase"]}）",
          next_action: "figma-bridge state --reset=true --init \"<url>\" --goal=\"...\" 归档重开",
          evidence: [path]
        )
        return [JSON.pretty_generate(status), 1]
      end
      st = ss.init(url: url, goal: args["goal"], path: path, **init_identity(ss, path))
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
                   .merge(session_resolution: { resolved_by: resolution[:resolved_by],
                                                path: st.path,
                                                candidates: resolution[:candidates] })
    out = if truthy?(args["distill"])
            distill_text(st.data, status, resolution)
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
