# lib/ruby_figma_bridge/skill_export.rb
# Skill 导出：将 gem 内 skills/ruby-figma-bridge/ 复制到目标 Agent 目录
# 行为（执行文稿 §6.3）：
#   - 复制 skills/ruby-figma-bridge/ 到目标路径
#   - 已存在且无 --force → 退出 1，提示
#   - 不写任何 token / config
#   - 输出安装路径清单

require "fileutils"

module RubyFigmaBridge
  module SkillExport
    # gem 内 skill 源目录
    def self.source_dir
      File.expand_path("../../skills/ruby-figma-bridge", __dir__)
    end

    # 导出 skill 到目标目录
    # 返回 [success, message, files]
    def self.export(to:, force: false)
      src = source_dir
      unless File.directory?(src)
        return [false, "Skill 源目录不存在: #{src}", []]
      end

      dest = File.expand_path(to)

      # 已存在且无 --force → 拒绝
      if File.exist?(dest) && !force
        return [false, "目标已存在: #{dest}\n使用 --force 覆盖，或选择其他路径。", []]
      end

      # 复制整个目录
      FileUtils.mkdir_p(File.dirname(dest))
      FileUtils.rm_rf(dest) if File.exist?(dest) && force
      FileUtils.cp_r(src, dest)

      # 收集安装的文件清单
      files = Dir[File.join(dest, "**", "*")].select { |f| File.file?(f) }.map do |f|
        f.sub("#{dest}/", "")
      end.sort

      [true, "Skill 已导出到: #{dest}", files]
    end
  end
end
