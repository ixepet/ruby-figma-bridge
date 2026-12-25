#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-run
# @desc 【编排外挂·一轮式流水线】diff → 区域归因 → recipe 草案 → 会话推进，一条命令跑完
#       「像素验收闭环」的一轮，弱模型不用自己记流程（OpenHands condenser / LangGraph checkpoint 式
#       的工具侧编排）。全部复用既有 lib；草案只生成不执行，写操作仍走 figma-write --confirm 门禁。
#       One-shot round pipeline: pixel diff + attribution + recipe draft + session checkpoint.
# @usage ruby bin/ruby-figma figma-run --render=render.png                      # design 取 session 的 last_design_png
#        ruby bin/ruby-figma figma-run --render=render.png --design=design.png --threshold=8 --driver=chunky_png
#        ruby bin/ruby-figma figma-run --render=render.png --pass_threshold=1 --out_dir=my-rounds/r1
#        ruby bin/ruby-figma figma-run --render=render.png --distill=true       # 三行回传（目标/现状/下一步）
#        ruby bin/ruby-figma figma-run --render=render.png --refresh=true       # v0.16.4 先经 MCP 重拉设计截图再比
#        # 前置：figma-bridge state --init "<url>" --goal="..."（或 brief --session=true）
#        # 退出码：0=验收通过 1=输入/会话问题 2=diff 超阈值需修复
require_relative "../lib/ruby_figma_bridge"
require "json"
require "fileutils"

module FigmaRun
  ARGS = {
    "render" => nil,         # 本地渲染截图（必需）
    "design" => nil,         # 设计截图；缺省时用 session 的 last_design_png
    "threshold" => nil,       # 透传 diff：bandmean 0-255 / perceptual 0-1
    "metric" => "bandmean",   # 透传 diff
    "driver" => "auto",       # 透传 diff：auto | vips | chunky_png
    "pass_threshold" => 8,    # 验收线：mismatch 像素占比 ≤ 该 % 判 pass
    "out_dir" => nil,         # 缺省 rounds 目录（sessions 布局含 <node-safe>/ 子目录，legacy 为 round-<n>/）
    "session" => nil,         # 会话文件位置覆盖（resolve ① 最高优先）
    "url" => nil,             # v0.16.0 节点 URL：用于 resolve ② 精确命中对应会话
    "node" => nil,            # v0.16.1 节点选择（resolve ③，"1-2"≡"1:2"）
    "refresh" => false,       # v0.16.4 true=经 MCP 重拉设计截图（显式才联网，缺图时 next_action 会提示）
    "distill" => false        # 只输出三行（目标/现状/下一步）
  }

  module_function

  def truthy?(v)
    v == true || v.to_s == "true"
  end

  # open_regions → recipe ops 映射（草案，target 为 bbox 占位符待填）：
  #   offset→move+dx/dy、color→set_fill+hex（设计侧均色）、missing→flag_manual、extra→remove_node
  # v0.15.1：remove_node/flag_manual 已进 Recipe::SUPPORTED_OPS——草案整体可直接 dry_run；
  # missing 场景像素侧推不出该造什么节点，转 flag_manual 显式引导人工通道（见 draft_notes）。
  def draft_ops(top_regions)
    Array(top_regions).map do |r|
      kind = (r[:kind] || r["kind"]).to_s
      det = r[:details] || r["details"] || {}
      tgt = target_hint(r[:bbox] || r["bbox"])
      case kind
      when "offset"
        { "op" => "move", "target" => tgt,
          "dx" => (det[:dx] || det["dx"]).to_i, "dy" => (det[:dy] || det["dy"]).to_i }
      when "offset+color"
        # v0.16.2 组合归因：move + set_fill 两个 op（同一 target）
        [{ "op" => "move", "target" => tgt,
           "dx" => (det[:dx] || det["dx"]).to_i, "dy" => (det[:dy] || det["dy"]).to_i },
         { "op" => "set_fill", "target" => tgt, "hex" => (det[:to] || det["to"]).to_s }]
      when "color"
        hex = det[:to] || det["to"]
        hex ? { "op" => "set_fill", "target" => tgt, "hex" => hex } : nil
      when "missing"
        { "op" => "flag_manual", "target" => tgt, "bbox" => bbox_str(r[:bbox] || r["bbox"]),
          "reason" => "设计有渲染无（元素缺失）：#{(r[:likely_cause] || r["likely_cause"] || "").strip}" }
      when "extra"
        { "op" => "remove_node", "target" => tgt,
          "reason" => "渲染多余元素（设计无）：#{(r[:likely_cause] || r["likely_cause"] || "").strip}" }
      end
    end.compact.flatten(1) # offset+color 返回两个 op（Array），其余单 op（Hash）
  end

  def bbox_str(bb)
    return nil unless bb.is_a?(Hash)
    "#{bb[:x] || bb["x"]},#{bb[:y] || bb["y"]} #{bb[:w] || bb["w"]}x#{bb[:h] || bb["h"]}"
  end

  # target 占位符：像素区域只能给位置，节点名（命名即地址）必须由模型补
  def target_hint(bb)
    if bb.is_a?(Hash)
      "TODO:bbox(#{bb[:x] || bb["x"]},#{bb[:y] || bb["y"]} #{bb[:w] || bb["w"]}x#{bb[:h] || bb["h"]})附近节点"
    elsif bb.is_a?(Array)
      "TODO:bbox(#{bb.join(',')})附近节点"
    else
      "TODO:填写节点名"
    end
  end

  def draft_notes(ops)
    notes = []
    notes << "target 为 bbox 占位符，执行前必须替换为实际节点名（命名即地址）" if ops.any?
    if ops.any? { |o| o["op"] == "flag_manual" }
      notes << "flag_manual 不产生 JS（像素差异推不出该创建的节点内容）：请用 figma-bridge write --code/--code_file（JS_KIT）实现，或确认元素本就该省略后移除该 op"
    end
    notes << "remove_node 编译时会挡掉 PAGE 类型（page.remove() 实战坑位），仅删普通节点" if ops.any? { |o| o["op"] == "remove_node" }
    notes
  end

  # BLOCKED 早退也带上会话上下文（goal/phase），让 --distill 三行不退化成 "-"
  # （v0.15.1 修复；st 为 nil 的分支——未初始化/损坏——本就没有目标可报）
  def blocked_ctx(st, status)
    return status unless st
    status.merge(goal: st.data["goal"], phase: st.data["phase"])
  end

  # v0.16.4 --refresh：经 MCP 重拉设计截图（figma-screenshot 的库内复用）。
  # 任何失败（无配置/无 MCP/无 base64）都只 warn 返回 nil，由调用方回退既有设计图。
  def refresh_design(url, out_dir)
    return nil if url.to_s.empty? || url.to_s.include?("REPLACE_ME")
    require "base64"
    target = RubyFigmaBridge.resolve_target(url)
    client = RubyFigmaBridge.connect
    figma = RubyFigmaBridge::Figma.new(client, target[:file_key], description: "run --refresh 重拉设计截图")
    shot = figma.get_screenshot(node_id: target[:node_id], max_dimension: 2048, enable_base64: true)
    b64 = RubyFigmaBridge::Util.find_base64(shot)
    unless b64
      warn "⚠ 重拉失败：响应中没有内联 base64（可先跑 figma-bridge doctor --ping=true）"
      return nil
    end
    path = File.join(out_dir, "design.png")
    File.binwrite(path, Base64.decode64(b64))
    warn "✓ 设计截图已重拉: #{path}（#{(File.size(path) / 1024.0).round(1)} KB）"
    path
  rescue StandardError => e
    warn "⚠ 重拉设计截图失败（回退既有图）: #{e.message.to_s[0, 160]}"
    nil
  end

  # 一轮式流水线。differ 可注入（spec 用假 diff 跑分支）：->(**kw){ diff_hash }
  # 返回 [status_hash, exit_code]
  def pipeline(args, differ: nil)
    # v0.16.0 会话定位：--session 显式 > --url 精确命中索引 > 唯一会话 > default > legacy
    # v0.16.1 改用 resolve_info：命中方式随输出结构化返回（session_resolution）
    resolution = RubyFigmaBridge::SessionState.resolve_info(explicit: args["session"], url: args["url"], node: args["node"])
    st_sp = resolution[:path]
    if st_sp.nil?
      return [RubyFigmaBridge::Status.blocked(
        code: "SESSION_NOT_INITIALIZED",
        message: "session 未初始化，先建立靶子（设计图 + 目标）再跑一轮",
        next_action: "figma-bridge state --init \"<url>\" --goal=\"...\"（或 figma-bridge brief \"<url>\" --session=true）",
        evidence: [RubyFigmaBridge::SessionState.default_path]
      ), 1]
    end
    begin
      st = RubyFigmaBridge::SessionState.load(st_sp)
    rescue RubyFigmaBridge::SessionState::CorruptSessionError => e
      return [RubyFigmaBridge::Status.blocked(
        code: "SESSION_CORRUPT", message: e.message,
        next_action: "重新初始化: figma-bridge state --init \"<url>\" --goal=\"...\""
      ), 1]
    end
    if st.nil?
      return [RubyFigmaBridge::Status.blocked(
        code: "SESSION_NOT_INITIALIZED",
        message: "session 未初始化，先建立靶子（设计图 + 目标）再跑一轮",
        next_action: "figma-bridge state --init \"<url>\" --goal=\"...\"（或 figma-bridge brief \"<url>\" --session=true）",
        evidence: [st_sp]
      ), 1]
    end

    render = args["render"].to_s
    if render.empty? || !File.exist?(render)
      return [blocked_ctx(st, RubyFigmaBridge::Status.blocked(
        code: "RUN_MISSING_INPUT",
        message: "缺少 --render（本地渲染截图）或文件不存在: #{render}",
        next_action: "figma-bridge run --render=render.png",
        evidence: [st_sp]
      )), 1]
    end
    # 轮次目录先算（--refresh 的设计图落在这里；sessions 布局含 <node-safe>/ 子目录，legacy 保持旧行为）
    round_n = st.rounds_count + 1
    out_dir = (args["out_dir"] && !args["out_dir"].to_s.empty?) ? args["out_dir"].to_s :
              RubyFigmaBridge::SessionState.rounds_dir(st_sp, st.data["node_id"], round_n)
    FileUtils.mkdir_p(out_dir)

    design = args["design"].to_s
    design = st.data["last_design_png"].to_s if design.empty?
    # v0.16.4 --refresh=true：经 MCP 重拉设计截图（显式才联网——避免无 MCP 环境下的隐式等待/失败）。
    # 成功则更新 session 的 last_design_png；失败仅 warn，回退既有图。
    if truthy?(args["refresh"])
      got = refresh_design(args["url"].to_s.empty? ? st.data["url"].to_s : args["url"], out_dir)
      if got
        design = got
        st.data["last_design_png"] = got
        st.save
      end
    end
    if design.empty? || !File.exist?(design)
      return [blocked_ctx(st, RubyFigmaBridge::Status.blocked(
        code: "RUN_MISSING_INPUT",
        message: "缺少 --design（设计截图），且 session 无可用 last_design_png: #{design.empty? ? "(未设置)" : design}",
        next_action: "figma-bridge run --render=render.png --design=design.png（或带 --refresh=true 让 MCP 重拉，或先 brief/screenshot 落设计图）",
        evidence: [st_sp]
      )), 1]
    end

    differ ||= lambda { |**kw| RubyFigmaBridge::PixelDiff.compare(**kw) }

    begin
      diff = differ.call(design: design, render: render, out: File.join(out_dir, "diff.png"),
                         threshold: args["threshold"], metric: args["metric"].to_s,
                         driver: args["driver"].to_s, regions: true)
    rescue StandardError => e
      return [blocked_ctx(st, RubyFigmaBridge::Status.blocked(
        code: "RUN_DIFF_ERROR", message: "像素 diff 执行失败: #{e.message}",
        next_action: "figma-bridge doctor --json", evidence: [st_sp]
      )), 1]
    end

    raw_pass_threshold = args["pass_threshold"].nil? ? 8 : args["pass_threshold"]
    pass_threshold = RubyFigmaBridge::Metric.percentage({ value: raw_pass_threshold }, :value)
    unless pass_threshold
      return [blocked_ctx(st, RubyFigmaBridge::Status.blocked(
        code: "RUN_THRESHOLD_INVALID",
        message: "pass_threshold 必须是 0–100 的有限数值: #{raw_pass_threshold.inspect}",
        next_action: "使用数值 --pass_threshold（严格逐像素可传 0）", evidence: [st_sp]
      )), 1]
    end
    status = RubyFigmaBridge::DiffAttribution.build_status(diff, threshold: pass_threshold)
    if status[:status] == RubyFigmaBridge::Status::BLOCKED
      return [blocked_ctx(st, status), 1]
    end
    pass = status[:status] == RubyFigmaBridge::Status::DONE
    top_regions = status[:top_regions] || []

    # recipe 草案：只生成不执行（写操作仍走 figma-write --confirm 门禁）
    ops = draft_ops(pass ? [] : top_regions)
    draft_path = File.join(out_dir, "recipe-draft.json")
    File.write(draft_path, JSON.pretty_generate({ "schema_version" => "1", "ops" => ops }))

    url = st.data["url"] || "<url>"
    next_action = if pass
                    "像素阈值通过（非逐像素一致）；先完成截图目检与 fidelity checklist，再执行 figma-bridge version \"#{url}\" --title=\"...\" + figma-bridge snapshot \"#{url}\""
                  else
                    "figma-bridge write \"#{url}\" --recipe=#{draft_path} --dry_run=true"
                  end

    # 会话推进：pass→verify，fail→fix；区域/指标入档（含 journal 压缩）
    st.update_diff(diff, design: design, pass_threshold: pass_threshold)
    st.update_regions(pass ? [] : top_regions)
    st.set_phase(pass ? "verify" : "fix")
    st.record(command: "run",
              summary: "diff mismatch #{status[:mismatch_pct].round(2)}% #{pass ? "pass" : "fail"}",
              metrics: { "mismatch_pct" => status[:mismatch_pct], "pass" => pass,
                         "driver" => RubyFigmaBridge::Metric.fetch(diff, :driver), "recipe_draft" => draft_path })

    result = status.merge(
      next_action: next_action,
      evidence: Array(status[:evidence]) + [draft_path, out_dir, st_sp],
      recipe_draft: draft_path,
      recipe_draft_notes: draft_notes(ops),
      round_dir: out_dir,
      session: st_sp,
      # v0.16.1：命中方式结构化返回；非精确命中时 next_action 前置警示，模型一定看得到
      session_resolution: { resolved_by: resolution[:resolved_by], path: st_sp,
                            candidates: resolution[:candidates] },
      phase: st.data["phase"],
      goal: st.data["goal"]
    )
    if %w[default newest legacy].include?(resolution[:resolved_by]) && resolution[:candidates].size >= 2
      result = result.merge(next_action: "⚠会话按 #{resolution[:resolved_by]} 命中（共 #{resolution[:candidates].size} 个候选，先确认 --node 再执行）｜#{next_action}")
    end
    [result, pass ? 0 : 2]
  end

  def main
    status, code = pipeline(ARGS)
    if truthy?(ARGS["distill"])
      goal = status[:goal] || "(未设)"
      now = "phase=#{status[:phase] || "-"}；mismatch #{status[:mismatch_pct] || "-"}% #{status[:status] == RubyFigmaBridge::Status::DONE ? "pass" : "fail"}"
      sr = status[:session_resolution]
      now += "；⚠会话按 #{sr[:resolved_by]} 命中（#{Array(sr[:candidates]).size} 个候选，用 --node 指定）" if sr && %w[default newest legacy].include?(sr[:resolved_by]) && Array(sr[:candidates]).size >= 2
      puts "目标: #{goal}\n现状: #{now}\n下一步: #{status[:next_action]}"
    else
      puts JSON.pretty_generate(status)
      warn "一轮完成: #{status[:message]} → #{status[:next_action]}"
    end
    exit code
  end
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  FigmaRun::ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  FigmaRun.main
end
