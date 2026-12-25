# lib/ruby_figma_bridge/cli.rb
# CLI 子命令分发：figma-bridge <subcommand> [args...]
#
# 子命令映射（短名 → scripts/ 中的脚本文件）：
#   doctor   → figma-doctor.rb     环境自检
#   fetch    → figma-fetch.rb      Figma REST API 直读（PAT，不占 MCP 额度）
#   brief    → figma-brief.rb      设计 brief 生成
#   lint     → figma-lint.rb       图层组织体检
#   diff     → figma-diff.rb       像素 diff
#   measure  → figma-measure.rb    批量 bbox 区域像素测量
#   write    → figma-write.rb      写操作（需 --confirm=true）
#   version  → figma-version.rb    Figma 版本存档
#   snapshot → figma-snapshot.rb   会话快照
#   sync     → figma-sync.rb       快照差异同步
#   skill    → figma-skill.rb      Skill 管理
#   state    → figma-state.rb      会话状态机（给弱模型的编排外挂）
#   run      → figma-run.rb        一轮式流水线（给弱模型的编排外挂）
#
# 也接受完整脚本名（如 figma-doctor）以保持向后兼容。
# 退出码约定：0=成功 1=参数/配置/环境错误 2=有阻断 finding 3=MCP 连接/协议错误

require_relative "skill_export"

module RubyFigmaBridge
  module CLI
    # 短名 → 脚本文件名的映射
    SUBCOMMANDS = {
      "doctor"   => "figma-doctor",
      "fetch"    => "figma-fetch",
      "brief"    => "figma-brief",
      "lint"     => "figma-lint",
      "diff"     => "figma-diff",
      "measure"  => "figma-measure",
      "write"    => "figma-write",
      "version"  => "figma-version",
      "snapshot" => "figma-snapshot",
      "sync"     => "figma-sync",
      "skill"    => "figma-skill",
      "state"    => "figma-state",
      "run"      => "figma-run",
    }.freeze

    # 脚本所在目录（相对于项目根）
    def self.scripts_dir
      File.expand_path("../../scripts", __dir__)
    end

    # 所有可用的脚本名（含未映射短名的）
    def self.all_commands
      Dir[File.join(scripts_dir, "*.rb")].map { |f| File.basename(f, ".rb") }.sort
    end

    # 解析子命令：短名映射或完整脚本名
    def self.resolve(cmd)
      return nil if cmd.nil?
      SUBCOMMANDS.fetch(cmd, cmd)
    end

    def self.run(argv)
      cmd = argv.shift

      if cmd.nil? || cmd == "--help" || cmd == "-h" || cmd == "help"
        print_help
        exit(cmd.nil? ? 1 : 0)
      end

      if cmd == "list"
        puts "核心子命令:"
        SUBCOMMANDS.each { |short, full| puts format("  %-10s → %s", short, full) }
        puts ""
        puts "全部可用命令:"
        all_commands.each { |c| puts "  #{c}" }
        exit 0
      end

      if cmd == "--version" || cmd == "-v"
        puts "ruby-figma-bridge #{RubyFigmaBridge::VERSION}"
        exit 0
      end

      # skill export 是 CLI 级子命令（不经过脚本分发）
      # figma-bridge skill export --to=PATH [--force]
      if cmd == "skill" && argv.first == "export"
        argv.shift # 移除 "export"
        handle_skill_export(argv)
        return
      end

      script_name = resolve(cmd)
      script_path = File.join(scripts_dir, "#{script_name}.rb")

      unless File.exist?(script_path)
        warn "未知命令: #{cmd}"
        warn ""
        warn "核心子命令:"
        SUBCOMMANDS.each { |short, full| warn format("  %-10s → %s", short, full) }
        warn ""
        warn "全部可用命令:"
        all_commands.each { |c| warn "  #{c}" }
        exit 1
      end

      # 设置 CLI 环境标记，脚本检测到后自动执行 main
      ENV["RUBY_FIGMA_BRIDGE_CLI"] = "1"
      require script_path
    end

    def self.handle_skill_export(argv)
      args = RubyFigmaBridge::Args.parse(argv)
      to = args["to"]
      force = args["force"] == true

      if to.nil? || to.empty?
        warn "用法: figma-bridge skill export --to=PATH [--force]"
        warn ""
        warn "示例:"
        warn "  figma-bridge skill export --to=~/.claude/skills/figma-bridge"
        warn "  figma-bridge skill export --to=.agents/skills/figma-bridge --force"
        exit 1
      end

      success, message, files = RubyFigmaBridge::SkillExport.export(to: to, force: force)

      if success
        puts message
        puts ""
        puts "安装的文件:"
        files.each { |f| puts "  #{f}" }
        exit 0
      else
        warn message
        exit 1
      end
    end

    def self.print_help
      puts "ruby-figma-bridge #{RubyFigmaBridge::VERSION} — Figma MCP bridge with design-to-code workflow"
      puts ""
      puts "用法: figma-bridge <subcommand> [url] [--key=value ...]"
      puts ""
      puts "核心子命令:"
      puts "  doctor     环境自检（ruby/toml-rb/vips/config/MCP 握手）"
      puts "  fetch      Figma REST API 直读（PAT 即可，不占 MCP 额度，任何套餐可用）"
      puts "  brief      生成设计 brief（design_context + tokens + screenshot）"
      puts "  lint       图层组织体检（R1-R10 规则）"
      puts "  diff       像素级对比（design vs render）"
      puts "  measure    批量 bbox 区域像素测量（支持 metadata XML 目标）"
      puts "  write      写操作（需 --confirm=true 确认门禁）"
      puts "  version    Figma 版本存档"
      puts "  snapshot   会话快照（轮末保存 metadata）"
      puts "  sync       快照差异同步（轮初检测用户手动修改）"
      puts "  skill      Skill 管理（export 导出到 Agent 目录）"
      puts "  state      会话状态机：多节点会话索引（--all/--node/--migrate），输出当前阶段+下一步（给弱模型的编排外挂）"
      puts "  run        一轮式流水线：diff→归因→recipe 草案→会话推进（给弱模型的编排外挂）"
      puts ""
      puts "退出码: 0=成功 1=参数/配置错误 2=有阻断 finding 3=MCP 连接/协议错误"
      puts ""
      puts "示例:"
      puts "  figma-bridge doctor --ping=true"
      puts "  figma-bridge fetch \"<url>\" --what=nodes --out=nodes.json"
      puts "  figma-bridge fetch \"<url>\" --what=images --download=true --out_dir=./figma-assets"
      puts "  figma-bridge brief \"https://www.figma.com/design/KEY/F?node-id=1-2\" --out_dir=brief-out"
      puts "  figma-bridge lint \"https://www.figma.com/design/KEY/F?node-id=1-2\" --out=lint.md"
      puts "  figma-bridge write \"<url>\" --code_file=fix.js --with_kit=1 --confirm=true"
      puts "  figma-bridge skill export --to=~/.claude/skills/figma-bridge"
    end
  end
end
