#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# shutdown.sh
# 停止由本套脚本拉起的 jar，成功后删除对应的 pid 文件。
# 只匹配 -DProcessName 和 jar 文件名都一致的进程，避免误杀其他 java。
# ---------------------------------------------------------------------------

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=lib/boot.sh
source "$SCRIPT_DIR/lib/boot.sh"

args_parse shutdown "$@"
pname_resolve
targets_resolve

if ((${#TARGET_JARS[@]} == 0)); then
  die "没有可停止的 jar"
fi

if ((OPT_DRY_RUN == 1)); then
  command_print_runtime_env
fi

fail=0
for jar_path in "${TARGET_JARS[@]}"; do
  if ! process_stop_jar "$jar_path"; then
    fail=1
  fi
done

if ((fail != 0)); then
  exit 1
fi
