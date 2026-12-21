# Rakefile — 对齐 powertom 发布规范（bundler/gem_tasks 提供 rake release）
# frozen_string_literal: true

require "bundler/gem_tasks"

desc "运行 minitest 测试套件（系统 Ruby）"
task :test do
  sh "./run_tests.sh"
end

desc "运行 RSpec 测试套件（rbenv Ruby）"
task :spec do
  sh "./run_specs.sh"
end

desc "运行全部测试"
task :all_tests => [:test, :spec]

task default: :all_tests
