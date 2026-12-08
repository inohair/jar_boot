#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# restart.sh
# 参数和 start.sh 相同。对每个 jar 先停止，停止成功后再启动。
# 某一个停止失败时，不会再把它拉起来。
# ---------------------------------------------------------------------------

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=lib/boot.sh
source "$SCRIPT_DIR/lib/boot.sh"

args_parse restart "$@"
pname_resolve
config_load
targets_resolve
args_require_single_console

if ((${#TARGET_JARS[@]} == 0)); then
  die "没有可重启的 jar"
fi

if ((OPT_DRY_RUN == 1)); then
  command_print_runtime_env
fi

fail=0
for jar_path in "${TARGET_JARS[@]}"; do
  if ! process_stop_jar "$jar_path"; then
    fail=1
    continue
  fi
  if ! command_start_jar "$jar_path" restart; then
    fail=1
  fi
done

if ((fail != 0)); then
  exit 1
fi
