#!/usr/bin/env bash
# run_specs.sh — 用 rbenv Ruby（>= 3.x，含 RSpec）跑 RSpec 测试套件
# 系统 Ruby 2.6.10 不含 RSpec；rbenv 的 4.0.9 已安装 RSpec 3.13。
set -euo pipefail
cd "$(dirname "$0")"

RUBY_BIN="/Users/weisun/.rbenv/shims/ruby"
if [ ! -x "$RUBY_BIN" ]; then
  echo "错误: 找不到 rbenv Ruby: $RUBY_BIN"
  echo "请确保 rbenv 已安装且有 Ruby >= 3.x（含 RSpec）"
  exit 1
fi

RBENV_VERSION=4.0.9 "$RUBY_BIN" -S rspec "$@"
echo "ALL SPECS PASSED"
