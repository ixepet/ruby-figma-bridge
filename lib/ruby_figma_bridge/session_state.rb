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

require "json"
require "fileutils"
require "time"

module RubyFigmaBridge
  class SessionState
    DEFAULT_PATH = File.join(".ruby-figma-bridge", "session.json")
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

    # diff_result 为 PixelDiff.compare 的返回（symbol key）；pass = mismatch_pct ≤ pass_threshold
    def update_diff(diff_result, design: nil, pass_threshold: PASS_PCT_THRESHOLD)
      r = diff_result || {}
      pct = pick(r, :mismatch_pct, "mismatch_pct")
      @data["last_diff"] = {
        "mismatch_pct" => pct,
        "threshold" => pick(r, :threshold, "threshold"),
        "metric" => pick(r, :metric, "metric"),
        "driver" => pick(r, :driver, "driver"),
        "diff_image" => pick(r, :diff_image, "diff_image"),
        "pass" => pct.to_f <= pass_threshold.to_f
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

    # 落盘：自动建目录（.ruby-figma-bridge/ 不存在时 mkdir_p）
    def save
      dir = File.dirname(@path)
      FileUtils.mkdir_p(dir) unless dir.empty? || dir == "."
      @data["updated_at"] = now_iso
      File.write(@path, JSON.pretty_generate(@data))
      self
    end

    private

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
