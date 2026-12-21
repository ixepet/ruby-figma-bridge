# Rakefile — 常用任务
require "rake"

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

desc "构建 gem 包"
task :build do
  sh "gem build ruby-figma-bridge.gemspec"
end

desc "构建并安装到本地"
task :install => :build do
  sh "gem install --local ./ruby-figma-bridge-*.gem"
end

task :default => :all_tests
