#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-brief
# @desc 【一条命令出 design-to-code brief】固化自实战流程：design_context(skillNames+sparse补拉)+tokens
#       +code_connect+interactions/motion+screenshot，输出 brief.json + design.png + asset-urls.txt，并打印 fidelity checklist。
# @usage ruby bin/ruby-figma figma-brief "https://www.figma.com/design/<fileKey>/<name>?node-id=1-2" --out_dir=brief-out --with_motion=true
require_relative "../lib/ruby_figma_bridge"
require "json"
require "fileutils"
require "digest"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "out_dir" => "brief-out",
  "with_motion" => false,
  "responsive" => false,   # true=识别 "Name @ 360" 响应式 frame 约定（多打一次 get_metadata）
  "languages" => "typescript",
  "frameworks" => "react",
  "session" => false,       # v0.15.0 编排钩子：true=创建/更新 .ruby-figma-bridge/session.json（session 已存在时默认联动）
  "goal" => nil             # --session 初始化时写入会话目标
}

def main
  target = RubyFigmaBridge.resolve_target(ARGS["url"])
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, target[:file_key],
                                 description: "figma-brief: 生成 design-to-code brief for #{target[:node_id]}")
  FileUtils.mkdir_p(ARGS["out_dir"])
  brief = RubyFigmaBridge.build_brief(figma,
                                  node_id: target[:node_id],
                                  languages: ARGS["languages"],
                                  frameworks: ARGS["frameworks"],
                                  with_motion: ARGS["with_motion"] == true,
                                  responsive_check: ARGS["responsive"] == true || ARGS["responsive"].to_s == "true",
                                  # 截图在 lib 层落地为 PNG，brief.json 只存路径/尺寸元数据，避免 JSON 膨胀
                                  screenshot_out: File.join(ARGS["out_dir"], "design.png"))

  # 资产临时 URL 收集成 curl 清单（官方规则：必须下载到本地再引用）
  urls = RubyFigmaBridge::Util.collect_urls(brief[:design_context])
  File.write(File.join(ARGS["out_dir"], "asset-urls.txt"), urls.map { |u| "curl -fL -o assets/#{Digest::MD5.hexdigest(u)}.bin '#{u}'" }.join("\n"))
  File.write(File.join(ARGS["out_dir"], "brief.json"), JSON.pretty_generate(brief))

  # v0.15.0 编排钩子：--session=true 或 session.json 已存在时，init/record + phase=implement
  # （失败只 warn，不影响 brief 主输出）
  sync_session(File.join(ARGS["out_dir"], "design.png"))

  puts JSON.pretty_generate({
    out_dir: ARGS["out_dir"],
    files: ["brief.json", "design.png", "asset-urls.txt (#{urls.length} 条)"],
    sparse补拉: brief[:sparse_children_batch]&.length,
    screenshot: brief[:screenshot],
    checklist: brief[:fidelity_checklist]
  })
end

def sync_session(design_path)
  sp = RubyFigmaBridge::SessionState.default_path
  want = ARGS["session"] == true || ARGS["session"].to_s == "true"
  return unless want || File.exist?(sp)
  st = RubyFigmaBridge::SessionState.load(sp)
  st = RubyFigmaBridge::SessionState.init(url: ARGS["url"], goal: ARGS["goal"], path: sp) if st.nil?
  st.data["last_design_png"] = design_path if File.exist?(design_path)
  st.record(command: "brief", summary: "brief 已生成: #{ARGS["out_dir"]}/brief.json", metrics: {})
  st.set_phase("implement")
rescue StandardError => e
  warn "figma-brief: session 更新失败（不影响 brief 输出）: #{e.message}"
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
