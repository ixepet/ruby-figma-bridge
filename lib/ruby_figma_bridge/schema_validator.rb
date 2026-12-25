# lib/ruby_figma_bridge/schema_validator.rb
# JSON Schema 校验器（第三篇）：
# 优先使用 json_schemer（若已安装），否则使用内置的简化校验。
# 校验失败返回 {error: {code, field, rule, message}} 格式。

require "json"
require_relative "recipe"

module RubyFigmaBridge
  module SchemaValidator
    # Schema 文件目录
    def self.schemas_dir
      File.expand_path("../../schemas", __dir__)
    end

    def self.load_schema(name)
      path = File.join(schemas_dir, name)
      raise McpError, "Schema 文件不存在: #{path}" unless File.exist?(path)
      JSON.parse(File.read(path))
    end

    # 校验数据是否符合 schema
    # 返回 [] 表示通过，否则返回错误数组 [{field, rule, message}]
    def self.validate(data, schema_name)
      schema = load_schema(schema_name)
      # recipe 有逐 op 的语义规则（targets/position/sizing 等），通用简化器无法完整表达。
      # 两个入口统一走 canonical validator，避免“一个接受、另一个拒绝”。
      return Recipe.validate_schema(data) if schema["$id"] == "recipe-v1.json"

      # 优先使用 json_schemer
      if json_schemer_available?
        validate_with_json_schemer(data, schema)
      else
        # 内置简化校验（覆盖基本类型/必填/枚举）
        validate_builtin(data, schema)
      end
    end

    def self.json_schemer_available?
      require "json_schemer"
      true
    rescue LoadError
      false
    end

    def self.validate_with_json_schemer(data, schema)
      schemer = JSONSchemer.schema(schema)
      schemer.validate(data).map do |error|
        {
          field: error["data_pointer"] || "",
          rule: error["type"] || "validation",
          message: error["error"] || "validation failed"
        }
      end
    end

    # 内置简化校验器（不依赖外部 gem）
    def self.validate_builtin(data, schema, path = "")
      errors = []
      return errors unless schema.is_a?(Hash)

      # type 检查
      if schema["type"]
        expected = schema["type"]
        actual = json_type(data)
        if expected.is_a?(Array)
          unless expected.include?(actual)
            errors << { field: path, rule: "type", message: "期望类型 #{expected.join('|')}，实际 #{actual}" }
          end
        elsif expected != actual
          errors << { field: path, rule: "type", message: "期望类型 #{expected}，实际 #{actual}" }
          return errors # 类型不对就不再深入
        end
      end

      # const 检查
      if schema.key?("const") && data != schema["const"]
        errors << { field: path, rule: "const", message: "期望 #{schema['const'].inspect}，实际 #{data.inspect}" }
      end

      # enum 检查
      if schema["enum"] && !schema["enum"].include?(data)
        errors << { field: path, rule: "enum", message: "必须是 #{schema['enum'].inspect} 之一" }
      end

      # pattern 检查（字符串）
      if schema["pattern"] && data.is_a?(String)
        unless data.match?(Regexp.new(schema["pattern"]))
          errors << { field: path, rule: "pattern", message: "不匹配模式 #{schema['pattern']}" }
        end
      end

      #对象检查
      if data.is_a?(Hash)
        # required
        (schema["required"] || []).each do |key|
          unless data.key?(key)
            errors << { field: "#{path}/#{key}", rule: "required", message: "缺少必填字段" }
          end
        end

        # properties 递归
        (schema["properties"] || {}).each do |key, prop_schema|
          next unless data.key?(key)
          errors.concat(validate_builtin(data[key], prop_schema, "#{path}/#{key}"))
        end

        # additionalProperties: false
        if schema["additionalProperties"] == false
          known = (schema["properties"] || {}).keys
          data.keys.each do |key|
            next if known.include?(key)
            errors << { field: "#{path}/#{key}", rule: "additionalProperties", message: "未知字段" }
          end
        end
      end

      # 数组检查
      if data.is_a?(Array) && schema["items"]
        data.each_with_index do |item, i|
          errors.concat(validate_builtin(item, schema["items"], "#{path}/#{i}"))
        end
      end

      errors
    end

    def self.json_type(data)
      case data
      when Hash then "object"
      when Array then "array"
      when String then "string"
      when Integer, Float then "number"
      when TrueClass, FalseClass then "boolean"
      when NilClass then "null"
      else "unknown"
      end
    end

    # 格式化校验错误为标准错误响应
    def self.format_errors(errors, code: "SCHEMA_INVALID")
      return nil if errors.empty?
      first = errors.first
      {
        error: {
          code: code,
          field: first[:field],
          rule: first[:rule],
          message: first[:message],
          all_errors: errors
        }
      }
    end
  end
end
