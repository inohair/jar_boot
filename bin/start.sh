#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# start.sh
# 启动 jar。
#   all                 启动和 bin 同级的全部 jar
#   <jar名>             启动和 bin 同级的指定 jar，没有就报错
#   ext <jar路径>       启动其他位置的 jar
# 默认后台运行，并把 pid 写到 bin/run/<jar文件名>.pid。--console 改为前台。
# ---------------------------------------------------------------------------

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=lib/boot.sh
source "$SCRIPT_DIR/lib/boot.sh"

args_parse start "$@"
pname_resolve
config_load
targets_resolve
args_require_single_console

if ((${#TARGET_JARS[@]} == 0)); then
  die "没有可启动的 jar"
fi

fail=0
for jar_path in "${TARGET_JARS[@]}"; do
  if ! command_start_jar "$jar_path" start; then
    fail=1
  fi
done

if ((fail != 0)); then
  exit 1
fi
