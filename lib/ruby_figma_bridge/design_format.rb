# lib/ruby_figma_bridge/design_format.rb
# 设计数据省 token 输出（借鉴 Framelink --format=yaml|tree 与 @tmegit 的 CSS 对齐属性名）：
#   - 输入：Figma REST API 的节点树（document / nodes / 单节点均可）
#   - 属性名映射为 CSS 习惯（layoutMode→flexDirection、itemSpacing→gap、cornerRadius→borderRadius…），
#     贴合 LLM 训练分布；Figma 专有元数据（scrollBehavior、constraints 细节等）默认剥离
#   - globalVars 去重：重复出现的样式对象（fills/text style 等）抽到全局表，节点里只留引用
#   - 三种输出：json（默认结构）、yaml（同结构 YAML）、tree（位置编码行 + globalVars 块，最省）
# v0.15.0 上下文预算（借鉴 Aider repo-map：不是塞进去，是排序装预算）：
#   - convert(tree, format:, budget:) 给 budget（近似 token 数）时按重要性排序、超限逐级折叠子树，
#     输出永远装得进弱模型上下文窗口；尾部固定附 folded: 清单（id/name/depth，可按需再 fetch 展开）
#   - 不带 budget 时输出与 v0.13.0 逐字节一致
# 纯 stdlib（psych 随 Ruby 提供），不发网络。

require "json"
require "yaml"

module RubyFigmaBridge
  module DesignFormat
    class Error < StandardError; end

    # Figma REST 属性 → CSS 习惯名（值域转换见 convert_value）
    KEY_MAP = {
      "layoutMode" => "flexDirection",
      "itemSpacing" => "gap",
      "counterAxisSpacing" => "rowGap",
      "paddingLeft" => "paddingLeft",
      "paddingRight" => "paddingRight",
      "paddingTop" => "paddingTop",
      "paddingBottom" => "paddingBottom",
      "primaryAxisAlignItems" => "justifyContent",
      "counterAxisAlignItems" => "alignItems",
      "layoutSizingHorizontal" => "widthSizing",
      "layoutSizingVertical" => "heightSizing",
      "cornerRadius" => "borderRadius",
      "rectangleCornerRadii" => "borderRadius",
      "strokeWeight" => "borderWidth",
      "opacity" => "opacity",
      "characters" => "text",
      "style" => "font",
      "absoluteBoundingBox" => "box"
    }.freeze

    # 枚举值 → CSS 值
    VALUE_MAP = {
      "layoutMode" => { "HORIZONTAL" => "row", "VERTICAL" => "column", "NONE" => nil },
      "primaryAxisAlignItems" => { "MIN" => "flex-start", "CENTER" => "center", "MAX" => "flex-end", "SPACE_BETWEEN" => "space-between" },
      "counterAxisAlignItems" => { "MIN" => "flex-start", "CENTER" => "center", "MAX" => "flex-end", "BASELINE" => "baseline" },
      "layoutSizingHorizontal" => { "FIXED" => "fixed", "HUG" => "hug", "FILL" => "fill" },
      "layoutSizingVertical" => { "FIXED" => "fixed", "HUG" => "hug", "FILL" => "fill" }
    }.freeze

    # 保留的节点属性（其余 Figma 元数据剥离以省 token）
    KEEP_KEYS = %w[
      layoutMode itemSpacing counterAxisSpacing primaryAxisAlignItems counterAxisAlignItems
      layoutSizingHorizontal layoutSizingVertical paddingLeft paddingRight paddingTop paddingBottom
      cornerRadius rectangleCornerRadii strokeWeight opacity effects
      fills strokes characters style fontSize fontFamily fontWeight lineHeightText
      absoluteBoundingBox visible type name id
    ].freeze

    # tree 行内进一步压缩的短键（位置编码：id name type 之后跟 k=v）
    TREE_SHORT = {
      "flexDirection" => "dir", "gap" => "gap", "justifyContent" => "jc", "alignItems" => "ai",
      "borderRadius" => "r", "borderWidth" => "bw", "text" => "text", "font" => "font",
      "box" => "box", "fills" => "fill", "strokes" => "stroke", "opacity" => "op"
    }.freeze

    module_function

    # 入口：tree 为 REST 响应 Hash（含 document / nodes / 或直接节点）；format: json|yaml|tree
    # budget（近似 token 数）非空时启用预算化：
    #   json 返回 Hash（tree/globalVars/budget/folded 元数据），yaml/tree 返回带注释行的文本；
    #   budget 为 nil 时返回字符串，输出与不带 budget 逐字节一致。
    def convert(tree, format: "yaml", budget: nil)
      root = normalize_input(tree)
      dedup = {}
      body = walk(root, dedup, compact: format == "tree")
      return render_plain(body, dedup, format) if budget.nil?
      apply_budget(body, dedup, format, budget)
    end

    # 不带预算的常规渲染（json/yaml 为字符串；也是预算阶段的估算基准）
    def render_plain(body, dedup, format)
      case format.to_s
      when "json" then JSON.pretty_generate(flatten_result(body, dedup))
      when "yaml" then to_yaml(flatten_result(body, dedup))
      when "tree" then render_tree(body, dedup)
      else raise Error, "未知 format: #{format.inspect}（可选 json / yaml / tree）"
      end
    end

    def normalize_input(tree)
      raise Error, "输入必须是 Hash" unless tree.is_a?(Hash)
      if tree["nodes"].is_a?(Hash) # GET /v1/files/:key/nodes 响应
        subs = tree["nodes"].values.map { |v| v["document"] || v }
        return subs.size == 1 ? subs.first : { "type" => "ROOT", "name" => "selection", "children" => subs.compact }
      end
      tree["document"] || tree
    end

    # 递归简化单节点。style 对象进 globalVars 去重（键 = 内容哈希摘要）。
    def walk(node, dedup, compact:)
      return nil unless node.is_a?(Hash)
      out = {}
      out["id"] = node["id"] if node["id"]
      out["name"] = node["name"] if node["name"]
      out["type"] = node["type"] if node["type"]
      KEEP_KEYS.each do |k|
        next if %w[id name type].include?(k)
        v = node[k]
        next if v.nil? || v == false
        mapped = KEY_MAP[k] || k
        cv = convert_value(k, v)
        next if cv.nil?
        cv = intern(cv, dedup) if interned?(k, cv)
        out[mapped] = cv
      end
      kids = Array(node["children"]).map { |c| walk(c, dedup, compact: compact) }.compact
      out["children"] = kids unless kids.empty?
      out
    end

    def convert_value(key, v)
      if key == "absoluteBoundingBox" && v.is_a?(Hash)
        # 只留整数尺寸/坐标，省小数位 token
        { "x" => v["x"]&.round, "y" => v["y"]&.round, "w" => v["width"]&.round, "h" => v["height"]&.round }
      elsif key == "rectangleCornerRadii" && v.is_a?(Array) && v.uniq.size == 1
        v.first.round(2) # 四角一致退化为标量
      elsif VALUE_MAP.key?(key)
        VALUE_MAP[key][v]
      else
        v
      end
    end

    # fills/strokes/effects/font 这类结构重复率极高 → 进 globalVars
    def interned?(key, v)
      %w[fills strokes effects style].include?(key) && (v.is_a?(Array) || v.is_a?(Hash))
    end

    def intern(v, dedup)
      sig = JSON.generate(v)
      key = dedup[sig] ||= "g#{dedup.size + 1}"
      { "$ref" => key }
    end

    def flatten_result(body, dedup)
      globals = dedup.invert.transform_values { |sig| JSON.parse(sig) }
      globals.empty? ? body : { "globalVars" => globals, "tree" => body }
    end

    def to_yaml(obj)
      obj.to_yaml(line_width: -1).sub(/\A---\n/, "")
    end

    # tree 格式：每节点一行 "缩进 id|name|type k=v k=v"，样式走 g 引用
    def render_tree(body, dedup)
      lines = []
      dedup.invert.each do |key, sig|
        lines << "#{key} = #{compact_json(JSON.parse(sig))}"
      end
      lines << "" unless lines.empty?
      render_node(body, 0, lines)
      lines.join("\n") + "\n"
    end

    def render_node(node, depth, lines)
      return unless node
      pad = "  " * depth
      if node["collapsed"] # 预算折叠占位行（见 apply_budget）
        lines << pad + node["collapsed"]
        return
      end
      head = [node["id"], node["name"], node["type"]].compact.join("|")
      attrs = node.reject { |k, _| %w[id name type children].include?(k) }
                  .map { |k, v| "#{TREE_SHORT[k] || k}=#{attr_str(v)}" }
      lines << ([pad + head] + attrs).join(" ")
      Array(node["children"]).each { |c| render_node(c, depth + 1, lines) }
    end

    def attr_str(v)
      case v
      when Hash then v["$ref"] || compact_json(v)
      when Array then compact_json(v)
      else v.to_s
      end
    end

    def compact_json(v)
      JSON.generate(v).gsub(/\s/, "")
    end

    # ---------- v0.15.0 上下文预算（spec/budget_spec.rb） ----------

    # 近似 token 启发式估算（不依赖 tiktoken，按主流 BPE 分布取整口径）：
    #   英文/ASCII ≈ 4 字符/token；CJK（汉字/假名/谚文/全角标点）≈ 1.5 字符/token。
    #   只用于预算判定与元数据报告，不是精确分词计数。
    CJK_RE = /[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}\u3000-\u303F\uFF00-\uFFEF]/

    def estimate_tokens(str)
      s = str.to_s
      cjk = s.scan(CJK_RE).size
      ((s.length - cjk) / 4.0 + cjk / 1.5).ceil
    end

    # 重要性权重（Aider repo-map PageRank 的领域化规则版——设计树不建引用图，用规则打分，
    # 分数越高越先进预算；对应需求「深度浅>深 / 可见内容 / 面积大且在可视区 / 有样式负载 / 交互关键词」）：
    BUDGET_WEIGHTS = {
      depth_penalty: 10,   # 每层扣 10 分：顶层结构是骨架，先留
      text: 60,            # TEXT 类型或含 characters：直接可见内容
      media: 25,           # 图片/矢量类型：视觉内容
      area_max: 30,        # bbox 面积加分：w*h/10000，封顶 30，大块更可能是主内容
      onscreen: 20,        # 可视区（x,y ≥ 0）加分；离屏负坐标通常是草稿/废弃
      style: 15,           # 带 fills/strokes/font/effects 样式负载 > 空容器
      keyword: 25          # 名字含 button/nav/card/title 等交互关键词
    }.freeze
    BUDGET_KEYWORDS = /button|btn|nav|card|title|header|footer|hero|标题|按钮|导航|卡片|头部|底部/i
    BUDGET_MEDIA = %w[IMAGE RECTANGLE ELLIPSE VECTOR LINE STAR POLYGON BOOLEAN_OPERATION].freeze

    # 单节点自身重要性（depth 传 >0 时叠加深度扣分；子树聚合用 depth: 0）
    def importance_score(node, depth: 0)
      w = BUDGET_WEIGHTS
      score = -w[:depth_penalty] * depth
      type = node["type"].to_s
      score += w[:text] if type == "TEXT" || node["text"]
      score += w[:media] if BUDGET_MEDIA.include?(type)
      if node["box"].is_a?(Hash)
        b = node["box"]
        score += [w[:area_max], (b["w"].to_i * b["h"].to_i) / 10_000].min
        score += w[:onscreen] unless b["x"].to_i.negative? || b["y"].to_i.negative?
      end
      score += w[:style] if %w[fills strokes font effects].any? { |k| node.key?(k) }
      score += w[:keyword] if node["name"].to_s.match?(BUDGET_KEYWORDS)
      score
    end

    # 子树重要性 = 自身 + Σ 后代自身分（装着重要内容的容器不该先被折）
    def subtree_score(node)
      importance_score(node) + Array(node["children"]).sum { |c| subtree_score(c) }
    end

    def offscreen?(node)
      b = node["box"]
      b.is_a?(Hash) && (b["x"].to_i.negative? || b["y"].to_i.negative?)
    end

    def count_subtree(node)
      1 + Array(node["children"]).sum { |c| count_subtree(c) }
    end

    # 前序索引 [{node:, parent:, depth:}]，parent 用于在 children 数组里原位替换占位
    def index_nodes(node, depth, acc, parent = nil)
      acc << { node: node, depth: depth, parent: parent }
      Array(node["children"]).each { |c| index_nodes(c, depth + 1, acc, node) }
      acc
    end

    # 把 entry 折叠为一行占位 "[collapsed: 名称 id, N nodes]"（保留父引用 id/name），记入 folded 清单。
    # v0.17.0 返回撤销记录 [parent, index, original_node, folded_size_before]（批量探测回退用）
    def fold!(entry, folded)
      node = entry[:node]
      label = "[collapsed: #{[node["name"], node["id"]].compact.join(" ")}, #{count_subtree(node)} nodes]"
      placeholder = { "id" => node["id"], "name" => node["name"], "collapsed" => label }
      parent = entry[:parent]
      idx = nil
      if parent["children"].is_a?(Array) && (i = parent["children"].index(node))
        idx = i
        parent["children"][i] = placeholder
      end
      folded << { "id" => node["id"], "name" => node["name"], "depth" => entry[:depth] }
      [parent, idx, node, folded.size]
    end

    # 撤销单条折叠记录（restore 需按 fold 逆序调用；fsize=折叠后 folded 长度，本条在 fsize-1）
    def restore!(undo, folded)
      parent, idx, original, fsize = undo
      parent["children"][idx] = original if idx && parent["children"].is_a?(Array)
      folded.slice!((fsize - 1)..-1) if folded.size >= fsize
    end

    # 连续 ≥3 个折叠占位合并为一行（否则占位行自身会把预算吃回去——实测 30 个离屏
    # 兄弟节点逐行折叠反而超预算）。id/name 保留首个，完整清单在 folded 区块/JSON folded 数组。
    def merge_placeholder_runs!(node)
      kids = node["children"]
      return unless kids.is_a?(Array)
      i = 0
      while i < kids.size
        if kids[i].is_a?(Hash) && kids[i]["collapsed"]
          j = i
          j += 1 while j < kids.size && kids[j].is_a?(Hash) && kids[j]["collapsed"]
          run = kids[i...j]
          if run.size >= 3
            first = run.first
            total = run.sum { |p| p["nodes"] || 1 }
            kids[i, run.size] = [{ "id" => first["id"], "name" => "#{run.size} folded", "collapsed" =>
              "[collapsed: #{run.size} nodes × #{total} total, from #{[first["name"], first["id"]].compact.join(" ")}]",
              "nodes" => total }]
            i += 1
          else
            i = j
          end
        else
          i += 1
        end
      end
      kids.each { |c| merge_placeholder_runs!(c) if c.is_a?(Hash) && !c["collapsed"] }
      node
    end

    # 折叠后 globalVars 里可能已无引用，剪掉避免白占预算
    def prune_globals!(body, dedup)
      return if dedup.empty?
      used = collect_refs(body, [])
      dedup.reject! { |_sig, key| !used.include?(key) }
    end

    def collect_refs(obj, acc)
      case obj
      when Hash
        acc << obj["$ref"] if obj["$ref"].is_a?(String)
        obj.each_value { |v| collect_refs(v, acc) }
      when Array
        obj.each { |v| collect_refs(v, acc) }
      end
      acc
    end

    # 超限判定。prune:false 供 v0.17.0 探测/二分使用（避免剪枝副作用与撤销重放互踩，
    # 估算偏保守——未引用全局计入 token 可能多折几个，最终 finish_budget 统一剪枝只会更小）。
    def over_budget?(body, dedup, format, limit, prune: true)
      prune_globals!(body, dedup) if prune
      estimate_tokens(render_plain(body, dedup, format)) > limit
    end

    # 装预算主流程：先完整输出；超限则按序降级——
    #   ① collapse_offscreen：离屏子树（负坐标）整支折叠
    #   ② collapse_deep：深层子树按 [最深、子树分最低] 逐个折叠，装得下即停
    #   ③ skeleton：仍超限则只保留 top 层骨架（root + 深度 1），更深层全折
    # 尾部固定附 folded 清单；返回：json → Hash，yaml/tree → 带 "# budget: …" 注释行的文本。
    # 注意：预算判定作用于树体；json 的 folded 数组是机器可读的完整清单（供反向 fetch），
    # 计入 estimated_tokens 后总量可能如实超限——要严格装预算请用 tree/yaml。
    def apply_budget(body, dedup, format, budget)
      limit = begin
        Integer(budget)
      rescue ArgumentError, TypeError
        raise Error, "budget 需为正整数 token 数: #{budget.inspect}"
      end
      raise Error, "budget 需为正整数 token 数: #{budget.inspect}" if limit <= 0

      folded = []
      strategy = "full"

      if over_budget?(body, dedup, format, limit)
        strategy = "collapse_offscreen"
        # 前序 find 先命中最浅的离屏节点，折完其后代已脱离树，天然只折顶层离屏子树
        while (e = index_nodes(body, 0, []).find { |x| x[:depth] > 0 && offscreen?(x[:node]) })
          fold!(e, folded)
        end
        merge_placeholder_runs!(body)
        # 探测阶段统一 prune:false，这里对最终树做一次真剪枝再判超限
        prune_globals!(body, dedup)
      end

      if over_budget?(body, dedup, format, limit)
        strategy = "collapse_deep"
        # v0.17.0 指数批探测 + 批内二分：整树重渲染从 O(折叠数) 降到 O(log 折叠数)。
        # 探测与二分一律 prune:false（剪枝延后到 finish_budget，撤销重放才安全）；
        # 结果与旧版"逐个折到装得下"一致（二分找回恰好装下的最少折叠数）。
        step = 1
        fit_batch = nil
        loop do
          batch = []
          step.times do
            cands = index_nodes(body, 0, []).select { |x| x[:depth] > 0 && x[:node]["children"].is_a?(Array) && !x[:node]["collapsed"] }
            worst = cands.min_by { |x| [-x[:depth], subtree_score(x[:node])] }
            break unless worst
            batch << [worst, fold!(worst, folded)]
          end
          break if batch.empty?
          if !over_budget?(body, dedup, format, limit, prune: false)
            fit_batch = batch
            break
          end
          step *= 2
        end
        if fit_batch
          fit_batch.reverse_each { |(_, undo)| restore!(undo, folded) } # 整批回退
          lo = 0
          hi = fit_batch.size
          while lo < hi
            mid = (lo + hi) / 2
            trial = fit_batch.first(mid).map { |(e, _)| fold!(e, folded) }
            ok = !over_budget?(body, dedup, format, limit, prune: false)
            trial.reverse_each { |u| restore!(u, folded) }
            if ok then hi = mid else lo = mid + 1 end
          end
          fit_batch.first(lo).each { |(e, _)| fold!(e, folded) }
          merge_placeholder_runs!(body)
        end
      end

      if over_budget?(body, dedup, format, limit)
        strategy = "skeleton"
        while (e = index_nodes(body, 0, []).select { |x| x[:depth] >= 2 }.max_by { |x| x[:depth] })
          fold!(e, folded)
        end
        merge_placeholder_runs!(body)
      end

      finish_budget(body, dedup, format, limit, folded, strategy)
    end

    def budget_comment(est, limit, n, strategy)
      "# budget: #{est}/#{limit} tokens, folded #{n} nodes (#{strategy})"
    end

    # yaml/tree 文本前置注释行；估算两遍让注释里的数字与实际输出一致
    def with_budget_comment(text, limit, n, strategy)
      est = estimate_tokens("#{budget_comment(0, limit, n, strategy)}\n#{text}")
      est = estimate_tokens("#{budget_comment(est, limit, n, strategy)}\n#{text}")
      "#{budget_comment(est, limit, n, strategy)}\n#{text}"
    end

    # folded 清单：≤8 条逐行（含 name，方便人读）；更多时压成单行只留 id（id 齐全可反向 fetch，
    # 逐行 × 数十条会把预算吃回去）。JSON/yaml 的 folded 数组始终完整。
    def folded_block_tree(folded)
      return "folded: (none)\n" if folded.empty?
      if folded.size > 8
        "folded: #{folded.size} nodes → #{folded.map { |f| f["id"] }.join(",")}\n"
      else
        "folded:\n" + folded.map { |f| "  #{[f["id"], f["name"]].compact.join("|")} depth=#{f["depth"]}\n" }.join
      end
    end

    def finish_budget(body, dedup, format, limit, folded, strategy)
      prune_globals!(body, dedup) # v0.17.0：探测期不剪枝，输出前统一剪一次
      globals = dedup.invert.transform_values { |sig| JSON.parse(sig) }
      n = folded.size
      case format.to_s
      when "json"
        result = (globals.empty? ? {} : { "globalVars" => globals })
                 .merge("tree" => body, "budget" => { "limit" => limit, "estimated_tokens" => 0,
                                                      "folded_count" => n, "strategy" => strategy },
                        "folded" => folded)
        meta = result["budget"]
        meta["estimated_tokens"] = estimate_tokens(JSON.pretty_generate(result))
        meta["estimated_tokens"] = estimate_tokens(JSON.pretty_generate(result))
        result
      when "yaml"
        doc = (globals.empty? ? {} : { "globalVars" => globals })
              .merge("tree" => body, "folded" => folded)
        with_budget_comment(to_yaml(doc), limit, n, strategy)
      when "tree"
        with_budget_comment(render_tree(body, dedup) + folded_block_tree(folded), limit, n, strategy)
      else
        raise Error, "未知 format: #{format.inspect}（可选 json / yaml / tree）"
      end
    end
  end
end
