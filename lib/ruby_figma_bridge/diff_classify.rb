# lib/ruby_figma_bridge/diff_classify.rb
# v0.14.0 区域化感知（第二步，像素→文字归因的核心）：对 DiffRegions 切出的每个区域，
# 用两条驱动共用的 0xRRGGBBAA 像素数组判定差异类型，并给出量化细节：
#   missing / extra  一方≈黑底背景、另一方有实质内容 → details 给两侧平均亮度
#   offset           ±max_shift 位移搜索，位移后差异 < 位移前 40% → details 给 {dx:, dy:}
#   color            结构吻合（亮度相关高）但平均 RGB 偏移大 → details 给 {from:, to:} 均色
#   text_edge        mismatch 集中在细边缘结构 → 字体/字重/行高/抗锯齿差异
#   unknown          兜底（保留"人工看热力图"文案）
# 判定优先级：missing/extra → offset → color → text_edge → unknown，短路返回。
# 实现细节：平移色块会被连通域切成两侧边缘带（中间重叠区无 mismatch），只看亮度会把
# offset 误判成 missing+extra，因此 missing/extra 候选必须先通过位移检验（能平移对齐 → offset）。
# threshold/metric 与驱动 mismatch 口径一致
# （bandmean 0-255 严格大于 / perceptual pixelmatch 0-1 YIQ）。
# 性能护栏：位移搜索两阶段防爆——粗筛（stride 4 采样、窗口面积上限 160k）全网格 ±max_shift
# 提前终止，仅对通过 40% 线的候选做精验（stride 1/2，采样 ≤10k）；
# 大 bbox 统计扫描按面积放大步长。总开销远小于逐像素比对本身。
# 已知取舍：画布已黑底 flatten，"背景"按低亮度判定，深色元素落在浅色底上
# 会退化为 color/unknown；perceptual 位移搜索省略 pixelmatch 抗锯齿检测
# （AA 边缘会计入评分，但平移搜索对少量边缘噪声不敏感）。

module RubyFigmaBridge
  module DiffClassify
    BG_LUM = 12.0            # 区域平均亮度低于此 ≈ 黑底背景
    BG_STD = 16.0            # 背景侧亮度标准差需足够小（平坦），防深色纹理误判缺失
    CONTENT_LUM = 40.0       # 内容侧平均亮度高于此才算"有实质内容"
    STRIDE_TRIGGER = 10_000    # 位移搜索精验窗口面积超过此值 → stride 2 采样
    STAGE_A_MAX_AREA = 160_000 # 粗筛窗口面积上限（stride 4 下采样 ≤10k，超限取 bbox 中心窗口）
    VERIFY_TOP = 8             # 阶段 B 精确复核的候选位移上限
    OFFSET_GAIN = 0.4        # 位移后 mismatch < 位移前 40% 才判 offset
    OFFSET_MIN_BASE = 8      # 基线 mismatch 太少不值得做位移搜索
    MAX_SHIFT = 12           # 位移搜索半径默认值
    COLOR_DIST_MIN = 24.0    # 两侧平均 RGB 欧氏距离阈值（0-255 量纲）
    CORR_MIN = 0.85          # color 判定要求的灰度亮度相关
    EDGE_DENSITY_MAX = 0.5   # text_edge：bbox 内 mismatch 密度上限（细结构=稀疏）
    THIN_RATIO_MIN = 0.6     # text_edge：非实心内部像素占比下限（边缘状分布）

    module_function

    # region: DiffRegions.extract 的一项（bbox: {x:,y:,w:,h:}）。
    # 返回 region 的增强副本：kind / likely_cause / suggested_recipe / details / mismatch_pct，
    # 字段名与 DiffAttribution.analyze 的消费格式一致（symbol key）。
    def classify(design_px, render_px, w, h, region, threshold: 8, metric: "bandmean", max_shift: MAX_SHIFT)
      bb = region[:bbox] || {}
      x0 = bb[:x].to_i.clamp(0, [w - 1, 0].max)
      y0 = bb[:y].to_i.clamp(0, [h - 1, 0].max)
      x1 = [x0 + bb[:w].to_i, w].min
      y1 = [y0 + bb[:h].to_i, h].min
      return finalize(region, "unknown", "无法自动判定差异类型，需人工查看该区域热力图（红/黄=差异）", nil, {}) if x1 <= x0 || y1 <= y0

      st = region_stats(design_px, render_px, w, h, x0, y0, x1, y1, threshold, metric)
      pct = (st[:mismatch].to_f / (st[:gw] * st[:gh]) * 100.0).round(1)
      min_side = [x1 - x0, y1 - y0].min

      # 1) missing / extra：一侧≈黑底背景、另一侧有实质内容。
      #    注意：平移色块会被连通域切成"设计侧带 + 渲染侧带"两个区域（中间重叠区无 mismatch，
      #    merge_gap 合不上），单看亮度会误判成 missing+extra，故候选必须先过位移检验：
      #    位移能解释该区域 → 判 offset，否则才落 missing/extra。
      #    另加实心度门槛（bbox 最小边 ≥2、mismatch ≥36）：1px 细条是描边/边缘差异而非元素增删。
      solid_enough = min_side >= 2 && st[:mismatch] >= 36
      missing_p = solid_enough && st[:lum_r] <= BG_LUM && st[:std_r] <= BG_STD && st[:lum_d] >= CONTENT_LUM
      extra_p = solid_enough && st[:lum_d] <= BG_LUM && st[:std_d] <= BG_STD && st[:lum_r] >= CONTENT_LUM

      # 2) offset：bbox 中心窗口（外扩 ±max_shift 提供上下文）内位移搜索
      sh = shift_search(design_px, render_px, w, h, x0, y0, x1, y1, threshold, metric, max_shift)
      if sh
        dx, dy = sh
        return finalize(region, "offset", offset_cause(dx, dy), "move", { dx: dx, dy: dy }, pct)
      end

      # 2b) v0.16.2 offset+color 组合探针：位移+变色叠加时，颜色敏感匹配解释不了位移
      # （平移对齐后仍有满区色差 → 过不了 40% 线），此前一路退化到 unknown。
      # 改用亮度对齐找位移，再在平移后的重叠区比色：色差大 → offset+color（move+set_fill）；
      # 色差小（边缘/AA 噪声导致颜色敏感版失败）→ 仍报 offset。
      sh2 = shift_search(design_px, render_px, w, h, x0, y0, x1, y1, threshold, metric, max_shift, mode: :lum)
      if sh2
        dx, dy = sh2
        col = overlap_color_stats(design_px, render_px, w, h, x0, y0, x1, y1, dx, dy)
        if col && col[:dist] >= COLOR_DIST_MIN
          return finalize(region, "offset+color",
                          "#{offset_cause(dx, dy).split("，").first}且颜色不符：当前均色 #{col[:from]}，目标 #{col[:to]}（色差 #{col[:dist]}），检查定位与色值",
                          "move+set_fill",
                          { dx: dx, dy: dy, from: col[:from], to: col[:to], dist: col[:dist] }, pct)
        end
        return finalize(region, "offset", offset_cause(dx, dy), "move", { dx: dx, dy: dy }, pct)
      end

      if missing_p
        # v0.15.1：像素侧推不出该创建什么节点，recipe 语义为 flag_manual（人工通道），不再是 add_node
        return finalize(region, "missing",
                        "元素缺失：设计图该区域有内容（平均亮度 #{st[:lum_d].round(1)}），渲染图接近背景（#{st[:lum_r].round(1)}），检查节点是否被删除/隐藏、尺寸为 0 或 overflow 裁剪",
                        "flag_manual", { design_lum: st[:lum_d].round(1), render_lum: st[:lum_r].round(1) }, pct)
      end
      if extra_p
        return finalize(region, "extra",
                        "多余元素：渲染图该区域有内容（平均亮度 #{st[:lum_r].round(1)}），设计图为背景（#{st[:lum_d].round(1)}），检查实现中多余的节点/边框/背景色",
                        "remove_node", { design_lum: st[:lum_d].round(1), render_lum: st[:lum_r].round(1) }, pct)
      end

      # 3) color：结构吻合（亮度相关高）但平均 RGB 偏移大。
      #    细边缘区域（thin_ratio ≥ 0.85）不算换色——那是描边/字重/AA 信号，留给 text_edge。
      dist = Math.sqrt((st[:dr] - st[:rr])**2 + (st[:dg] - st[:rg])**2 + (st[:db] - st[:rb])**2)
      if dist >= COLOR_DIST_MIN && st[:corr] >= CORR_MIN && st[:thin_ratio] < 0.85
        from = hex(st[:rr], st[:rg], st[:rb]) # 渲染现状
        to = hex(st[:dr], st[:dg], st[:db])   # 设计目标
        return finalize(region, "color",
                        "颜色不符：当前均色 #{from}，目标 #{to}（色差 #{dist.round(1)}），检查 fill/background 色值",
                        "set_fill", { from: from, to: to, dist: dist.round(1) }, pct)
      end

      # 4) text_edge：mismatch 集中在细边缘结构（bbox 内密度低、边缘状分布）。
      #    1px 级细条（thin_ratio ≥ 0.85）即使密度高也算——字重/AA 差异的典型形态。
      density = st[:mismatch].to_f / (st[:gw] * st[:gh])
      if st[:thin_ratio] >= 0.85 || (density <= EDGE_DENSITY_MAX && st[:thin_ratio] >= THIN_RATIO_MIN)
        return finalize(region, "text_edge",
                        "字体/字重/行高/抗锯齿差异：mismatch 集中在细边缘结构（密度 #{(density * 100).round(1)}%、边缘占比 #{(st[:thin_ratio] * 100).round(1)}%）",
                        "set_text", { density: density.round(3), thin_ratio: st[:thin_ratio].round(3) }, pct)
      end

      # 5) 兜底
      finalize(region, "unknown", "无法自动判定差异类型，需人工查看该区域热力图（红/黄=差异）", nil, {}, pct)
    end

    def offset_cause(dx, dy)
      parts = []
      parts << (dx.positive? ? "右移 #{dx}px" : "左移 #{-dx}px") unless dx.zero?
      parts << (dy.positive? ? "下移 #{dy}px" : "上移 #{-dy}px") unless dy.zero?
      "整体#{parts.join('、')}（渲染相对设计），检查 margin/padding/absolute 定位"
    end

    # ---- 区域统计：一次扫描出两侧亮度均值/方差、RGB 均值、局部 mismatch 掩码与相关样本 ----
    # 大 bbox 按面积放大步长（≤50k 全采样 / ≤200k 步长2 / ≤800k 步长4 / 其余 8），防爆。
    def region_stats(design_px, render_px, w, h, x0, y0, x1, y1, threshold, metric)
      rw = x1 - x0
      rh = y1 - y0
      area = rw * rh
      stride = area > 800_000 ? 8 : (area > 200_000 ? 4 : (area > 50_000 ? 2 : 1))
      gw = (rw + stride - 1) / stride
      gh = (rh + stride - 1) / stride
      mask = Array.new(gw * gh, 0)
      perceptual = metric.to_s == "perceptual"
      max_delta = 35215.0 * threshold.to_f * threshold.to_f

      n = 0
      sd = 0.0; sd2 = 0.0; sr = 0.0; sr2 = 0.0
      dr = 0; dg = 0; db = 0
      rr = 0; rg = 0; rb = 0
      ld = []
      lr = []
      y = y0
      while y < y1
        x = x0
        while x < x1
          p1 = design_px[y * w + x]
          p2 = render_px[y * w + x]
          c1r = (p1 >> 24) & 0xFF
          c1g = (p1 >> 16) & 0xFF
          c1b = (p1 >> 8) & 0xFF
          c2r = (p2 >> 24) & 0xFF
          c2g = (p2 >> 16) & 0xFF
          c2b = (p2 >> 8) & 0xFF
          if perceptual
            delta = color_delta(p1, p2)
            mismatched = delta.abs > max_delta
          else
            mismatched = (((c1r - c2r).abs + (c1g - c2g).abs + (c1b - c2b).abs) / 3.0) > threshold
          end
          if mismatched
            gx = (x - x0) / stride
            gy = (y - y0) / stride
            mask[gy * gw + gx] = 1
          end
          # 亮度用 pixelmatch 同款 Y 系数，与驱动口径一致
          ly = c1r * 0.29889531 + c1g * 0.58662247 + c1b * 0.11448223
          lz = c2r * 0.29889531 + c2g * 0.58662247 + c2b * 0.11448223
          n += 1
          sd += ly; sd2 += ly * ly
          sr += lz; sr2 += lz * lz
          dr += c1r; dg += c1g; db += c1b
          rr += c2r; rg += c2g; rb += c2b
          if n <= 4096 # 相关样本上限，够稳即可
            ld << ly
            lr << lz
          end
          x += stride
        end
        y += stride
      end

      vd = sd2 / n - (sd / n)**2
      vr = sr2 / n - (sr / n)**2
      {
        lum_d: sd / n, std_d: Math.sqrt(vd < 0 ? 0.0 : vd),
        lum_r: sr / n, std_r: Math.sqrt(vr < 0 ? 0.0 : vr),
        dr: dr / n, dg: dg / n, db: db / n,
        rr: rr / n, rg: rg / n, rb: rb / n,
        corr: pearson(ld, lr),
        mismatch: mask.count(1),
        thin_ratio: thin_ratio(mask, gw, gh),
        gw: gw, gh: gh
      }
    end

    # 亮度相关（color 判定的"结构吻合"信号）。双侧近常数 → 1.0（纯色块换色结构当然吻合）；
    # 单侧常数 → 0.0（纯色 vs 纹理，不是简单色差）。
    def pearson(a, b)
      n = a.size
      return 0.0 if n < 4
      ma = a.sum / n.to_f
      mb = b.sum / n.to_f
      va = 0.0; vb = 0.0; cov = 0.0
      i = 0
      while i < n
        da = a[i] - ma
        dbv = b[i] - mb
        va += da * da
        vb += dbv * dbv
        cov += da * dbv
        i += 1
      end
      va /= n
      vb /= n
      return 1.0 if va < 1.0 && vb < 1.0
      return 0.0 if va < 1.0 || vb < 1.0
      c = cov / Math.sqrt(va * vb)
      c < -1.0 ? -1.0 : (c > 1.0 ? 1.0 : c)
    end

    # 掩码"边缘状"程度：1 - 实心内部像素占比（4-邻域全 mismatch 才算内部）。
    def thin_ratio(mask, gw, gh)
      on = 0
      interior = 0
      y = 0
      while y < gh
        x = 0
        while x < gw
          i = y * gw + x
          if mask[i] == 1
            on += 1
            if x > 0 && x < gw - 1 && y > 0 && y < gh - 1 &&
               mask[i - 1] == 1 && mask[i + 1] == 1 && mask[i - gw] == 1 && mask[i + gw] == 1
              interior += 1
            end
          end
          x += 1
        end
        y += 1
      end
      return 0.0 if on.zero?
      1.0 - interior.to_f / on
    end

    # ---- 位移搜索：窗口以 bbox 为中心、四周外扩 max_shift 提供上下文，找 mismatch 最小的 (dx,dy)。
    # 外扩是关键：不带上下文时，"渲染侧背景带"在任何把窗口推到背景的位移下都零分，位移量会歧义；
    # 有上下文后只有真实位移能同时对齐两侧内容。
    # 性能（两阶段防爆，护栏后单次评分采样 ≤10k）：
    #   阶段 A 粗筛：窗口面积超 STAGE_A_MAX_AREA 则取 bbox 中心窗口，stride 4 采样，
    #     全网格 ±max_shift 步长 1（评分函数对细周期纹理非 V 形，不能用粗步长网格，
    #     否则奇偶位移会漏检），提前终止 = min(cutoff, 当前最优)；
    #   阶段 B 精验：仅对通过 cutoff 的候选（≤VERIFY_TOP 个）用 stride 1/2 精确评分复核。
    # score(dx,dy)：design[x,y] vs render[x+dx,y+dy] 的 mismatch 数；越界计为 mismatch（推出画布=不对齐）。
    def shift_search(design_px, render_px, w, h, x0, y0, x1, y1, threshold, metric, max_shift, mode: :color)
      ax0 = [x0 - max_shift, 0].max
      ay0 = [y0 - max_shift, 0].max
      ax1 = [x1 + max_shift, w].min
      ay1 = [y1 + max_shift, h].min
      area = (ax1 - ax0) * (ay1 - ay0)
      if area > STAGE_A_MAX_AREA # 中心窗口裁剪（stride 4 下采样 ≤10k）
        ratio = Math.sqrt(STAGE_A_MAX_AREA.to_f / area)
        nw = [((ax1 - ax0) * ratio).floor, 16].max
        nh = [((ay1 - ay0) * ratio).floor, 16].max
        cx = (x0 + x1) / 2
        cy = (y0 + y1) / 2
        ax0 = [cx - nw / 2, 0].max
        ay0 = [cy - nh / 2, 0].max
        ax1 = [ax0 + nw, w].min
        ay1 = [ay0 + nh, h].min
      end
      perceptual = metric.to_s == "perceptual"
      max_delta = 35215.0 * threshold.to_f * threshold.to_f
      lum = mode == :lum
      # 评分分派：:color 用既有阈值口径；:lum 用亮度对齐（忽略色相，位移+变色叠加时仍可定位）
      score = lambda do |win, dx, dy, lim|
        if lum
          lum_shift_score(design_px, render_px, w, h, win, dx, dy, lim)
        else
          shift_score(design_px, render_px, w, h, win, dx, dy, threshold, perceptual, max_delta, lim)
        end
      end

      # 阶段 A：stride 4 全网格粗筛
      win_a = [ax0, ay0, ax1, ay1, 4]
      s0 = score.call(win_a, 0, 0, nil)
      return nil if s0 < OFFSET_MIN_BASE
      cutoff = s0 * OFFSET_GAIN
      cands = []
      best_a = nil
      dy = -max_shift
      while dy <= max_shift
        dx = -max_shift
        while dx <= max_shift
          unless dx.zero? && dy.zero?
            lim = best_a && best_a[2] < cutoff ? best_a[2] : cutoff
            sc = score.call(win_a, dx, dy, lim)
            if sc && sc < cutoff
              cands << [dx, dy, sc]
              best_a = [dx, dy, sc] if best_a.nil? || sc < best_a[2]
            end
          end
          dx += 1
        end
        dy += 1
      end
      return nil if cands.empty?

      # 阶段 B：候选精确复核（stride 1，窗口超 STRIDE_TRIGGER 则 stride 2）
      stride = (ax1 - ax0) * (ay1 - ay0) > STRIDE_TRIGGER ? 2 : 1
      win_b = [ax0, ay0, ax1, ay1, stride]
      s0b = score.call(win_b, 0, 0, nil)
      return nil if s0b < OFFSET_MIN_BASE
      cutoff_b = s0b * OFFSET_GAIN
      best = nil
      cands.sort_by! { |c| c[2] }
      cands.first(VERIFY_TOP).each do |c|
        dx = c[0]
        dy2 = c[1]
        lim = best && best[2] < cutoff_b ? best[2] : cutoff_b
        sc = score.call(win_b, dx, dy2, lim)
        if sc && sc < cutoff_b && (best.nil? || sc < best[2])
          best = [dx, dy2, sc]
        end
      end
      return nil unless best
      # 位移过小（1px）且收益不显著时不值得报，避免 AA 边缘抖动误判
      return nil if best[0].abs + best[1].abs <= 1 && best[2] >= cutoff_b * 0.5
      [best[0], best[1]]
    end

    # 返回 mismatch 计数；cutoff 非空且累计达到 cutoff 时返回 nil（提前终止）
    # 亮度对齐评分（v0.16.2）：|Y1-Y2| > LUM_MISMATCH 记不一致——色相变化不影响对齐判定，
    # 用于"位移+变色"叠加场景找位移量
    LUM_MISMATCH = 16.0

    def lum_shift_score(design_px, render_px, w, h, win, dx, dy, cutoff)
      ax0, ay0, ax1, ay1, stride = win
      acc = 0
      y = ay0
      while y < ay1
        sy = y + dy
        x = ax0
        while x < ax1
          sx = x + dx
          if sx < 0 || sx >= w || sy < 0 || sy >= h
            acc += 1
          else
            p1 = design_px[y * w + x]
            p2 = render_px[sy * w + sx]
            y1 = (p1 >> 24) & 0xFF
            y2 = (p2 >> 24) & 0xFF
            # 亮度用 RGB 加权和近似（判定阈值远大于权重误差）
            l1 = 0.299 * y1 + 0.587 * ((p1 >> 16) & 0xFF) + 0.114 * ((p1 >> 8) & 0xFF)
            l2 = 0.299 * y2 + 0.587 * ((p2 >> 16) & 0xFF) + 0.114 * ((p2 >> 8) & 0xFF)
            acc += 1 if (l1 - l2).abs > LUM_MISMATCH
          end
          if cutoff && acc >= cutoff
            return nil
          end
          x += stride
        end
        y += stride
      end
      acc
    end

    # 平移对齐后的重叠区均色对比（v0.16.2）：design[x,y] vs render[x+dx,y+dy]，
    # 返回 {from: 渲染现状 hex, to: 设计目标 hex, dist: 欧氏色差}
    def overlap_color_stats(design_px, render_px, w, h, x0, y0, x1, y1, dx, dy)
      ds = [0.0, 0.0, 0.0]
      rs = [0.0, 0.0, 0.0]
      n = 0
      stride = ((x1 - x0) * (y1 - y0) > 20_000) ? 2 : 1
      y = y0
      while y < y1
        sy = y + dy
        x = x0
        while x < x1
          sx = x + dx
          if sx >= 0 && sx < w && sy >= 0 && sy < h
            p1 = design_px[y * w + x]
            p2 = render_px[sy * w + sx]
            ds[0] += (p1 >> 24) & 0xFF; ds[1] += (p1 >> 16) & 0xFF; ds[2] += (p1 >> 8) & 0xFF
            rs[0] += (p2 >> 24) & 0xFF; rs[1] += (p2 >> 16) & 0xFF; rs[2] += (p2 >> 8) & 0xFF
            n += 1
          end
          x += stride
        end
        y += stride
      end
      return nil if n.zero?
      d = ds.map { |v| v / n }
      r = rs.map { |v| v / n }
      { from: hex(*r), to: hex(*d), dist: Math.sqrt((d[0] - r[0])**2 + (d[1] - r[1])**2 + (d[2] - r[2])**2).round(1) }
    end

    def shift_score(design_px, render_px, w, h, win, dx, dy, threshold, perceptual, max_delta, cutoff)
      ax0, ay0, ax1, ay1, stride = win
      acc = 0
      y = ay0
      while y < ay1
        sy = y + dy
        x = ax0
        while x < ax1
          sx = x + dx
          if sx < 0 || sx >= w || sy < 0 || sy >= h
            acc += 1 # 推出画布 → 视为不一致
          else
            p1 = design_px[y * w + x]
            p2 = render_px[sy * w + sx]
            if perceptual
              acc += 1 if color_delta(p1, p2).abs > max_delta
            else
              adr = ((p1 >> 24) & 0xFF) - ((p2 >> 24) & 0xFF)
              adg = ((p1 >> 16) & 0xFF) - ((p2 >> 16) & 0xFF)
              adb = ((p1 >> 8) & 0xFF) - ((p2 >> 8) & 0xFF)
              acc += 1 if (adr.abs + adg.abs + adb.abs) / 3.0 > threshold
            end
          end
          if cutoff && acc >= cutoff
            return nil
          end
          x += stride
        end
        y += stride
      end
      acc
    end

    # YIQ 感知色差，与 ChunkyPngDriver#color_delta 同式
    # （移植自 mapbox/pixelmatch v5，MIT，https://github.com/mapbox/pixelmatch）。
    def color_delta(p1, p2)
      dr = ((p1 >> 24) & 0xFF) - ((p2 >> 24) & 0xFF)
      dg = ((p1 >> 16) & 0xFF) - ((p2 >> 16) & 0xFF)
      db = ((p1 >> 8) & 0xFF) - ((p2 >> 8) & 0xFF)
      return 0.0 if dr.zero? && dg.zero? && db.zero?
      y = dr * 0.29889531 + dg * 0.58662247 + db * 0.11448223
      i = dr * 0.59597799 - dg * 0.27417610 - db * 0.32180189
      q = dr * 0.30942199 - dg * 0.522549 + db * 0.21312
      delta = 0.5053 * y * y + 0.299 * i * i + 0.1957 * q * q
      y > 0 ? -delta : delta
    end

    def hex(r, g, b)
      format("#%02X%02X%02X", r.round.clamp(0, 255), g.round.clamp(0, 255), b.round.clamp(0, 255))
    end

    def finalize(region, kind, cause, recipe, details, pct = nil)
      region.merge(
        kind: kind,
        likely_cause: cause,
        suggested_recipe: recipe,
        details: details,
        mismatch_pct: pct || (region[:density] ? (region[:density] * 100).round(1) : nil)
      )
    end
  end
end
