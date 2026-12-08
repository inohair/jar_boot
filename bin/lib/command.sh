# ---------------------------------------------------------------------------
# command.sh
# 把配置和命令行收成一条 java 命令，再按前台或后台方式启动。
# 后台形式: nohup <命令> >> <日志> 2>&1 &
# 日志路径来自 <boot-jar> 的 -log-file。没配置时仍写到 /dev/null。
# ---------------------------------------------------------------------------

# 把参数打印成可以复制的一行。只用于 dry-run 展示，真正执行仍走数组，避免空格被拆开。
command_format() {
  local part="" piece="" formatted=""
  for part in "$@"; do
    printf -v piece '%q' "$part"
    formatted+="$piece "
  done
  printf '%s' "${formatted% }"
}

# 启动前的公共环境。shutdown 的 dry-run 也用它，因为停进程时不会再套一层 jar 的 <env>。
command_print_runtime_env() {
  printf '环境变量:\n'
  printf '  PROCESS_NAME=%s\n' "$RUNTIME_PNAME"
  if [[ -n "${JAVA_HOME:-}" ]]; then
    printf '  JAVA_HOME=%s\n' "$JAVA_HOME"
  else
    printf '  JAVA_HOME=(未设置，使用 PATH 中的 java)\n'
  fi
  printf '  PATH=%s\n' "$PATH"
}

# 根据已经合并好的 JVM_ARGS 组装 java 命令，结果放在 JAVA_CMD。
command_build_java() {
  local jar_path="$1"
  local java_bin=""

  java_bin=$(java_resolve) || return 1
  JAVA_CMD=("$java_bin")
  if ((${#JVM_ARGS[@]} > 0)); then
    JAVA_CMD+=("${JVM_ARGS[@]}")
  fi
  JAVA_CMD+=(-jar "$jar_path")
}

# 配置里的 <env> 通过 env KEY=VALUE 只作用于这一次 java，不污染当前 shell。
command_fill_launch() {
  LAUNCH_CMD=()
  if ((${#ENV_PAIRS[@]} > 0)); then
    if ! command -v env >/dev/null 2>&1; then
      die "找不到 env 命令，无法应用配置中的环境变量"
    fi
    LAUNCH_CMD+=(env)
    LAUNCH_CMD+=("${ENV_PAIRS[@]}")
  fi
  LAUNCH_CMD+=("${JAVA_CMD[@]}")
}

command_print_start_plan() {
  local jar_path="$1"
  local base="" workdir="" kv=""

  base=$(basename "$jar_path")
  workdir=$(dirname "$jar_path")

  printf '\n========== dry-run: start %s ==========\n' "$base"
  printf '工作目录: %s\n' "$workdir"
  printf '进程名: %s\n' "$RUNTIME_PNAME"
  printf '配置文件: %s\n' "$CONFIG_FILE"
  command_print_runtime_env
  if ((${#ENV_PAIRS[@]} > 0)); then
    printf '配置环境变量:\n'
    for kv in "${ENV_PAIRS[@]}"; do
      printf '  %s\n' "$kv"
    done
  else
    printf '配置环境变量:\n  (无)\n'
  fi

  printf '执行命令:\n  '
  if ((OPT_CONSOLE == 1)); then
    command_format "${LAUNCH_CMD[@]}"
    printf '\n'
    return 0
  fi

  printf 'nohup '
  command_format "${LAUNCH_CMD[@]}"
  if [[ -n "${BOOT_LOG_FILE:-}" ]]; then
    printf ' >> %q 2>&1 &\n' "$BOOT_LOG_FILE"
  else
    printf ' >/dev/null 2>&1 &\n'
  fi
  if [[ -n "${BOOT_LOG_FILE:-}" ]]; then
    printf '日志文件: %s\n' "$BOOT_LOG_FILE"
  else
    printf '日志文件: /dev/null\n'
  fi
  printf 'pid 文件: %s\n' "$(jar_pid_file "$jar_path")"
}

# 按日志路径逐级创建目录，并在文件还不存在时把它建出来。
command_prepare_log_file() {
  local file="$1"
  local dir=""

  dir=$(dirname -- "$file")
  mkdir -p -- "$dir" || die "无法创建日志目录: $dir"
  if [[ -d "$file" ]]; then
    die "日志路径是目录，不能当作文件: $file"
  fi
  if [[ ! -e "$file" ]]; then
    : > "$file" || die "无法创建日志文件: $file"
  fi
}

# 前台运行。调用方保证一次只有一个 jar，否则终端会被多个进程抢占。
command_launch_console() {
  local jar_path="$1"
  local workdir=""
  local oldpwd=""
  local code=0

  workdir=$(dirname "$jar_path")
  oldpwd=$(pwd)
  cd "$workdir" || die "无法进入工作目录: $workdir"
  log_info "前台启动 $(basename "$jar_path")"
  "${LAUNCH_CMD[@]}" || code=$?
  cd "$oldpwd" || die "无法回到目录: $oldpwd"
  return "$code"
}

# 后台运行，并把刚拉起的 pid 写入 bin/run/<jar文件名>.pid。
# set -m + disown 是为了让 start 脚本自己先退出，而不是一直等到 java 结束。
command_launch_background() {
  local jar_path="$1"
  local workdir="" pid_file="" pid="" base=""
  local oldpwd=""

  base=$(basename "$jar_path")
  workdir=$(dirname "$jar_path")
  pid_file=$(jar_pid_file "$jar_path")
  oldpwd=$(pwd)

  command -v nohup >/dev/null 2>&1 || die "找不到 nohup，无法后台启动"
  cd "$workdir" || die "无法进入工作目录: $workdir"
  log_info "后台启动 $base"

  set -m
  if [[ -n "${BOOT_LOG_FILE:-}" ]]; then
    command_prepare_log_file "$BOOT_LOG_FILE"
    nohup "${LAUNCH_CMD[@]}" >> "$BOOT_LOG_FILE" 2>&1 </dev/null &
  else
    nohup "${LAUNCH_CMD[@]}" >/dev/null 2>&1 </dev/null &
  fi
  pid=$!
  disown "$pid" 2>/dev/null || disown 2>/dev/null || true
  set +m

  printf '%s\n' "$pid" > "$pid_file"
  cd "$oldpwd" || die "无法回到目录: $oldpwd"

  # 这里记录的是 nohup 拉起的那个 java。如果应用自己再 fork 一次然后父进程退出，
  # pid 文件里的进程会消失，需要应用侧关掉自守护。
  sleep "$START_CHECK_SECONDS"
  if ! process_pid_alive "$pid"; then
    if [[ -n "${BOOT_LOG_FILE:-}" ]]; then
      log_error "$base 启动后立即退出。请查看日志: $BOOT_LOG_FILE"
    else
      log_error "$base 启动后立即退出。请检查 JDK、jar 和配置；当前未配置 -log-file，输出仍在 /dev/null"
    fi
    rm -f "$pid_file"
    return 1
  fi

  log_info "$base 已启动 pid=$pid"
}

# scene=start：已在运行则跳过。
# scene=restart：调用前应该已经停过；真的还在跑就不再拉起一份。
command_start_jar() {
  local jar_path="$1"
  local scene="${2:-start}"
  local base=""
  local already=0

  base=$(basename "$jar_path")
  process_find_pids "$jar_path"
  if ((${#FOUND_PIDS[@]} > 0)); then
    already=1
  fi

  if ((already == 1 && OPT_DRY_RUN == 0)); then
    if [[ "$scene" == "restart" ]]; then
      log_error "$base 停止后仍在运行 (pid ${FOUND_PIDS[*]})，已取消启动"
      return 1
    fi
    log_warn "$base 已在运行，跳过启动 (pid ${FOUND_PIDS[*]})"
    return 0
  fi

  config_apply_for_jar "$jar_path"
  command_build_java "$jar_path" || return 1
  command_fill_launch

  if ((already == 1 && OPT_DRY_RUN == 1)); then
    if [[ "$scene" == "restart" ]]; then
      log_info "[dry-run] $base 当前仍在运行。真实 restart 会先停止，再执行下面的启动命令"
    else
      log_info "[dry-run] $base 已在运行。真实 start 会跳过，下面仍打印命令便于核对"
    fi
  fi

  if ((OPT_DRY_RUN == 1)); then
    command_print_start_plan "$jar_path"
    return 0
  fi

  if ((OPT_CONSOLE == 1)); then
    command_launch_console "$jar_path"
    return $?
  fi

  command_launch_background "$jar_path"
}
