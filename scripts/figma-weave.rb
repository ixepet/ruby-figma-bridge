#!/usr/bin/env ruby
# frozen_string_literal: true
# @command figma-weave
# @desc 【Weave 大成】Figma Weave（原 Weavy）AI 工作流画布的 MCP 能力：
#   list / find / inputs / run / output / cancel  —— 跑已发布的 Weave 工具
#   model / run-model / model-output             —— 直接跑单个 Weave AI 模型（Seedance/Kling/Nano Banana 等）
#   workflows / workflow / catalog / build         —— 读取与搭建 Weave workflow 图
#   report / upload                              —— Weave credits 用量报告 / 上传本地媒体
#   ★ 付费门禁：run / run-model 不带 --ack_cost 时只返回报价（cost_confirmation_required），不花钱；
#     确认价格后带上 --ack_cost=<报价> 才真正执行（动态计价传 -1）。
#   ★ 首次使用前需绑定：浏览器登录 Figma 后打开 https://app.weavy.ai/connect/figma?fuid=1620612753473565639
# @usage ruby bin/ruby-figma figma-weave --cmd=list
#        ruby bin/ruby-figma figma-weave --cmd=find --query="nano banana 2"
#        ruby bin/ruby-figma figma-weave --cmd=inputs --recipe_id=<id>
#        ruby bin/ruby-figma figma-weave --cmd=run --recipe_id=<id> --inputs='[{"nodeId":"...","value":"..."}]'
#        ruby bin/ruby-figma figma-weave --cmd=run --recipe_id=<id> --ack_cost=12   # 确认报价后执行
#        ruby bin/ruby-figma figma-weave --cmd=output --recipe_id=<id> --run_ids='["..."]'
#        ruby bin/ruby-figma figma-weave --cmd=report --action=request
require_relative "../lib/ruby_figma_bridge"
require "json"

ARGS = {
  "cmd" => "list",            # list|find|inputs|run|output|cancel|model|run-model|model-output|workflows|workflow|catalog|report|upload
  "search" => "",
  "query" => "",
  "recipe_id" => "",
  "run_ids" => "",            # JSON 数组字符串
  "inputs" => "",              # JSON 数组字符串
  "input" => "",               # JSON 对象字符串（run-model）
  "model_id" => "",
  "prediction_ids" => "",     # JSON 数组字符串
  "workflow_id" => "",
  "ack_cost" => "",           # run/run-model 的价格确认（数字字符串，动态计价传 -1）
  "action" => "request",      # report: request|status
  "report_id" => "",
  "report_email" => false
}

def parse_json_arg(raw, what)
  return nil if raw.to_s.empty?
  JSON.parse(raw)
rescue JSON::ParserError
  abort "#{what} 不是合法 JSON: #{raw}"
end

def guarded(figma, res)
  RubyFigmaBridge.weave_guard(res)
rescue RubyFigmaBridge::McpError
  raise
end

def main
  client = RubyFigmaBridge.connect
  figma = RubyFigmaBridge::Figma.new(client, "") # weave 工具是账号级，不需要 fileKey
  cmd = ARGS["cmd"]
  res =
    case cmd
    when "list"       then guarded(figma, figma.weave_list_tools(ARGS["search"].to_s.empty? ? nil : ARGS["search"]))
    when "find"       then guarded(figma, figma.weave_find_model(query: ARGS["query"]))
    when "inputs"     then guarded(figma, figma.weave_tool_inputs(recipe_id: ARGS["recipe_id"]))
    when "run"
      inputs = parse_json_arg(ARGS["inputs"], "--inputs")
      ack = ARGS["ack_cost"].to_s.empty? ? nil : ARGS["ack_cost"].to_i
      r = guarded(figma, figma.weave_run_tool(recipe_id: ARGS["recipe_id"], inputs: inputs, acknowledged_cost: ack))
      if JSON.generate(r).include?("cost_confirmation_required")
        warn "💰 这是付费 run，以上为报价（未执行）。确认后请带上 --ack_cost=<报价数字> 再跑一次；动态计价传 -1。"
      end
      r
    when "output"    then guarded(figma, figma.weave_run_output(recipe_id: ARGS["recipe_id"], run_ids: parse_json_arg(ARGS["run_ids"], "--run_ids")))
    when "cancel"    then guarded(figma, figma.weave_cancel_run(recipe_id: ARGS["recipe_id"], run_ids: parse_json_arg(ARGS["run_ids"], "--run_ids")))
    when "model"      then guarded(figma, figma.weave_find_model(query: ARGS["query"]))
    when "run-model"
      input = parse_json_arg(ARGS["input"], "--input") || {}
      ack = ARGS["ack_cost"].to_s.empty? ? nil : ARGS["ack_cost"].to_i
      r = guarded(figma, figma.weave_run_model(id: ARGS["model_id"], input: input, acknowledged_cost: ack))
      if JSON.generate(r).include?("cost_confirmation_required")
        warn "💰 这是付费模型调用，以上为报价（未执行）。确认后带 --ack_cost=<报价数字> 重跑；动态计价传 -1。"
      end
      r
    when "model-output" then guarded(figma, figma.weave_model_output(prediction_ids: parse_json_arg(ARGS["prediction_ids"], "--prediction_ids") || []))
    when "workflows"    then guarded(figma, figma.weave_search_workspace(ARGS["search"].to_s.empty? ? nil : ARGS["search"]))
    when "workflow"     then guarded(figma, figma.weave_get_workflow(workflow_id: ARGS["workflow_id"]))
    when "catalog"      then guarded(figma, figma.weave_node_catalog)
    when "report"
      guarded(figma, figma.weave_report(action: ARGS["action"], report_id: ARGS["report_id"].to_s.empty? ? nil : ARGS["report_id"], send_email: ARGS["report_email"] == true))
    when "upload"
      r = guarded(figma, figma.weave_upload_asset)
      warn "按返回的 submitUrl 用 multipart/form-data 上传本地文件（curl -f -F \"file=@/path\" -H \"X-Weave-Upload-Token: <token>\" <submitUrl>），token 约 10 分钟有效。"
      r
    else
      abort "未知子命令: #{cmd}（见脚本头部注释）"
    end
  puts JSON.pretty_generate(res)
end

if __FILE__ == $PROGRAM_NAME || ENV["RUBY_FIGMA_BRIDGE_CLI"]
  ARGS.merge!(RubyFigmaBridge::Args.parse(ARGV)) unless ARGV.empty?
  main
end
