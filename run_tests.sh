#!/usr/bin/env bash
# run_tests.sh — 一次跑全部测试
set -euo pipefail
cd "$(dirname "$0")"
ruby test/test_url.rb
ruby test/test_args.rb
ruby test/test_mcp_client.rb
ruby test/test_config.rb
ruby test/test_config_lookup.rb
ruby test/test_pixel_diff.rb
ruby test/test_bridge_flow.rb
ruby test/test_layer_lint.rb
ruby test/test_session_diff.rb
ruby test/test_scripts.rb
echo "ALL TESTS PASSED"
