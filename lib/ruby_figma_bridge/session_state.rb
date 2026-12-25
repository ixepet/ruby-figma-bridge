# lib/ruby_figma_bridge/session_state.rb
# v0.15.0 编排力核心：会话状态文件（默认 .ruby-figma-bridge/session.json，--session=PATH 覆盖）。
# 产品动机：ruby-figma-bridge 服务于上下文编排能力弱的模型——把「记住流程、知道下一步、
# 跨轮不丢进度」从模型手里拿到工具侧（借鉴 GitHub Spec Kit 持久化文件流、LangGraph checkpoint、
# OpenHands condenser、Anthropic 结构化笔记）。
#
# 设计原则：
#   1. 纯 stdlib（json/fileutils/time），journal 压缩是 OpenHands condenser 的规则化变体，无 LLM；
#   2. 状态文件全程 string key（JSON round-trip 一致）；diff 结果/top_regions 的 symbol key
#      在写入时统一 deep_stringify；
#   3. 损坏容错：JSON 解析失败 → 备份为 session.json.corrupt-<ts> 并抛 CorruptSessionError，
#      绝不静默清空历史；
#   4. 变更器（record/update_diff/update_regions/set_phase/note_version）自动落盘，
#      避免集成钩子「改了忘写」。
#
# phase 状态机（对齐 docs/sop.md 流程阶段）：
#   brief → implement → diff → fix → verify → archive
#   run 命令自动推进：diff 通过 → verify；不通过 → fix。
#
# v0.16.0 多节点会话索引：真实工作流是一个设计文件多个 frame 并行迭代，单文件 session.json
# 会把进度记到错误的 frame 上。新布局 .ruby-figma-bridge/sessions/<file_key>__<node-safe>.json
# 每节点一份，顶层 sessions/index.json 登记 {path,file_key,node_id,url,goal,phase,updated_at}
# 与 default 指针；SessionState.resolve() 按七级优先级把「当前会话」从模型手里拿到工具侧。
# 不带 sessions/ 目录的既有工作流逐字节行为不变：旧单文件路径 save 不动索引，
# resolve 兜底命中 legacy session.json 时只 warn 一次建议 --migrate。

require "json"
require "fileutils"
require "time"
require_relative "metric"

module RubyFigmaBridge
  class SessionState
    DEFAULT_BASE_DIR = ".ruby-figma-bridge"
    DEFAULT_PATH = File.join(DEFAULT_BASE_DIR, "session.json")
    SESSIONS_DIRNAME = "sessions"   # 多节点会话目录（base_dir 下）
    INDEX_FILENAME = "index.json"   # 顶层会话索引
    INDEX_VERSION = 1
    DEFAULT_KEEP = 20          # rounds 保留上限，更旧的条目折叠进 journal_memory
    PASS_PCT_THRESHOLD = 8.0   # last_diff.pass 判定：mismatch 像素占比 ≤ 该 % 视为通过
    PHASES = %w[brief implement diff fix verify archive].freeze

    # session.json 解析失败（已备份，不静默清空）
    class CorruptSessionError < StandardError
      attr_reader :backup_path

      def initialize(message, backup_path = nil)
        super(message)
        @backup_path = backup_path
      end
    end

    attr_reader :path, :data

    def self.default_path
      DEFAULT_PATH
    end

    # 读取状态文件：不存在 → nil（由调用方给「未初始化」引导，而非报错）；
    # 解析失败 → 备份为 <path>.corrupt-<ts> 后抛 CorruptSessionError。
    def self.load(path = DEFAULT_PATH)
      return nil unless File.exist?(path)

      begin
        data = JSON.parse(File.read(path))
        raise JSON::ParserError, "顶层不是对象" unless data.is_a?(Hash)
      rescue JSON::ParserError => e
        backup = "#{path}.corrupt-#{Time.now.strftime('%Y%m%d-%H%M%S')}"
        begin
          File.rename(path, backup)
        rescue StandardError
          backup = nil
        end
        raise CorruptSessionError.new(
          "session.json 解析失败（#{e.message}）" \
          "#{backup ? "，已备份为 #{backup}" : ''}，请用 state --init 重新初始化",
          backup
        )
      end
      new(data, path)
    end

    # 初始化并落盘。extra 可带附加字段（如 last_design_png）。
    # URL 解析失败时只保留原始 url（状态文件容忍非 Figma 链接，不阻断初始化）。
    def self.init(url: nil, goal: nil, path: DEFAULT_PATH, **extra)
      st = new(blank_data, path)
      st.apply_url(url)
      st.data["goal"] = goal
      st.data["journal_memory"]["goal"] = goal
      extra.each { |k, v| st.data[k.to_s] = v }
      st.save
      st
    end

    # 归档旧文件（state --reset 用）：重命名为 <path>.archived-<ts>，返回备份路径或 nil
    def self.reset!(path = DEFAULT_PATH)
      return nil unless File.exist?(path)
      backup = "#{path}.archived-#{Time.now.strftime('%Y%m%d-%H%M%S')}"
      File.rename(path, backup)
      backup
    end

    # ---- v0.16.0 多节点会话：路径纯函数 / 索引 / resolve ----

    # node-safe："1:2" → "1-2"；无 node_id 用 "file"（会话是文件级而非节点级）
    def self.node_safe(node_id)
      s = node_id.to_s.tr(":", "-")
      s.empty? ? "file" : s
    end

    # 命令行 --node 归一化："1-2" / "1:2" → "1:2"；空 → nil
    def self.normalize_node(node)
      s = node.to_s.strip
      return nil if s.empty?
      s.tr("-", ":")
    end

    # 会话文件路径（纯函数，不落盘）：<base_dir>/sessions/<file_key>__<node-safe>.json
    def self.session_path(base_dir, file_key, node_id)
      fk = file_key.to_s.strip
      fk = "unknown" if fk.empty?
      File.join(base_dir, SESSIONS_DIRNAME, "#{fk}__#{node_safe(node_id)}.json")
    end

    # 路径是否落在 sessions/ 多节点布局下（legacy 单文件路径返回 false）
    def self.sessions_layout?(path)
      File.basename(File.dirname(path.to_s)) == SESSIONS_DIRNAME
    end

    # run 轮次目录：sessions 布局加 <node-safe>/ 子目录避免多节点轮次互踩；
    # legacy 路径保持旧行为 <session目录>/rounds/round-<n>/
    def self.rounds_dir(session_path_str, node_id, round_n)
      dir = File.dirname(session_path_str.to_s)
      if File.basename(dir) == SESSIONS_DIRNAME
        File.join(File.dirname(dir), "rounds", node_safe(node_id), "round-#{round_n}")
      else
        File.join(dir, "rounds", "round-#{round_n}")
      end
    end

    def self.index_path(base_dir = DEFAULT_BASE_DIR)
      File.join(base_dir, SESSIONS_DIRNAME, INDEX_FILENAME)
    end

    # v0.16.1 原子写：同目录临时文件 + rename（POSIX 同文件系统内 rename 原子），
    # 崩溃/并发交错不再留下半截 JSON（损坏重建仍保留作最后防线）
    def self.atomic_write(path, content)
      tmp = "#{path}.tmp-#{Process.pid}-#{rand(1000)}"
      File.write(tmp, content)
      File.rename(tmp, path)
    rescue StandardError
      File.delete(tmp) if tmp && File.exist?(tmp)
      raise
    end

    # 索引读-改-写全程持 flock（防并发丢更新 / default 抖动）；
    # 文件系统不支持锁（ENOSYS/ENOTSUP 等）时降级为无锁继续，不阻断主流程
    def self.with_index_lock(base_dir = DEFAULT_BASE_DIR)
      lock_path = File.join(base_dir, SESSIONS_DIRNAME, ".index.lock")
      FileUtils.mkdir_p(File.dirname(lock_path))
      File.open(lock_path, "w") do |lf|
        begin
          lf.flock(File::LOCK_EX)
        rescue StandardError
          # 无锁继续
        end
        begin
          yield
        ensure
          begin
            lf.flock(File::LOCK_UN)
          rescue StandardError
          end
        end
      end
    end

    def self.blank_index
      { "version" => INDEX_VERSION, "sessions" => [], "default" => nil }
    end

    # 索引条目（全程 string key）：data 缺 file_key/node_id 时从路径名反推
    # （覆盖「手工建会话文件 / --node 无 URL 初始化」时 schema 字段未填的情况）
    def self.index_entry(data, path)
      fk = data["file_key"].to_s
      nid = data["node_id"]
      if fk.empty? || nid.nil?
        dfk, dnid = identity_from_path(path)
        fk = dfk if fk.empty?
        nid = dnid if nid.nil?
      end
      { "path" => path.to_s, "file_key" => fk, "node_id" => nid,
        "url" => data["url"], "goal" => data["goal"],
        "phase" => data["phase"] || "brief", "updated_at" => data["updated_at"] }
    end

    # 从 <file_key>__<node-safe>.json 文件名反推身份
    def self.identity_from_path(path)
      stem = File.basename(path.to_s, ".json")
      fk, node = stem.split("__", 2)
      [fk.to_s.empty? ? nil : fk,
       (node.nil? || node == "file") ? nil : node.tr("-", ":")]
    end

    # 读索引：不存在 → nil；损坏 → 备份 index.json.corrupt-<ts> 后按 sessions/ 目录扫描重建
    # （绝不静默丢：重建尽量找回既有条目，单文件损坏跳过留给会话级容错处理）
    def self.index_load(base_dir = DEFAULT_BASE_DIR)
      ip = index_path(base_dir)
      return nil unless File.exist?(ip)

      begin
        data = JSON.parse(File.read(ip))
        raise JSON::ParserError, "索引顶层不是对象" unless data.is_a?(Hash)
        data["version"] ||= INDEX_VERSION
        data["sessions"] = Array(data["sessions"]).select { |s| s.is_a?(Hash) && !s["path"].to_s.empty? }
        data["default"] = nil if data["default"].to_s.empty?
        data
      rescue JSON::ParserError => e
        backup = "#{ip}.corrupt-#{Time.now.strftime('%Y%m%d-%H%M%S')}"
        begin
          File.rename(ip, backup)
        rescue StandardError
          backup = nil
        end
        warn "figma-bridge: sessions 索引损坏（#{e.message}）" \
             "#{backup ? "，已备份为 #{File.basename(backup)}" : ''}，按 sessions/ 目录重建"
        rebuilt = rebuild_index(base_dir)
        index_write(rebuilt, base_dir)
        rebuilt
      end
    end

    # 按 sessions/*.json 重建索引：default 取 updated_at 最新的一条
    def self.rebuild_index(base_dir = DEFAULT_BASE_DIR)
      idx = blank_index
      Dir.glob(File.join(base_dir, SESSIONS_DIRNAME, "*.json")).sort.each do |f|
        next if File.basename(f) == INDEX_FILENAME
        begin
          data = JSON.parse(File.read(f))
          next unless data.is_a?(Hash)
        rescue StandardError
          next
        end
        idx["sessions"] << index_entry(data, f)
      end
      newest = idx["sessions"].max_by { |s| s["updated_at"].to_s }
      idx["default"] = newest && newest["path"]
      idx
    end

    # 登记/更新索引条目（phase/updated_at/goal 同步）；首条会话自动成为 default，
    # default 指向的文件已不在列表时顺延给最新一条
    def self.index_upsert!(data, base_dir = DEFAULT_BASE_DIR)
      path = data["path"].to_s
      return nil if path.empty?

      with_index_lock(base_dir) do
        idx = index_load(base_dir) || blank_index
        entry = index_entry(data, path)
        old = idx["sessions"].find { |s| s["path"] == path }
        if old
          old.merge!(entry)
        else
          idx["sessions"] << entry
        end
        if idx["default"].nil? || !idx["sessions"].any? { |s| s["path"] == idx["default"] }
          idx["default"] = path
        end
        index_write(idx, base_dir)
        idx
      end
    end

    # 移除索引条目（--reset 归档时清登记）；default 被移除时顺延给最新一条
    def self.index_remove!(path, base_dir = DEFAULT_BASE_DIR)
      with_index_lock(base_dir) do
        idx = index_load(base_dir)
        next nil unless idx

        path = path.to_s
        next idx unless idx["sessions"].any? { |s| s["path"] == path }

        idx["sessions"] = idx["sessions"].reject { |s| s["path"] == path }
        if idx["default"] == path
          newest = idx["sessions"].max_by { |s| s["updated_at"].to_s }
          idx["default"] = newest && newest["path"]
        end
        index_write(idx, base_dir)
        idx
      end
    end

    def self.index_write(idx, base_dir = DEFAULT_BASE_DIR)
      ip = index_path(base_dir)
      FileUtils.mkdir_p(File.dirname(ip))
      atomic_write(ip, JSON.pretty_generate(idx))
      idx
    end

    # default 条目：索引 default 字段指向的，缺失/失效时退回第一条（无索引 → nil）
    def self.default_entry(idx)
      return nil unless idx
      sessions = Array(idx["sessions"])
      sessions.find { |s| s["path"] == idx["default"].to_s } || sessions.first
    end

    # 解析「当前会话」路径（七级优先级，命中即返回；全落空 → nil 由命令层给引导）：
    #   ① --session 显式路径 ② url 解析 file_key+node_id 精确命中索引
    #   ③ --node=1-2（多条同 node 时配合索引唯一 file_key 或 default 的 file_key 收窄）
    #   ④ 索引只有一条 → 用它 ⑤ 多条 → default 指向的（stderr 列候选并提示 --node）
    #   ⑥ 无索引但 legacy session.json 存在 → 返回它（warn 建议 state --migrate）
    #   ⑦ 都没有 → nil
    # quiet: true 抑制 ⑤⑥ 的 stderr 提示（--all 内部探测当前命中时用）。
    # v0.16.1 溯源版：返回 {path:, resolved_by:, candidates:}——
    # resolved_by ∈ explicit/url/node/sole/default/newest/legacy/none；
    # candidates 为索引全部条目摘要（≥2 条时给出），让结构化输出自己说明"是否精确命中"，
    # 弱模型不读 stderr 也能据此停下来问用户或补 --node。resolve() 保持原签名兼容。
    def self.resolve_info(explicit: nil, url: nil, node: nil, base_dir: DEFAULT_BASE_DIR, quiet: false)
      e = explicit.to_s
      return { path: e, resolved_by: "explicit", candidates: [] } unless e.empty?

      idx = index_load(base_dir)
      sessions = idx ? Array(idx["sessions"]) : []
      cands = sessions.map { |s| s.slice("path", "file_key", "node_id", "goal", "phase", "updated_at") }

      # ② URL 精确命中（非法链接容忍，继续兜底）
      if url && !url.to_s.empty?
        begin
          p = RubyFigmaBridge.parse_figma_url(url.to_s)
          hit = sessions.find { |s| s["file_key"] == p.file_key && s["node_id"] == p.node_id }
          return { path: hit["path"], resolved_by: "url", candidates: cands } if hit
        rescue StandardError
          # 非 Figma 链接：不阻断解析链
        end
      end

      # ③ --node 选择（"1-2" 与 "1:2" 等价）
      n = normalize_node(node)
      if n
        hits = sessions.select { |s| s["node_id"] == n }
        if hits.size > 1
          fks = sessions.map { |s| s["file_key"] }.uniq
          fk = fks.size == 1 ? fks.first : default_entry(idx)&.[]("file_key")
          narrowed = hits.select { |s| s["file_key"] == fk }
          hits = narrowed unless narrowed.empty?
        end
        return { path: hits.first["path"], resolved_by: "node", candidates: cands } if hits.size == 1
      end

      # ④ 索引只有一条
      return { path: sessions.first["path"], resolved_by: "sole", candidates: cands } if sessions.size == 1

      # ⑤ 多条：default 指向的，缺失/失效退回 updated_at 最新；warn 列候选
      if sessions.size > 1
        by = "default"
        cur = sessions.find { |s| s["path"] == idx["default"].to_s }
        if cur.nil?
          cur = sessions.max_by { |s| s["updated_at"].to_s }
          by = "newest"
        end
        unless quiet
          warn "figma-bridge: 索引里有 #{sessions.size} 个会话，当前命中 " \
               "#{cur["node_id"] || "(无节点)"}（#{cur["goal"] || "无目标"}）；用 --node=1-2 选择其它:"
          sessions.each { |s| warn "  - #{s["node_id"] || "(无节点)"} #{s["goal"]} [#{s["phase"]}]" }
        end
        return { path: cur["path"], resolved_by: by, candidates: cands }
      end

      # ⑥ legacy 单文件兜底（未迁移只 warn 一次，行为不变）
      legacy = File.join(base_dir, "session.json")
      if File.exist?(legacy)
        warn "figma-bridge: 使用旧版单文件会话 #{legacy}（未入索引），" \
             "建议 figma-bridge state --migrate=true 升级为多节点会话" unless quiet
        return { path: legacy, resolved_by: "legacy", candidates: [] }
      end

      # ⑦ 都没有
      { path: nil, resolved_by: "none", candidates: [] }
    end

    def self.resolve(explicit: nil, url: nil, node: nil, base_dir: DEFAULT_BASE_DIR, quiet: false)
      resolve_info(explicit: explicit, url: url, node: node, base_dir: base_dir, quiet: quiet)[:path]
    end

    # 初始化类动作（state --init / brief --session=true）的目标路径：
    # url 可解析 → sessions/<file_key>__<node-safe>.json；只有 --node → 命中既有会话，
    # 否则用 default 会话的 file_key 新建；都推不出 file_key → 退回 legacy 单文件路径（旧行为）。
    def self.new_session_path(base_dir = DEFAULT_BASE_DIR, url: nil, node: nil)
      fk = nil
      nid = nil
      if url && !url.to_s.empty?
        begin
          p = RubyFigmaBridge.parse_figma_url(url.to_s)
          fk = p.file_key
          nid = p.node_id
        rescue StandardError
          # 非法 URL 容忍：同现有 --init 行为
        end
      end
      n = normalize_node(node)
      nid = n if n
      return session_path(base_dir, fk, nid) if fk

      if n
        idx = index_load(base_dir)
        hits = idx ? Array(idx["sessions"]).select { |s| s["node_id"] == n } : []
        return hits.first["path"] if hits.size == 1
        d = default_entry(idx)
        return session_path(base_dir, d["file_key"], n) if d && !d["file_key"].to_s.empty?
      end
      File.join(base_dir, "session.json")
    end

    # 迁移 legacy session.json → sessions/ 新布局并登记索引：
    # 原文件重命名 .migrated-<ts>（不删除）；幂等——无 legacy 文件时返回 nil。
    # 目标已存在（同名节点会话）→ 保留既有会话，legacy 仍归档，warn 不覆盖。
    def self.migrate!(base_dir = DEFAULT_BASE_DIR)
      legacy = File.join(base_dir, "session.json")
      return nil unless File.exist?(legacy)

      st = load(legacy) # 损坏时抛 CorruptSessionError（已备份），绝不带病迁移
      data = st.data
      fk = data["file_key"]
      nid = data["node_id"]
      if fk.to_s.empty?
        begin
          p = RubyFigmaBridge.parse_figma_url(data["url"].to_s)
          fk = p.file_key
          nid ||= p.node_id
        rescue StandardError
          # 无 file_key：以 unknown 命名迁入，不阻断迁移
        end
      end
      target = session_path(base_dir, fk, nid)
      backup = "#{legacy}.migrated-#{Time.now.strftime('%Y%m%d-%H%M%S')}"
      if File.exist?(target)
        warn "figma-bridge: 目标会话已存在 #{target}，保留既有会话；legacy 已归档为 #{File.basename(backup)}"
        File.rename(legacy, backup)
        # 索引以目标文件为准登记（不用 legacy 数据覆盖同名条目的 goal/phase）
        begin
          tdata = JSON.parse(File.read(target))
          tdata = {} unless tdata.is_a?(Hash)
        rescue StandardError
          tdata = {}
        end
        index_upsert!(tdata.merge("path" => target), base_dir)
        return target
      end
      FileUtils.mkdir_p(File.dirname(target))
      atomic_write(target, JSON.pretty_generate(data))
      File.rename(legacy, backup)
      index_upsert!(data.merge("path" => target), base_dir)
      target
    end

    # 完整 schema（string key）。versions_saved 由存档动作（version 命令/手工）追加。
    def self.blank_data
      {
        "file_key" => nil,
        "node_id" => nil,
        "url" => nil,
        "goal" => nil,
        "phase" => "brief",
        "updated_at" => nil,
        "rounds" => [],
        "round_counter" => 0,
        "open_regions" => [],
        "last_diff" => nil,
        "last_design_png" => nil,
        "versions_saved" => [],
        "journal_memory" => { "goal" => nil, "progress" => [], "todos" => [] }
      }
    end

    def initialize(data, path = DEFAULT_PATH)
      @data = data
      @path = path
      # 容忍缺字段的旧文件/手工文件
      @data["rounds"] ||= []
      @data["round_counter"] ||= 0
      @data["open_regions"] ||= []
      @data["versions_saved"] ||= []
      @data["journal_memory"] ||= { "goal" => nil, "progress" => [], "todos" => [] }
      @data["journal_memory"]["progress"] ||= []
      @data["journal_memory"]["todos"] ||= []
    end

    def apply_url(url)
      return if url.nil? || url.to_s.empty?
      @data["url"] = url.to_s
      begin
        p = RubyFigmaBridge.parse_figma_url(url.to_s)
        @data["file_key"] = p.file_key
        @data["node_id"] = p.node_id
      rescue StandardError
        # 非标准链接：保留 url 原文即可
      end
    end

    # 有效轮次数（不含 journal_ref 折叠标记）
    def rounds_count
      @data["rounds"].count { |r| !r["journal_ref"] }
    end

    # ---- 变更器（自动 save）----

    # 追加一轮记录；超过 keep 时触发 journal 压缩
    def record(command:, summary:, metrics: {})
      @data["round_counter"] = (@data["round_counter"] || 0) + 1
      @data["rounds"] << {
        "ts" => now_iso,
        "n" => @data["round_counter"],
        "command" => command.to_s,
        "summary" => summary.to_s,
        "metrics" => deep_stringify(metrics || {})
      }
      compact_journal!
      save
      self
    end

    # diff_result 可使用 symbol 或 string key；非法指标不得落盘为 pass/fail 验收状态。
    def update_diff(diff_result, design: nil, pass_threshold: PASS_PCT_THRESHOLD)
      r = diff_result || {}
      pct = Metric.percentage(r, :mismatch_pct)
      raise ArgumentError, "mismatch_pct 必须是 0–100 的有限数值，拒绝更新 diff 验收状态" unless pct
      threshold = Metric.percentage({ value: pass_threshold }, :value)
      raise ArgumentError, "pass_threshold 必须是 0–100 的有限数值" unless threshold
      @data["last_diff"] = {
        "mismatch_pct" => pct,
        "threshold" => pick(r, :threshold, "threshold"),
        "metric" => pick(r, :metric, "metric"),
        "driver" => pick(r, :driver, "driver"),
        "diff_image" => pick(r, :diff_image, "diff_image"),
        "pass" => pct.to_f <= threshold.to_f
      }
      @data["last_design_png"] = design.to_s if design && !design.to_s.empty?
      save
      self
    end

    # open_regions 存 v0.14 区域对象（deep_stringify 后持久化），并同步刷新 journal todos
    def update_regions(regions)
      @data["open_regions"] = deep_stringify(Array(regions))
      refresh_todos
      save
      self
    end

    def set_phase(phase)
      ph = phase.to_s
      unless PHASES.include?(ph)
        raise ArgumentError, "未知 phase: #{ph}（合法: #{PHASES.join(' → ')}）"
      end
      @data["phase"] = ph
      save
      self
    end

    # versions_saved 字段写入通道（version 存档动作可调用）
    def note_version(description)
      @data["versions_saved"] << { "ts" => now_iso, "description" => description.to_s }
      save
      self
    end

    # ---- journal 压缩（OpenHands condenser 的规则化变体，纯 Ruby 无 LLM）----
    # rounds 超 keep 条时：最旧条目折叠进 journal_memory.progress
    #   （每行「round N: 命令 关键指标」，如 "round 3: diff mismatch 2.1% pass"）；
    # todos 由 open_regions 的 likely_cause 去重生成；goal 始终保留 init 首条（不在此改写）；
    # 折叠后 rounds 只留一条 journal_ref 标记 + 最近 keep 条。
    def compact_journal!(keep: DEFAULT_KEEP)
      rounds = @data["rounds"]
      markers, real = rounds.partition { |r| r["journal_ref"] }
      return self if real.size <= keep

      fold_count = real.size - keep
      fold = real[0, fold_count]
      recent = real[fold_count..-1]
      fold.each { |r| @data["journal_memory"]["progress"] << progress_line(r) }

      total = fold.size + markers.sum { |m| m["folded_rounds"].to_i }
      marker = {
        "ts" => now_iso,
        "journal_ref" => true,
        "folded_rounds" => total,
        "summary" => "前 #{total} 轮已折叠进 journal_memory.progress"
      }
      @data["rounds"] = [marker] + recent
      refresh_todos
      self
    end

    # 落盘：自动建目录（.ruby-figma-bridge/ 不存在时 mkdir_p）；
    # sessions/ 布局下同步登记索引，legacy 路径不动索引（旧行为逐字节不变）
    def save
      dir = File.dirname(@path)
      FileUtils.mkdir_p(dir) unless dir.empty? || dir == "."
      @data["updated_at"] = now_iso
      self.class.atomic_write(@path, JSON.pretty_generate(@data))
      auto_index(dir)
      self
    end

    private

    # v0.16.0：路径在 <base>/sessions/ 下 → 自动 index_upsert!（phase/updated_at/goal 同步）；
    # 索引写失败只 warn，不阻断会话主体落盘
    def auto_index(dir)
      return unless File.basename(dir) == SESSIONS_DIRNAME
      self.class.index_upsert!(@data.merge("path" => @path), File.dirname(dir))
    rescue StandardError => e
      warn "figma-bridge: 会话索引更新失败（session 文件本身已写入）: #{e.message}"
    end

    def now_iso
      Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ")
    end

    def pick(hash, *keys)
      keys.each { |k| return hash[k] if hash.key?(k) }
      nil
    end

    # 折叠行：round N: 命令 + 关键指标（无 metrics 时退回 summary）
    def progress_line(r)
      digest = metrics_digest(r["metrics"])
      digest = r["summary"].to_s if digest.empty?
      "round #{r["n"]}: #{r["command"]} #{digest}".strip
    end

    def metrics_digest(m)
      return "" unless m.is_a?(Hash) && !m.empty?
      parts = []
      if m.key?("mismatch_pct")
        parts << "mismatch #{m["mismatch_pct"]}%"
        parts << (m["pass"] ? "pass" : "fail") unless m["pass"].nil?
      end
      m.each do |k, v|
        next if %w[mismatch_pct pass].include?(k)
        parts << "#{k}=#{v}"
      end
      parts.first(4).join(" ")
    end

    # todos 由 open_regions 的 likely_cause 去重生成
    def refresh_todos
      @data["journal_memory"]["todos"] =
        Array(@data["open_regions"]).map { |r| r["likely_cause"] }.compact.uniq
    end

    # symbol key → string key（深层），保证状态文件全程 string key
    def deep_stringify(obj)
      case obj
      when Hash
        obj.each_with_object({}) { |(k, v), h| h[k.to_s] = deep_stringify(v) }
      when Array
        obj.map { |v| deep_stringify(v) }
      else
        obj
      end
    end
  end
end
