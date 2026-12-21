# spec/spec_helper.rb — RSpec 配置
# 运行: RBENV_VERSION=4.0.9 rspec  （RSpec 需 rbenv Ruby >= 3.x）
# 或: ./run_specs.sh

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "ruby_figma_bridge"

RSpec.configure do |config|
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.shared_context_metadata_behavior = :apply_to_host_groups
  config.filter_run_when_matching :focus
  config.example_status_persistence_file_path = "spec/examples.txt"
  config.disable_monkey_patching!
  config.order = :random
  Kernel.srand config.seed
end
