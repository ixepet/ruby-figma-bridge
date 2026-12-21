# lib/ruby_figma_bridge/diff_regions.rb
# v0.14.0 区域化感知（第一步）：把像素 diff 的 mismatch 掩码切成连通区域。
# 8-邻域 BFS 聚类 → bbox 间距 ≤ merge_gap 的区域合并（避免一个视觉块/一行文字被切成碎片）
# → 过滤 < min_pixels 的噪声 → 按「像素数 × 平均强度」排序取 top_n。
# mask 支持两种编码（驱动传 0-255 强度值，测试/手工调用可传布尔或 0/1）：
#   - false/nil/0        → 一致像素
#   - true / 1           → 不一致像素，强度按 1.0 计
#   - 2..255 数值        → 不一致像素，强度按 v/255.0 归一（驱动热力图同量纲）
# 性能：整图一次线性扫描 + 仅对 mismatch 像素做 BFS，总开销 O(w*h)，
# 远小于逐像素比对本身（比对每像素要做 3 通道差 + 除法 + 打包）。

module RubyFigmaBridge
  module DiffRegions
    # 合并是 O(n²) 级（按 x 排序后提前 break，通常近似线性）；
    # 极端噪声场景（阈值过低导致碎片爆炸）超过该组件数直接跳过合并，保性能。
    MAX_COMPONENTS_FOR_MERGE = 1500

    module_function

    # 输入：mask 长度 w*h；top_n 取前 N 个区域；min_pixels 噪声过滤；merge_gap bbox 间距合并阈值。
    # 输出：[{ bbox: {x:, y:, w:, h:}, pixels: n, density: n/bbox面积, intensity: 平均强度0-1 }, ...]
    # 按 pixels × intensity 降序。
    def extract(mask, w, h, top_n: 5, min_pixels: 24, merge_gap: 4)
      return [] if mask.nil? || w <= 0 || h <= 0 || top_n <= 0
      count = w * h
      seen = Array.new(count, false)
      # 组件：[minx, maxx, miny, maxy, pixels, intensity_sum]
      comps = []
      queue = []
      i = 0
      while i < count
        v = mask[i]
        # 内联 truthy 判定（热循环每像素一次，避免方法调用开销）：nil/false/0 为一致像素
        if (v.nil? || v == false || v == 0)
          i += 1
          next
        end
        if !seen[i]
          # 8-邻域 BFS，队列用数组 + 头指针（避免 Array#shift 的 O(n)）
          seen[i] = true
          queue.clear
          queue[0] = i
          qi = 0
          minx = w; maxx = -1; miny = h; maxy = -1
          n = 0
          lum = 0.0
          while qi < queue.size
            p = queue[qi]
            qi += 1
            px = p % w
            py = p / w
            n += 1
            lum += intensity(mask[p])
            minx = px if px < minx
            maxx = px if px > maxx
            miny = py if py < miny
            maxy = py if py > maxy
            left = px > 0
            right = px < w - 1
            up = py > 0
            down = py < h - 1
            if left
              q = p - 1
              if !seen[q] && on?(mask[q]) then seen[q] = true; queue << q end
              if up
                q = p - w - 1
                if !seen[q] && on?(mask[q]) then seen[q] = true; queue << q end
              end
              if down
                q = p + w - 1
                if !seen[q] && on?(mask[q]) then seen[q] = true; queue << q end
              end
            end
            if right
              q = p + 1
              if !seen[q] && on?(mask[q]) then seen[q] = true; queue << q end
              if up
                q = p - w + 1
                if !seen[q] && on?(mask[q]) then seen[q] = true; queue << q end
              end
              if down
                q = p + w + 1
                if !seen[q] && on?(mask[q]) then seen[q] = true; queue << q end
              end
            end
            if up
              q = p - w
              if !seen[q] && on?(mask[q]) then seen[q] = true; queue << q end
            end
            if down
              q = p + w
              if !seen[q] && on?(mask[q]) then seen[q] = true; queue << q end
            end
          end
          comps << [minx, maxx, miny, maxy, n, lum]
        end
        i += 1
      end
      return [] if comps.empty?

      comps = merge_close(comps, merge_gap) if merge_gap.to_i.positive? && comps.size > 1

      out = comps.select { |c| c[4] >= min_pixels.to_i }.sort_by { |c| -c[5] }.first(top_n)
      out.map do |c|
        bw = c[1] - c[0] + 1
        bh = c[3] - c[2] + 1
        {
          bbox: { x: c[0], y: c[2], w: bw, h: bh },
          pixels: c[4],
          density: (c[4].to_f / (bw * bh)).round(3),
          intensity: (c[5] / c[4]).round(3)
        }
      end
    end

    # 掩码值是否表示 mismatch 像素
    def on?(v)
      !v.nil? && v != false && v != 0
    end

    # 掩码值 → 0-1 强度。true/1 视为 1.0；2..255 按 /255 归一。
    def intensity(v)
      return 1.0 if v == true || v == 1
      f = v.to_f
      f > 1.0 ? (f / 255.0 > 1.0 ? 1.0 : f / 255.0) : (f < 0.0 ? 0.0 : f)
    end

    # bbox 间距（空列/行数）在 x、y 两轴都 ≤ gap 的组件迭代合并（union-find 分组后聚合）。
    # 组件按 minx 排序后内层可提前 break，正常场景近似线性。
    # 合并后 bbox 变大可能产生新的相邻关系（链式碎片），故重复扫描直到组数不再减少。
    def merge_close(comps, gap)
      return comps if comps.size > MAX_COMPONENTS_FOR_MERGE
      loop do
        merged, before = merge_once(comps, gap)
        return merged if merged.size == before || before <= 1
        comps = merged
      end
    end

    def merge_once(comps, gap)
      before = comps.size
      idx = (0...comps.size).sort_by { |a| comps[a][0] }
      parent = (0...comps.size).to_a
      find = lambda do |a|
        r = a
        r = parent[r] while parent[r] != r
        while parent[a] != r
          nxt = parent[a]
          parent[a] = r
          a = nxt
        end
        r
      end
      idx.each_with_index do |a, ai|
        ca = comps[a]
        idx.each_with_index do |b, bi|
          next unless bi > ai
          cb = comps[b]
          # idx 已按 minx 升序：cb 的左边界越过 ca 右边界 + gap 后，后续 b 只会更远
          break if cb[0] - ca[1] - 1 > gap
          gy = if cb[2] > ca[3] then cb[2] - ca[3] - 1
               elsif ca[2] > cb[3] then ca[2] - cb[3] - 1
               else 0
               end
          next if gy > gap
          ra = find.call(a)
          rb = find.call(b)
          parent[rb] = ra if ra != rb
        end
      end
      groups = {}
      comps.each_with_index do |c, a|
        r = find.call(a)
        g = groups[r]
        if g.nil?
          groups[r] = c.dup
        else
          g[0] = c[0] if c[0] < g[0]
          g[1] = c[1] if c[1] > g[1]
          g[2] = c[2] if c[2] < g[2]
          g[3] = c[3] if c[3] > g[3]
          g[4] += c[4]
          g[5] += c[5]
        end
      end
      [groups.values, before]
    end
  end
end
