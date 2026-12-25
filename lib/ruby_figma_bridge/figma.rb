# lib/figma.rb
# 高层 Figma 客户端：读取 config/mcp.toml 建立 MCP 连接（对齐 codex 的 config.toml / claude mcp add），
# 自动 create_session 并把 sessionId 贯穿到所有文件类工具调用（官方约定），
# 方法名与官方 Figma MCP 的工具一一对应（get_design_context / get_screenshot / ...）。

require "json"
require_relative "mcp_client"
require_relative "figma_url"
require_relative "config"
# 注意：figma.rb 与 mcp_client.rb/figma_url.rb/config.rb 同在 lib/ruby_figma_bridge/ 目录，
# require_relative 相对路径保持不变。

module RubyFigmaBridge
  # 旧版常量（向后兼容）：指向项目根 config/ 目录
  # 新代码应使用 Config.find 多级查找（见 lib/ruby_figma_bridge/config.rb）
  CONFIG_TOML = File.expand_path("../../config/mcp.toml", __dir__)
  CONFIG_JSON = File.expand_path("../../config/mcp.json", __dir__)

  # 优先 TOML（对齐 codex config.toml），缺失时兼容旧 JSON
  # 行为：显式 path 时直接加载；否则走 Config 多级查找（Phase 2）
  def self.load_config(path = nil)
    if path.nil? || path.empty?
      cfg, _found_path, _source = Config.load_with_source(nil)
      cfg
    else
      Config.load(path)
    end
  end

  # 新接口：同时返回配置内容、命中的路径和来源（供 doctor 打印）
  def self.load_config_with_source(path = nil)
    Config.load_with_source(path)
  end

  # 兼容 TOML snake_case 与旧 JSON camelCase 键
  def self.cfg_get(h, *keys)
    Config.cfg_get(h, *keys)
  end

  # 建立连接：env_override 环境变量 > use_remote ? remote_url : url；token 取自 ENV[bearer_token_env_var]
  def self.connect(config_path = nil)
    cfg, found_path, source = Config.load_with_source(config_path)
    # 如果命中的是 example 配置，给出警告（example 不应被自动使用）
    if source == :example
      warn "⚠️  警告：正在使用 gem 自带的示例配置（#{found_path}），这通常不是你的真实配置。"
      warn "   请创建 ./.ruby-figma-bridge/mcp.toml 或 ~/.config/ruby-figma-bridge/mcp.toml，或通过 --config=PATH 指定。"
    end
    servers = cfg["mcp_servers"] || cfg["mcpServers"] || {}
    srv = servers["figma"]
    raise McpError, "配置里缺少 [mcp_servers.figma]" unless srv.is_a?(Hash)
    env_key = cfg_get(srv, "env_override", "envOverride").to_s
    url = env_key.empty? ? nil : ENV[env_key]
    url ||= cfg_get(srv, "use_remote", "useRemote") ? cfg_get(srv, "remote_url", "remoteUrl") : cfg_get(srv, "url")
    token_key = cfg_get(srv, "bearer_token_env_var", "bearerTokenEnvVar").to_s
    token = token_key.empty? ? nil : ENV[token_key]
    auth_header = cfg_get(srv, "auth_header", "authHeader").to_s
    auth_header = "auto" if auth_header.empty?
    proxy = cfg_get(srv, "proxy").to_s
    proxy = "env" if proxy.empty?
    info = cfg_get(srv, "client_info", "clientInfo") || {}
    client = McpClient.new(url: url, bearer_token: token, auth_header: auth_header, proxy: proxy,
                           name: info["name"] || "figma-bridge", version: info["version"] || "0.3.0")
    begin
      client.connect!
    rescue SystemCallError, SocketError => e
      hint = if url.to_s.include?("127.0.0.1") || url.to_s.include?("localhost")
               "本地桌面模式连不上 #{url}：请在 Figma 桌面端打开文件 → Dev Mode(Shift+D) → 右侧栏启用 desktop MCP server；\n或改用远程模式：config/mcp.toml 里 use_remote=true 并 export #{token_key}=你的token，也可直接 export #{env_key}=https://mcp.figma.com/mcp"
             else
               "连不上 #{url}：远程模式确认 export #{token_key}=你的 token（OAuth token 走 Bearer；" \
               "个人访问令牌 figd_* 需在配置里加 auth_header = \"x-figma-token\"）"
             end
      raise McpError, "无法连接 Figma MCP server (#{e.message})\n#{hint}"
    end
    client
  end

  class Figma
    # 会带 sessionId 的文件类工具（与官方文档一致）。
    # 维护注意：Figma MCP 新增文件类工具时，需同步把工具名加入此列表，否则调用不会自动携带 sessionId。
    # 可用 figma-doctor --ping 结合 tools/list 人工核对。
    SESSION_TOOLS = %w[
      get_design_context get_screenshot get_metadata get_variable_defs
      get_code_connect_map get_code_connect_suggestions send_code_connect_mappings
      get_context_for_code_connect download_assets upload_assets
      get_comments set_comment_resolved_state search_design_system get_libraries
      get_library_guidelines list_library_guidelines get_interaction_context
      get_motion_context get_figjam use_figma html_to_figma generate_figma_design
      send_code_to_figma create_branch save_file_version send_feedback
    ].freeze

    MAX_USE_FIGMA_CODE_LENGTH = 50_000 # Connector schema 的 maxLength 按 UTF-8 字符数计，不是字节数

    def self.validate_use_figma_code!(code, limit: MAX_USE_FIGMA_CODE_LENGTH)
      text = code.to_s
      length = text.length
      if length > limit
        raise McpError, "use_figma code 长度 #{length} 超过 Connector 上限 #{limit} 个字符；请拆分 recipe/代码，禁止静默截断"
      end
      text
    end

    attr_reader :file_key, :session_id

    def initialize(client, file_key, description: "figma-bridge 任务")
      @client = client
      @file_key = file_key
      @description = description
      @session_id = nil
    end

    def ensure_session!
      return @session_id if @session_id
      # 递归安全：create_session 不在 SESSION_TOOLS 内，call_raw 不会为它再调 ensure_session!
      result = call_raw("create_session", "fileKey" => @file_key, "description" => @description)
      data = McpClient.unwrap(result)
      sid = data["sessionId"] || data["uuid"] || data["id"] || data["session_id"] if data.is_a?(Hash)
      raise McpError, "create_session 未返回 sessionId: #{JSON.generate(result)[0, 500]}" unless sid.is_a?(String) && !sid.empty?
      @session_id = sid
    end

    def call_raw(name, args = {})
      args = args.merge("sessionId" => ensure_session!) if SESSION_TOOLS.include?(name)
      @client.call_tool(name, args)
    end

    # 返回已解包的结构化数据（content 里的 JSON text 会被解析）
    def call(name, args = {})
      McpClient.unwrap(call_raw(name, args))
    end

    # ---- 以下方法名与官方 MCP 工具一一对应 ----
    def get_design_context(node_id:, **opts)
      call("get_design_context", {
        "fileKey" => @file_key, "nodeId" => node_id,
        "clientLanguages" => "typescript", "clientFrameworks" => "react",
        "excludeScreenshot" => false
      }.merge(opts))
    end

    def get_screenshot(node_id:, max_dimension: 2048, contents_only: false, enable_base64: true)
      call("get_screenshot", "fileKey" => @file_key, "nodeId" => node_id,
             "maxDimension" => max_dimension, "contentsOnly" => contents_only,
             "enableBase64Response" => enable_base64)
    end

    def get_metadata(node_id: nil)
      args = { "fileKey" => @file_key }
      args["nodeId"] = node_id if node_id
      call("get_metadata", args)
    end

    def get_variable_defs(node_id:)
      call("get_variable_defs", "fileKey" => @file_key, "nodeId" => node_id)
    end

    def get_code_connect_map(node_id:, code_connect_label: nil)
      args = { "fileKey" => @file_key, "nodeId" => node_id }
      args["codeConnectLabel"] = code_connect_label if code_connect_label
      call("get_code_connect_map", args)
    end

    def get_code_connect_suggestions(node_id:, exclude_mapping_prompt: false)
      call("get_code_connect_suggestions", "fileKey" => @file_key, "nodeId" => node_id,
             "excludeMappingPrompt" => exclude_mapping_prompt)
    end

    def send_code_connect_mappings(node_id:, mappings:, languages: "typescript", frameworks: "react")
      call("send_code_connect_mappings", "fileKey" => @file_key, "nodeId" => node_id,
             "mappings" => mappings, "clientLanguages" => languages, "clientFrameworks" => frameworks)
    end

    def get_context_for_code_connect(node_id:)
      call("get_context_for_code_connect", "fileKey" => @file_key, "nodeId" => node_id)
    end

    def download_assets(node_id:, default_format: nil, default_scale: nil)
      args = { "fileKey" => @file_key, "nodeId" => node_id }
      args["defaultFormat"] = default_format if default_format
      args["defaultScale"] = default_scale if default_scale
      call("download_assets", args)
    end

    def get_comments(node_id: nil, unread_only: nil, resolved: nil, limit: 50, cursor: nil)
      args = { "fileKey" => @file_key, "limit" => limit }
      args["nodeId"] = node_id if node_id
      args["unreadOnly"] = true if unread_only
      args["resolved"] = resolved unless resolved.nil?
      args["cursor"] = cursor if cursor
      call("get_comments", args)
    end

    def set_comment_resolved_state(thread_id:, resolved: true)
      call("set_comment_resolved_state", "fileKey" => @file_key, "threadId" => thread_id, "resolved" => resolved)
    end

    def search_design_system(queries:, include_library_keys: nil)
      args = { "fileKey" => @file_key, "queries" => queries }
      args["includeLibraryKeys"] = include_library_keys if include_library_keys
      call("search_design_system", args)
    end

    def get_libraries(offset: nil)
      args = { "fileKey" => @file_key }
      args["offset"] = offset if offset
      call("get_libraries", args)
    end

    def get_interaction_context(node_id:, mode: "overview", limit: 100)
      call("get_interaction_context", "fileKey" => @file_key, "nodeId" => node_id, "mode" => mode, "limit" => limit)
    end

    def get_motion_context(node_id:, recursive: false)
      call("get_motion_context", "fileKey" => @file_key, "nodeId" => node_id, "recursive" => recursive,
             "clientLanguages" => "typescript", "clientFrameworks" => "react")
    end

    def use_figma(code:, description:, code_limit: MAX_USE_FIGMA_CODE_LENGTH)
      code = self.class.validate_use_figma_code!(code, limit: code_limit)
      call("use_figma", "fileKey" => @file_key, "code" => code, "description" => description)
    end

    def html_to_figma(node_id: nil, css_selector: nil, prompt_id: nil)
      require "securerandom"
      args = { "fileKey" => @file_key, "promptId" => prompt_id || SecureRandom.uuid }
      args["nodeId"] = node_id if node_id
      args["cssSelector"] = css_selector if css_selector
      call("html_to_figma", args)
    end

    def save_file_version(title:, description:)
      call("save_file_version", "fileKey" => @file_key, "title" => title, "description" => description)
    end

    # 与 raw/call 保持一致：返回 unwrap 后的结构化数据，避免外部调用拿到不同形状
    def whoami
      McpClient.unwrap(@client.call_tool("whoami", {}))
    end

    # ================= 以下是“账号级/文件级”的新能力封装 =================

    # 不带 sessionId 的账号级工具（weave / shader 库 / plugin 库 / custom skill / create_new_file 等）
    def raw(name, args = {})
      McpClient.unwrap(@client.call_tool(name, args))
    end

    # ---- 文件级新能力（带 sessionId，走 call）----
    def create_new_file(file_name:, plan_key:, editor_type: "design", project_id: nil)
      args = { "fileName" => file_name, "planKey" => plan_key, "editorType" => editor_type }
      args["projectId"] = project_id if project_id
      raw("create_new_file", args)
    end

    def create_branch(branch_name:)
      call("create_branch", "fileKey" => @file_key, "branchName" => branch_name)
    end

    # 文生图进文件（付费：消耗 Figma AI credits）
    def generate_image(prompt:, model: nil, width: 1024, height: 1024, node_id: nil)
      args = { "fileKey" => @file_key, "prompt" => prompt, "width" => width, "height" => height }
      args["model"] = model if model
      args["nodeId"] = node_id if node_id # 提供则替换该节点的图片 fill
      call("generate_image", args)
    end

    # 文生矢量图标/插画（付费：消耗 Figma AI credits；生成的是可编辑矢量）
    def generate_vector_illustration(prompt:, kind: "illustration", width: 512, height: 512, parent_node_id: nil, current_page_id: nil)
      args = { "fileKey" => @file_key, "prompt" => prompt, "kind" => kind, "width" => width, "height" => height }
      args["parentNodeId"] = parent_node_id if parent_node_id
      args["currentPageId"] = current_page_id if current_page_id
      call("generate_vector_illustration", args)
    end

    # Mermaid → FigJam 图（fileKey 必须是 board 文件）
    def generate_diagram(board_file_key:, name:, mermaid_syntax:, user_intent: nil)
      args = { "fileKey" => board_file_key, "name" => name, "mermaidSyntax" => mermaid_syntax }
      args["userIntent"] = user_intent if user_intent
      call("generate_diagram", args)
    end

    # 上传本地资产进文件（先拿单次 POST 地址，脚本负责上传字节）
    def upload_assets(count:, node_ids: nil, current_page_id: nil, batch_commit: nil)
      args = { "fileKey" => @file_key, "count" => count }
      args["nodeIds"] = node_ids if node_ids
      args["currentPageId"] = current_page_id if current_page_id
      args["batchCommit"] = true if batch_commit
      call("upload_assets", args)
    end

    # 动画关键帧 → MP4（可轮询 jobId）
    def export_video(node_id: nil, job_id: nil, fps: nil, quality: nil, constraint: nil, ttl_seconds: nil)
      args = { "fileKey" => @file_key }
      if job_id
        args["jobId"] = job_id
      else
        args["nodeId"] = node_id
        args["fps"] = fps if fps
        args["quality"] = quality if quality
        args["constraint"] = constraint if constraint
        args["ttlSeconds"] = ttl_seconds if ttl_seconds
      end
      call("export_video", args)
    end

    # 轮询视频导出，直到拿到下载 URL 或超时；返回最终响应
    def poll_video(job_id:, tries: 40, interval: 10)
      tries.times do |i|
        res = export_video(job_id: job_id)
        status = res.is_a?(Hash) ? (res["status"] || res["jobStatus"]) : nil
        url = res.is_a?(Hash) ? (res["downloadUrl"] || res["url"]) : nil
        return res if url || %w[completed failed error].include?(status.to_s.downcase)
        warn "  渲染中… (#{i + 1}/#{tries}) #{status}"
        sleep interval
      end
      export_video(job_id: job_id)
    end

    def list_file_shaders
      call("list_file_shaders", "fileKey" => @file_key)
    end

    # ---- Shader 库（账号级，planKey 来自 whoami）----
    def list_shaders(plan_key:, cursor: nil)
      args = { "planKey" => plan_key }
      args["cursor"] = cursor if cursor
      raw("list_shaders", args)
    end

    def get_shader(id:, version: nil, include_source: false)
      args = { "id" => id, "includeSource" => include_source }
      args["version"] = version if version
      raw("get_shader", args)
    end

    def create_shader(name:, description:, plan_key:, kind:)
      raw("create_shader", "name" => name, "description" => description, "planKey" => plan_key, "kind" => kind)
    end

    def update_shader(id:, kind:, main_ts: nil, name: nil, description: nil, is_animated: nil, uses_mouse: nil, commit_message:, version_description: nil, version_detail: nil)
      files = [{ "path" => "main.ts", "content" => main_ts }] if main_ts
      metadata = {}
      metadata["name"] = name if name
      metadata["description"] = description if description
      metadata["isAnimated"] = is_animated unless is_animated.nil?
      metadata["usesMouse"] = uses_mouse unless uses_mouse.nil?
      args = { "id" => id, "kind" => kind, "commitMessage" => commit_message }
      args["files"] = files if files
      args["metadata"] = metadata unless metadata.empty?
      args["versionDescription"] = version_description if version_description
      args["versionDetail"] = version_detail if version_detail
      raw("update_shader", args)
    end

    # ---- 生成式插件库（账号级）----
    def list_generative_plugins(plan_key:, cursor: nil)
      args = { "planKey" => plan_key }
      args["cursor"] = cursor if cursor
      raw("list_generative_plugins", args)
    end

    def get_generative_plugin(id:, version: nil, include_source: false)
      args = { "id" => id, "includeSource" => include_source }
      args["version"] = version if version
      raw("get_generative_plugin", args)
    end

    def create_generative_plugin(name:, description:, plan_key:)
      raw("create_generative_plugin", "name" => name, "description" => description, "planKey" => plan_key)
    end

    def update_generative_plugin(id:, commit_message:, files: nil, name: nil, description: nil, version_description: nil, version_detail: nil)
      args = { "id" => id, "commitMessage" => commit_message }
      args["files"] = files if files # [{"path"=>"code.ts","content"=>...}]
      metadata = {}
      metadata["name"] = name if name
      metadata["description"] = description if description
      args["metadata"] = metadata unless metadata.empty?
      args["versionDescription"] = version_description if version_description
      args["versionDetail"] = version_detail if version_detail
      raw("update_generative_plugin", args)
    end

    # ---- 个人 Custom Skill（账号级；创建前必须人工确认预览）----
    def create_custom_skill(name:, description:, body:, plan_key:)
      raw("create_custom_skill", "name" => name, "description" => description, "body" => body, "planKey" => plan_key)
    end

    def edit_custom_skill(skill_id:, name:, description:, body:)
      raw("edit_custom_skill", "skill_id" => skill_id, "name" => name, "description" => description, "body" => body)
    end

    # ---- Weave（Figma AI 工作流画布；账号需先在 app.weavy.ai/connect/figma 绑定）----
    def weave_list_tools(search = nil)
      raw("weave_list_tools", search ? { "search" => search } : {})
    end

    def weave_tool_inputs(recipe_id:, version: nil)
      args = { "recipeId" => recipe_id }
      args["version"] = version if version
      raw("weave_get_tool_inputs", args)
    end

    def weave_run_tool(recipe_id:, inputs: nil, version: nil, number_of_runs: nil, acknowledged_cost: nil)
      args = { "recipeId" => recipe_id }
      args["inputs"] = inputs if inputs
      args["version"] = version if version
      args["numberOfRuns"] = number_of_runs if number_of_runs
      args["acknowledgedCost"] = acknowledged_cost if acknowledged_cost
      raw("weave_run_tool", args)
    end

    def weave_run_output(recipe_id:, run_ids: nil)
      args = { "recipeId" => recipe_id }
      args["runIds"] = run_ids if run_ids
      raw("weave_get_tool_run_output", args)
    end

    def weave_cancel_run(recipe_id:, run_ids: nil)
      args = { "recipeId" => recipe_id }
      args["runIds"] = run_ids if run_ids
      raw("weave_cancel_tool_run", args)
    end

    def weave_find_model(query:)
      raw("weave_find_model", "query" => query)
    end

    def weave_run_model(id:, input:, acknowledged_cost: nil)
      args = { "id" => id, "input" => input }
      args["acknowledgedCost"] = acknowledged_cost if acknowledged_cost
      raw("weave_run_model", args)
    end

    def weave_model_output(prediction_ids:)
      raw("weave_get_model_run_output", "predictionIds" => prediction_ids)
    end

    def weave_search_workspace(search = nil)
      raw("weave_search_workspace", search ? { "search" => search } : {})
    end

    def weave_get_workflow(workflow_id:, node_ids: nil, render_outputs: nil)
      args = { "workflowId" => workflow_id }
      args["nodeIds"] = node_ids if node_ids
      args["renderOutputs"] = true if render_outputs
      raw("weave_get_workflow", args)
    end

    def weave_node_catalog(node_type_ids = nil)
      raw("weave_get_node_catalog", node_type_ids ? { "nodeTypeIds" => node_type_ids } : {})
    end

    def weave_build_workflow(args)
      raw("weave_build_workflow", args)
    end

    def weave_upload_asset
      raw("weave_upload_asset", {})
    end

    def weave_report(action:, report_type: "credit_usage", start_date: nil, end_date: nil, send_email: false, report_id: nil)
      args = { "action" => action, "reportType" => report_type }
      args["startDate"] = start_date if start_date
      args["endDate"] = end_date if end_date
      args["sendEmail"] = true if send_email
      args["reportId"] = report_id if report_id
      raw("weave_request_report", args)
    end
  end

  # whoami 解析出默认 planKey（优先 admin/member 且可写）
  def self.default_plan_key(client)
    data = McpClient.unwrap(client.call_tool("whoami", {}))
    data = data["whoami"] if data.is_a?(Hash) && data["whoami"].is_a?(Hash)
    plans = (data.is_a?(Hash) ? data["plans"] : nil) || []
    writable = plans.select { |p| %w[admin member].include?(p["role"].to_s) }
    pool = writable.empty? ? plans : writable
    raise McpError, "whoami 未返回可用 plan：#{JSON.generate(data)[0, 300]}" if pool.empty?
    pool.first["key"]
  end

  # Weave 未绑定时的友好提示
  WEAVE_LINK_HINT = "Weave 尚未绑定你的 Figma 账号：请用浏览器登录 Figma 后打开 https://app.weavy.ai/connect/figma?fuid=1620612753473565639 完成绑定，再重试。".freeze

  def self.weave_guard(result)
    s = JSON.generate(result)
    if s.include?("haven't linked") || s.include?("connect/figma")
      raise McpError, "Weave 未绑定。#{WEAVE_LINK_HINT}"
    end
    result
  end
end
