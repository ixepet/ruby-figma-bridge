# figma-bridge.gemspec
# Gem 打包配置（Phase 4）
require_relative "lib/ruby_figma_bridge/version"

Gem::Specification.new do |s|
  s.name        = "ruby-figma-bridge"
  s.version     = RubyFigmaBridge::VERSION
  s.summary     = "Figma MCP bridge with design-to-code workflow, fidelity gates and layer lint"
  s.description = "Ruby CLI for Figma MCP: design brief generation, pixel diff, layer organization lint, " \
                  "session snapshot/diff for human-AI collaboration safety, and skill export."
  s.authors     = ["weisun"]
  s.email       = ["weisun@localhost"]
  s.license     = "MIT"
  s.homepage    = "https://github.com/ixepet/ruby-figma-bridge"
  s.required_ruby_version = ">= 2.6"

  s.files = Dir[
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
  s.bindir      = "bin"
  s.executables = ["ruby-figma-bridge"]
  s.require_paths = ["lib"]

  s.add_dependency "toml-rb", ">= 2.2", "< 7.0"
  s.add_dependency "rexml", ">= 3.2", "< 4.0"

  s.metadata["rubygems_mfa_required"] = "true"
  s.metadata["source_code_uri"] = "https://github.com/ixepet/ruby-figma-bridge"
  s.metadata["changelog_uri"] = "https://github.com/ixepet/ruby-figma-bridge/blob/main/CHANGELOG.md"
end
