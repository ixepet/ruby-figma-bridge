# lib/ruby_figma_bridge/diff_attribution.rb
# Diff 归因（Phase 8）：diff 不只给百分比，还给 top_regions + likely_cause + suggested_recipe。
# 把「看一眼知道哪不对」的直觉变成可执行诊断。

require "json"

module RubyFigmaBridge
  module DiffAttribution
    # 归因规则（可从 heuristics/diff_attribution.yml 加载，这里内置默认）
    DEFAULT_RULES = [
      {
        kind: "offset",
        pattern: /偏移|位置|position|offset/i,
        likely_cause: "元素位置偏移，检查 padding/margin/absolute 定位",
        suggested_recipe: "move"
      },
      {
        kind: "size",
        pattern: /尺寸|大小|size|width|height/i,
        likely_cause: "元素尺寸不符，检查 width/height/box-sizing",
        suggested_recipe: "resize"
      },
      {
        kind: "color",
        pattern: /颜色|色差|color|fill|background/i,
        likely_cause: "颜色不匹配，检查 fill/background 色值",
        suggested_recipe: "set_fill"
      },
      {
        kind: "text",
        pattern: /文本|文字|text|font/i,
        likely_cause: "文本内容或字体样式不符",
        suggested_recipe: "set_text"
      },
      {
        kind: "radius",
        pattern: /圆角|radius|border-radius/i,
        likely_cause: "圆角半径不符，检查 border-radius",
        suggested_recipe: nil
      },
      {
        kind: "shadow",
        pattern: /阴影|shadow|box-shadow/i,
        likely_cause: "阴影参数不符，检查 box-shadow",
        suggested_recipe: nil
      },
      {
        kind: "z-order",
        pattern: /层级|z-?order|遮挡/i,
        likely_cause: "层级顺序错误，检查 z-index 或 DOM 顺序",
        suggested_recipe: nil
      }
    ].freeze

    # 分析 diff 结果，生成 top_regions
    # 输入：pixel_diff 的 compare 结果 + 可选的区域信息
    #   v0.14.0 起 chunky_png 驱动会真实产出 diff_result[:regions]
    #   （DiffRegions + DiffClassify，自带 kind/likely_cause/suggested_recipe/details）；
    #   vips 驱动 regions 恒 nil，走整体 unknown 兜底。
    # 输出：top_regions 数组，每项含 bbox/crop/kind/likely_cause/suggested_recipe/details
    def self.analyze(diff_result, threshold: 8, top_n: 5)
      regions = []

      # 如果 diff 结果包含区域信息（从热力图分析）
      if diff_result[:regions]
        diff_result[:regions].first(top_n).each_with_index do |region, i|
          attribution = attribute_region(region)
          regions << {
            rank: i + 1,
            bbox: region[:bbox],
            # crop 仅在驱动 --crops 落盘后存在；不再伪造占位路径（弱视觉模型会误以为文件存在）
            crop: region[:crop],
            mismatch_pct: region[:mismatch_pct],
            kind: attribution[:kind],
            likely_cause: attribution[:likely_cause],
            suggested_recipe: attribution[:suggested_recipe],
            details: region[:details]
          }
        end
      else
        # 没有区域信息时，基于整体 mismatch 给出通用归因
        pct = diff_result[:mismatch_pct] || 0
        if pct > threshold
          regions << {
            rank: 1,
            bbox: nil,
            crop: diff_result[:diff_image],
            mismatch_pct: pct,
            kind: "unknown",
            likely_cause: "整体差异较大，建议生成热力图定位具体区域",
            suggested_recipe: nil
          }
        end
      end

      regions
    end

    # 对单个区域进行归因
    def self.attribute_region(region)
      # 优先使用区域自带的 kind
      return {
        kind: region[:kind] || "unknown",
        likely_cause: region[:likely_cause] || "需要进一步分析",
        suggested_recipe: region[:suggested_recipe]
      } if region[:kind]

      # 根据区域特征推断
      description = region[:description].to_s
      DEFAULT_RULES.each do |rule|
        if description.match?(rule[:pattern])
          return {
            kind: rule[:kind],
            likely_cause: rule[:likely_cause],
            suggested_recipe: rule[:suggested_recipe]
          }
        end
      end

      {
        kind: "unknown",
        likely_cause: "无法自动归因，需要人工分析热力图",
        suggested_recipe: nil
      }
    end

    # 生成带归因的 diff 状态响应
    def self.build_status(diff_result, threshold: 8)
      pct = diff_result[:mismatch_pct] || 0
      top_regions = analyze(diff_result, threshold: threshold)

      if pct <= threshold
        Status.done(
          code: "DIFF_PASS",
          message: "像素 diff 通过（mismatch #{pct.round(2)}% <= 阈值 #{threshold}%）",
          evidence: [diff_result[:diff_image]].compact,
          mismatch_pct: pct,
          top_regions: top_regions
        )
      else
        Status.needs_fix(
          code: "DIFF_THRESHOLD_EXCEEDED",
          message: "像素 diff 超阈值（mismatch #{pct.round(2)}% > #{threshold}%）",
          next_action: top_regions.any? && top_regions[0][:suggested_recipe] ?
            "run figma-bridge write --recipe=fix.json --dry_run=true" :
            "review diff heatmap: #{diff_result[:diff_image]}",
          evidence: [diff_result[:diff_image]].compact,
          mismatch_pct: pct,
          threshold: threshold,
          top_regions: top_regions
        )
      end
    end
  end
end
