# ---------------------------------------------------------------------------
# common.sh
# 目录、日志、路径处理和 JDK 定位。不包含启动/停止流程。
# ---------------------------------------------------------------------------

# 后台启动后等待这么多秒，确认进程没有马上退出。
START_CHECK_SECONDS=1

# 先发 SIGTERM，超过这么多秒仍未退出再发 SIGKILL。
STOP_WAIT_SECONDS=10

# 去掉首尾空白。配置行和进程名都会经过这里。
trim() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

# 普通提示走标准输出，警告和错误走标准错误，方便重定向日志。
log_info() {
  printf '[INFO] %s\n' "$*"
}

log_warn() {
  printf '[WARN] %s\n' "$*" >&2
}

log_error() {
  printf '[ERROR] %s\n' "$*" >&2
}

# 打印错误并立刻结束。调用方不用再处理退出码。
die() {
  log_error "$*"
  exit 1
}

# 目录都在 bin 下面。jar 仍放在 bin 的上一级，和 bin 同级。
# boot.sh 在 source 本文件之前已经设置 BOOT_LIB。
boot_init_paths() {
  BOOT_BIN=$(cd "$BOOT_LIB/.." && pwd -P)
  BOOT_HOME=$(cd "$BOOT_BIN/.." && pwd -P)
  BOOT_CONFIG_DIR="$BOOT_BIN/config"
  BOOT_RUN_DIR="$BOOT_BIN/run"
  BOOT_PNAME_DIR="$BOOT_BIN/pname"
  BOOT_ENV_FILE="$BOOT_LIB/env.sh"
}

# 加载 bin/lib/env.sh，并把 JAVA_HOME/bin 放到 PATH 前面。
boot_load_env() {
  if [[ -f "$BOOT_ENV_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$BOOT_ENV_FILE"
  else
    log_warn "未找到环境文件，跳过: $BOOT_ENV_FILE"
  fi

  if [[ -z "${JAVA_HOME:-}" ]]; then
    return 0
  fi

  export JAVA_HOME
  if [[ -d "$JAVA_HOME/bin" ]]; then
    case ":$PATH:" in
      *":$JAVA_HOME/bin:"*) ;;
      *)
        PATH="$JAVA_HOME/bin:$PATH"
        export PATH
        ;;
    esac
  fi
}

# pid 文件放在 bin/run/ 下，目录不存在时先建出来。
boot_prepare_dirs() {
  mkdir -p "$BOOT_RUN_DIR"
}

# 转成绝对路径。调用前要确认目标已经存在，否则 cd 会失败。
path_abs() {
  local target="$1"
  local dir base
  dir=$(cd "$(dirname "$target")" && pwd -P)
  base=$(basename "$target")
  printf '%s\n' "$dir/$base"
}

# 进程匹配按命令行参数整段比较。路径里有空格时，/proc 参数边界会丢，因此直接拒绝。
path_reject_space() {
  local target="$1"
  if [[ "$target" == *" "* ]]; then
    die "路径中不能包含空格: $target"
  fi
}

# 优先用 JAVA_HOME 里的 java。dry-run 时找不到也继续，方便先看命令。
java_resolve() {
  local bin=""

  if [[ -n "${JAVA_HOME:-}" ]]; then
    bin="$JAVA_HOME/bin/java"
    if [[ -x "$bin" ]]; then
      printf '%s\n' "$bin"
      return 0
    fi
    if ((OPT_DRY_RUN == 1)); then
      log_warn "JAVA_HOME 下没有可执行的 java: $bin ，dry-run 暂用命令名 java"
      printf '%s\n' "java"
      return 0
    fi
    log_error "JAVA_HOME 下没有可执行的 java: $bin"
    return 1
  fi

  bin=$(command -v java 2>/dev/null || true)
  if [[ -n "$bin" ]]; then
    printf '%s\n' "$bin"
    return 0
  fi

  if ((OPT_DRY_RUN == 1)); then
    log_warn "未找到 java。可在 bin/lib/env.sh 设置 JAVA_HOME。dry-run 暂用命令名 java"
    printf '%s\n' "java"
    return 0
  fi

  log_error "未找到 java。请在 bin/lib/env.sh 设置 JAVA_HOME，或把 java 加入 PATH"
  return 1
}
