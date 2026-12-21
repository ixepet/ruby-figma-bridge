# ruby-figma-bridge.gemspec
# Gem 打包配置（对齐 powertom 发布规范）
# frozen_string_literal: true

require_relative "lib/ruby_figma_bridge/version"

Gem::Specification.new do |spec|
  spec.name        = "ruby-figma-bridge"
  spec.version     = RubyFigmaBridge::VERSION
  spec.authors     = ["weisun"]
  spec.summary     = "Figma MCP bridge: design-to-code workflow, region diff attribution, orchestration scaffolding for weaker LLMs"
  spec.description = <<~DESC.strip
    Ruby CLI for Figma MCP: REST + MCP dual channels, design brief generation, perceptual and
    batch pixel diff with per-region text attribution (offset/color/missing/extra), layer
    organization lint, session snapshot/diff for human-AI collaboration safety, recipe compiler,
    per-frame session state with a one-shot round pipeline and token-budget design output,
    and skill export — built to compensate for weaker models' vision and context-orchestration gaps.
  DESC
  spec.license     = "BSD-3-Clause"
  spec.homepage    = "https://github.com/ixepet/ruby-figma-bridge"
  spec.metadata = {
    "homepage_uri"           => spec.homepage,
    "bug_tracker_uri"        => "#{spec.homepage}/issues",
    "changelog_uri"          => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "source_code_uri"        => spec.homepage,
    "documentation_uri"      => "#{spec.homepage}/blob/main/README.md",
    "rubygems_mfa_required"  => "true"
  }

  # 代码在 Ruby 2.6.10 和 4.0.9 均验证兼容
  spec.required_ruby_version = ">= 2.6"

  spec.bindir      = "bin"
  spec.executables = ["ruby-figma-bridge"]
  spec.files = Dir[
    "bin/*",
    "lib/**/*.rb",
    "scripts/*.rb",
    "config/mcp.example.toml",
    "skills/**/*",
    "schemas/*.json",
    "heuristics/**/*",
    "README.md",
    "CHANGELOG.md",
    "LICENSE"
  ]
  spec.extra_rdoc_files = %w[README.md LICENSE CHANGELOG.md]
  spec.require_paths = ["lib"]

  spec.add_dependency "toml-rb", ">= 2.2", "< 7.0"
  spec.add_dependency "rexml", ">= 3.2", "< 4.0"
  spec.add_dependency "chunky_png", ">= 1.4", "< 2.0"
end
