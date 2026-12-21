# lib/ruby_figma_bridge/image_diff/selector.rb
# 驱动选择：auto（默认，vips 优先、缺失自动回退 chunky_png）/ 显式 vips / 显式 chunky_png。
# 显式 --driver=vips 而 vips 缺失时必须报错（带安装提示），不静默降级。

module RubyFigmaBridge
  module ImageDiff
    module Selector
      VALID = %w[auto vips chunky_png].freeze
      INSTALL_HINT = "macOS: brew install vips; Debian/Ubuntu: sudo apt-get install libvips-tools"

      module_function

      # 返回 [driver, fallback_used]
      def resolve(driver: nil)
        requested = (driver || ENV["RUBY_FIGMA_BRIDGE_IMAGE_DIFF_DRIVER"] || "auto").to_s
        unless VALID.include?(requested)
          raise RubyFigmaBridge::DiffError, "未知的 image diff 驱动: #{requested}（可选 auto / vips / chunky_png）"
        end

        case requested
        when "vips"
          unless VipsDriver.available?
            raise RubyFigmaBridge::DiffError, "显式指定 --driver=vips 但系统没有 vips CLI。安装：#{INSTALL_HINT}"
          end
          [VipsDriver.new, false]
        when "chunky_png"
          d = ChunkyPngDriver.new
          unless d.available?
            raise RubyFigmaBridge::DiffError, "chunky_png gem 未安装：gem install chunky_png（或改用 --driver=vips）"
          end
          [d, false]
        else # auto
          if VipsDriver.available?
            [VipsDriver.new, false]
          else
            warn_once
            [ChunkyPngDriver.new, true]
          end
        end
      end

      # auto 回退只警告一次
      def warn_once
        return if @warned
        @warned = true
        warn "vips not found, falling back to chunky_png (slower; install libvips for faster diff)"
      end

      # doctor 用：当前 auto 会选谁（不触发警告）
      def status
        vips_path = VipsDriver.resolve_bin("vips")
        requested = (ENV["RUBY_FIGMA_BRIDGE_IMAGE_DIFF_DRIVER"] || "auto").to_s
        effective =
          case requested
          when "vips" then "vips"
          when "chunky_png" then "chunky_png"
          else vips_path ? "vips" : "chunky_png"
          end
        {
          requested_driver: requested,
          effective_driver: effective,
          fallback_used: requested == "auto" && vips_path.nil?,
          vips_available: !vips_path.nil?,
          vips_path: vips_path,
          chunky_available: ChunkyPngDriver.chunky_available?
        }
      end
    end
  end
end
