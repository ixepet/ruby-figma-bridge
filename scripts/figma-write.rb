#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-write
# @desc 【写操作模板】对应官方 skill `figma-use`：用 Figma Plugin API 的 JS 读写 Figma
#       （新建/修改设计、建变量、修 auto-layout、加 annotation、同步代码到 Figma 等）。
#       注意：Inter 字体用 "Semi Bold"/"Extra Bold"（带空格）；切页必须 await figma.setCurrentPageAsync(page)。
# @usage 修改 ARGS 后: ruby scripts/figma-write.rb
#        或 CLI: ruby bin/ruby-figma figma-write "<url>" --code_file=fix.js --with_kit=true --confirm=true
#        写操作安全门禁（v0.6 安全模型）：必须显式 --confirm=true 才会执行，
#        代表«用户已确认本次写操作»；未经确认禁止写 Figma，用户手动修改永不覆盖。
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName",
  "description" => "在当前页面新建一个 375x812 的手机框架并命名为 Demo",
  "code" => <<~JS,
    const frame = figma.createFrame();
    frame.resize(375, 812);
    frame.name = "Demo";
    figma.currentPage.appendChild(frame);
    figma.viewport.scrollAndZoomIntoView([frame]);
    return { created: frame.id, name: frame.name };
  JS
  "code_file" => "",   # 外部 .js 文件路径，优先于 code
  "recipe" => "",      # ★ Phase 9: 声明式 recipe 文件（.json/.toml），优先于 code/code_file
  "dry_run" => false,  # ★ Phase 9: true 时只编译预览，不写 Figma
  "with_kit" => false,  # 原生 code 模式是否前置 JS_KIT；recipe 模式为保证可执行会始终注入一次
  "confirm" => false,   # 写操作确认门禁：必须显式 --confirm=true 才执行
  "json" => false       # ★ Phase 10: 输出状态机 JSON 格式
}

def main
  # ★ Phase 9: recipe 模式
  if ARGS["recipe"].to_s != ""
    return main_recipe
  end

  unless ARGS["confirm"] == true
    abort <<~MSG
      figma-write 是写操作，已启用确认门禁（v0.6 安全模型）。
      请在用户明确确认本次写操作后，带 --confirm=true 重跑：
        ruby bin/ruby-figma figma-write "<url>" --code_file=fix.js --with_kit=true --confirm=true
      安全协议：用户手动修改永不覆盖；如涉及«应用到所有相关页面»，先跑 figma-sync 出报告并询问«新建 frame 还是覆盖原图»。
    MSG
  end
  p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
  code = ARGS["code"].to_s
  code = File.read(ARGS["code_file"]) if ARGS["code_file"].to_s != ""
  code = RubyFigmaBridge::JS_KIT + "\n" + code if ARGS["with_kit"] == true
  RubyFigmaBridge::Figma.validate_use_figma_code!(code) # connect 前预检最终代码，含 kit
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "figma-use 写操作: #{ARGS['description']}")
  result = figma.use_figma(code: code, description: ARGS["description"])
  puts JSON.pretty_generate({ file_key: p.file_key, result: result })
end

# ★ Phase 9 + 第三篇 + 附篇：recipe 模式（声明式输入 → Schema 校验 → 编译 → dry_run/写入）
def main_recipe
  recipe_path = ARGS["recipe"]

  begin
    # Step 1: 加载 recipe（按扩展名分发 JSON/TOML）
    data = RubyFigmaBridge::Recipe.load_file(recipe_path)

    # Step 2: Schema 校验（shape 层）
    errors = RubyFigmaBridge::Recipe.validate_schema(data)
    if errors.any?
      first = errors.first
      result = RubyFigmaBridge::Status.blocked(
        code: "SCHEMA_INVALID",
        message: "Recipe 校验失败: #{first[:message]}",
        next_action: "fix field #{first[:field]} (rule: #{first[:rule]}) and retry",
        evidence: [],
        errors: errors
      )
      puts JSON.pretty_generate(result) if ARGS["json"]
      abort "Recipe 校验失败:\n#{errors.map { |e| "  #{e[:field]} [#{e[:rule]}] #{e[:message]}" }.join("\n")}"
    end

    # Step 3: dry_run 预览（不写 Figma）
    if ARGS["dry_run"] == true
      result = RubyFigmaBridge::Recipe.dry_run(data)
      if ARGS["json"]
        puts JSON.pretty_generate(result)
      else
        puts "Recipe dry_run 预览（#{data['ops'].length} 个操作，未写入 Figma）："
        result[:ops_preview].each do |op|
          puts "  [#{op[:index]}] #{op[:op]} → #{op[:target]} #{op[:detail]}"
        end
        puts ""
        puts "确认无误后，去掉 --dry_run 并加 --confirm=true 执行写入。"
      end
      return
    end

    # Step 4: 写入需要确认门禁
    unless ARGS["confirm"] == true
      result = RubyFigmaBridge::Status.needs_confirm(
        code: "WRITE_NOT_CONFIRMED",
        message: "Recipe 写操作需要用户确认",
        next_action: "rerun with --confirm=true after user confirmation"
      )
      puts JSON.pretty_generate(result) if ARGS["json"]
      abort "写操作确认门禁：请在用户确认后带 --confirm=true 重跑"
    end

    # Step 5: 编译并写入。recipe 产物依赖 FB 及全局 helper，始终且仅注入一次 JS_KIT。
    code = RubyFigmaBridge::Recipe.compile_with_kit(data)
    RubyFigmaBridge::Figma.validate_use_figma_code!(code) # connect 前预检最终代码，含 kit

    p = RubyFigmaBridge.parse_figma_url(ARGS["url"])
    client = RubyFigmaBridge.connect
    figma = RubyFigmaBridge::Figma.new(client, p.file_key, description: "recipe 写操作: #{recipe_path}")
    result = figma.use_figma(code: code, description: "recipe: #{recipe_path}")

    status = RubyFigmaBridge::Status.done(
      code: "RECIPE_APPLIED",
      message: "Recipe 已应用（#{data['ops'].length} 个操作）",
      evidence: [],
      file_key: p.file_key,
      result: result
    )
    puts JSON.pretty_generate(ARGS["json"] ? status : { file_key: p.file_key, result: result })
  rescue RubyFigmaBridge::McpError => e
    status = RubyFigmaBridge::Status.blocked(code: "RECIPE_ERROR", message: e.message)
    puts JSON.pretty_generate(status) if ARGS["json"]
    abort e.message
  end
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
