#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# status.sh
# 查看和 bin 同级 jar 的运行状态和监听端口。
# 不带参数时检查全部。输出列：name、pid、status、ports。
# ---------------------------------------------------------------------------

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=lib/boot.sh
source "$SCRIPT_DIR/lib/boot.sh"

args_parse status "$@"
pname_resolve
targets_resolve
status_print_report
