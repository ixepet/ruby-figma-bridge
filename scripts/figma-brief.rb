#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-brief
# @desc 【一条命令出 design-to-code brief】固化自实战流程：design_context(skillNames+sparse补拉)+tokens
#       +code_connect+interactions/motion+screenshot，输出 brief.json + design.png + asset-urls.txt，并打印 fidelity checklist。
# @usage ruby bin/figma figma-brief "https://www.figma.com/design/<fileKey>/<name>?node-id=1-2" --out_dir=brief-out --with_motion=true
require_relative "../lib/figma_bridge"
require "json"
require "base64"
require "fileutils"
require "digest"

ARGS = {
  "url" => "https://www.figma.com/design/REPLACE_ME/FileName?node-id=1-2",
  "out_dir" => "brief-out",
  "with_motion" => false,
  "languages" => "typescript",
  "frameworks" => "react"
}

def main
  target = FigmaBridge.resolve_target(ARGS["url"])
  client = FigmaBridge.connect
  figma = FigmaBridge::Figma.new(client, target[:file_key],
                                 description: "figma-brief: 生成 design-to-code brief for #{target[:node_id]}")
  brief = FigmaBridge.build_brief(figma,
                                  node_id: target[:node_id],
                                  languages: ARGS["languages"],
                                  frameworks: ARGS["frameworks"],
                                  with_motion: ARGS["with_motion"] == true)
  FileUtils.mkdir_p(ARGS["out_dir"])

  # 截图落地（base64 → PNG），避免 brief.json 过大
  b64 = FigmaBridge::Util.find_base64(brief[:screenshot])
  if b64
    File.binwrite(File.join(ARGS["out_dir"], "design.png"), Base64.decode64(b64))
    brief[:screenshot] = "已落地为 #{ARGS['out_dir']}/design.png（base64 已移除）"
  end
  # 资产临时 URL 收集成 curl 清单（官方规则：必须下载到本地再引用）
  urls = FigmaBridge::Util.collect_urls(brief[:design_context])
  File.write(File.join(ARGS["out_dir"], "asset-urls.txt"), urls.map { |u| "curl -fL -o assets/#{Digest::MD5.hexdigest(u)}.bin '#{u}'" }.join("\n"))
  File.write(File.join(ARGS["out_dir"], "brief.json"), JSON.pretty_generate(brief))

  puts JSON.pretty_generate({
    out_dir: ARGS["out_dir"],
    files: ["brief.json", "design.png", "asset-urls.txt (#{urls.length} 条)"],
    sparse补拉: brief[:sparse_children_batch]&.length,
    checklist: brief[:fidelity_checklist]
  })
end

if __FILE__ == $PROGRAM_NAME || ENV["FIGMA_BRIDGE_CLI"]
  ARGS.merge!(FigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
