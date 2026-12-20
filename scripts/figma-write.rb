#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-write
# @desc 【写操作模板】对应官方 skill `figma-use`：用 Figma Plugin API 的 JS 读写 Figma
#       （新建/修改设计、建变量、修 auto-layout、加 annotation、同步代码到 Figma 等）。
#       注意：Inter 字体用 "Semi Bold"/"Extra Bold"（带空格）；切页必须 await figma.setCurrentPageAsync(page)。
# @usage 修改 ARGS 后: ruby scripts/figma-write.rb
#        或 CLI: ruby bin/figma figma-write "<url>" --code_file=fix.js --with_kit=true --confirm=true
#        写操作安全门禁（v0.6 安全模型）：必须显式 --confirm=true 才会执行，
#        代表«用户已确认本次写操作»；未经确认禁止写 Figma，用户手动修改永不覆盖。
require_relative "../lib/figma_bridge"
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
  "with_kit" => false,  # true 时自动前置 FigmaBridge::JS_KIT（字体回退/坐标校正/遮盖文字/变量绑定等久经考验的辅助函数）
  "confirm" => false    # 写操作确认门禁：必须显式 --confirm=true 才执行
}

def main
  unless ARGS["confirm"] == true
    abort <<~MSG
      figma-write 是写操作，已启用确认门禁（v0.6 安全模型）。
      请在用户明确确认本次写操作后，带 --confirm=true 重跑：
        ruby bin/figma figma-write "<url>" --code_file=fix.js --with_kit=true --confirm=true
      安全协议：用户手动修改永不覆盖；如涉及«应用到所有相关页面»，先跑 figma-sync 出报告并询问«新建 frame 还是覆盖原图»。
    MSG
  end
  p = FigmaBridge.parse_figma_url(ARGS["url"])
  code = ARGS["code"].to_s
  code = File.read(ARGS["code_file"]) if ARGS["code_file"].to_s != ""
  code = FigmaBridge::JS_KIT + "\n" + code if ARGS["with_kit"] == true
  client = FigmaBridge.connect
  figma = FigmaBridge::Figma.new(client, p.file_key, description: "figma-use 写操作: #{ARGS['description']}")
  result = figma.use_figma(code: code, description: ARGS["description"])
  puts JSON.pretty_generate({ file_key: p.file_key, result: result })
end

if __FILE__ == $PROGRAM_NAME || ENV["FIGMA_BRIDGE_CLI"]
  ARGS.merge!(FigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
