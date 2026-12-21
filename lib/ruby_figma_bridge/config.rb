# lib/ruby_figma_bridge/config.rb
# 多级配置查找（Phase 2，执行文稿 §4.3）：
#
#   1. --config=PATH          （显式指定，最高优先级）
#   2. ENV["RUBY_FIGMA_BRIDGE_CONFIG"]
#   3. ./.ruby-figma-bridge/mcp.toml            （项目级）
#   4. ~/.config/ruby-figma-bridge/mcp.toml     （用户级）
#   5. ~/.config/figma-bridge/mcp.toml          （旧版用户级，向后兼容）
#   6. <project>/config/mcp.toml                （旧版项目级，向后兼容）
#   7. gem 自带 config/mcp.example.toml（只提示，不自动连）
#
# doctor 必须打印当前用的哪个 config、是否存在、缺哪个字段。

require "json"

module RubyFigmaBridge
  module Config
    # 查找配置文件，返回 [path, source_symbol] 或 [nil, :not_found]
    # source_symbol 表示命中了哪一级，供 doctor 打印
    def self.find(explicit_path = nil)
      # 1. 显式指定
      if explicit_path && !explicit_path.empty?
        return [File.expand_path(explicit_path), :explicit] if File.exist?(File.expand_path(explicit_path))
        return [nil, :explicit_missing]
      end

      # 2. 环境变量
      env_path = ENV["RUBY_FIGMA_BRIDGE_CONFIG"]
      if env_path && !env_path.empty?
        expanded = File.expand_path(env_path)
        return [expanded, :env] if File.exist?(expanded)
        return [nil, :env_missing]
      end

      # 3. 项目级 .ruby-figma-bridge/mcp.toml（从当前目录向上查找）
      dir = Dir.pwd
      5.times do
        candidate = File.join(dir, ".ruby-figma-bridge", "mcp.toml")
        return [candidate, :project] if File.exist?(candidate)
        parent = File.dirname(dir)
        break if parent == dir
        dir = parent
      end

      # 4. 用户级 ~/.config/ruby-figma-bridge/mcp.toml
      user_config = File.join(Dir.home, ".config", "ruby-figma-bridge", "mcp.toml")
      return [user_config, :user] if File.exist?(user_config)

      # 4b. 旧版用户级 ~/.config/figma-bridge/mcp.toml（v0.12.0 更名前的位置，向后兼容）
      legacy_user_config = File.join(Dir.home, ".config", "figma-bridge", "mcp.toml")
      return [legacy_user_config, :legacy_user] if File.exist?(legacy_user_config)

      # 5. 旧版项目级 config/mcp.toml（向后兼容）
      # 向上查找项目根（含 config/mcp.toml 的目录）
      dir = Dir.pwd
      5.times do
        candidate = File.join(dir, "config", "mcp.toml")
        return [candidate, :legacy_project] if File.exist?(candidate)
        # 也检查 JSON 旧格式
        json_candidate = File.join(dir, "config", "mcp.json")
        return [json_candidate, :legacy_project] if File.exist?(json_candidate)
        parent = File.dirname(dir)
        break if parent == dir
        dir = parent
      end

      # 6. gem 自带 example（只提示，不自动连）
      example = File.expand_path("../../config/mcp.example.toml", __dir__)
      return [example, :example] if File.exist?(example)

      [nil, :not_found]
    end

    # 加载配置文件（TOML 或 JSON）
    def self.load(path)
      raise McpError, "配置文件不存在: #{path}" unless path && File.exist?(path)

      if path.end_with?(".toml")
        begin
          require "toml-rb"
        rescue LoadError
          raise McpError, "解析 TOML 配置需要 toml-rb（纯 Ruby gem）：gem install --user-install toml-rb"
        end
        TomlRB.load_file(path)
      else
        JSON.parse(File.read(path))
      end
    end

    # 查找并加载配置，返回 [config_hash, path, source]
    def self.load_with_source(explicit_path = nil)
      path, source = find(explicit_path)
      if path.nil?
        raise McpError, config_not_found_message(source)
      end
      [load(path), path, source]
    end

    # 配置未找到时的友好错误信息
    def self.config_not_found_message(source)
      case source
      when :explicit_missing
        "指定的配置文件不存在：--config=#{ENV['RUBY_FIGMA_BRIDGE_CONFIG'] || '(see above)'}\n" \
        "请检查路径，或参考 config/mcp.example.toml 创建配置。"
      when :env_missing
        "环境变量 RUBY_FIGMA_BRIDGE_CONFIG 指向的文件不存在：#{ENV['RUBY_FIGMA_BRIDGE_CONFIG']}\n" \
        "请检查路径，或取消设置该环境变量使用默认查找。"
      else
        "未找到 figma-bridge 配置文件。按以下顺序查找：\n" \
        "  1. --config=PATH\n" \
        "  2. ENV[\"RUBY_FIGMA_BRIDGE_CONFIG\"]\n" \
        "  3. ./.ruby-figma-bridge/mcp.toml（项目级）\n" \
        "  4. ~/.config/ruby-figma-bridge/mcp.toml（用户级）\n" \
        "  5. ~/.config/figma-bridge/mcp.toml（旧版用户级）\n" \
        "  6. <project>/config/mcp.toml（旧版兼容）\n" \
        "请参考 config/mcp.example.toml 创建配置，或运行 figma-bridge doctor 查看详情。"
      end
    end

    # 返回查找顺序的描述（供 doctor 打印）
    def self.search_order_description
      [
        "1. --config=PATH（显式指定）",
        "2. ENV[\"RUBY_FIGMA_BRIDGE_CONFIG\"]",
        "3. ./.ruby-figma-bridge/mcp.toml（项目级，从 cwd 向上查找）",
        "4. ~/.config/ruby-figma-bridge/mcp.toml（用户级）",
        "5. ~/.config/figma-bridge/mcp.toml（旧版用户级，向后兼容）",
        "6. <project>/config/mcp.toml（旧版项目级，向后兼容）",
        "7. gem 自带 config/mcp.example.toml（仅提示，不自动连接）",
      ]
    end

    # 兼容 TOML snake_case 与旧 JSON camelCase 键
    def self.cfg_get(h, *keys)
      return nil unless h.is_a?(Hash)
      keys.each { |k| return h[k] if h.key?(k) }
      nil
    end
  end
end
