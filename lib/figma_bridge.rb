# lib/figma_bridge.rb
# 统一入口：require "figma_bridge" 即可使用 FigmaBridge 下的所有能力。
require_relative "figma_bridge/version"
require_relative "figma_bridge/figma_url"
require_relative "figma_bridge/mcp_client"
require_relative "figma_bridge/args"
require_relative "figma_bridge/util"
require_relative "figma_bridge/fidelity"
require_relative "figma_bridge/layer_lint"
require_relative "figma_bridge/session_diff"
require_relative "figma_bridge/pixel_diff"
require_relative "figma_bridge/js_kit"
require_relative "figma_bridge/brief"
require_relative "figma_bridge/figma"
