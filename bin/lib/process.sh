# ---------------------------------------------------------------------------
# process.sh
# 用 pid 文件和命令行里的 -DProcessName 判断进程是不是这套脚本启动的。
# 停止时两者都要核对 jar 文件名，避免只凭一个数字误杀。
# ---------------------------------------------------------------------------

# 判断 pid 是否还活着。不发送信号。
process_pid_alive() {
  local pid="$1"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  kill -0 "$pid" 2>/dev/null
}

# 读出一条命令行，参数之间用空格分隔。优先 /proc，没有时退回 ps。
process_cmdline() {
  local pid="$1"
  local cmdline=""

  if [[ -r "/proc/$pid/cmdline" ]]; then
    cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)
  else
    cmdline=$(ps -p "$pid" -o args= 2>/dev/null || true)
  fi

  cmdline=${cmdline//$'\t'/ }
  printf '%s\n' "$cmdline"
}

# 固定字符串匹配一个完整参数，不用 shell 通配，避免进程名或路径里的符号被当成模式。
process_has_token() {
  local cmdline="$1"
  local token="$2"
  printf ' %s ' "$cmdline" | grep -F -q -- " $token "
}

# 必须同时命中进程名和 jar。jar 按绝对路径或文件名整段匹配。
process_matches() {
  local cmdline="$1"
  local jar_path="$2"
  local base=""

  base=$(basename "$jar_path")
  process_has_token "$cmdline" "-DProcessName=${RUNTIME_PNAME}" || return 1
  if process_has_token "$cmdline" "$jar_path"; then
    return 0
  fi
  process_has_token "$cmdline" "$base"
}

process_read_pid_file() {
  local file="$1"
  local pid=""
  [[ -f "$file" ]] || return 1
  IFS= read -r pid < "$file" || true
  pid=${pid//$'\r'/}
  pid=$(trim "$pid")
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  printf '%s\n' "$pid"
}

# 列出带 -DProcessName= 的 java 进程，输出 "pid<TAB>命令行"。
process_list_from_proc() {
  local dir="" pid="" cmdline=""
  local restore_nullglob=0

  if ! shopt -q nullglob; then
    restore_nullglob=1
    shopt -s nullglob
  fi

  for dir in /proc/[0-9]*; do
    pid=${dir##*/}
    [[ -r "$dir/cmdline" ]] || continue
    cmdline=$(tr '\0' ' ' < "$dir/cmdline" 2>/dev/null || true)
    cmdline=${cmdline//$'\t'/ }
    [[ "$cmdline" == *"-DProcessName="* ]] || continue
    printf '%s\t%s\n' "$pid" "$cmdline"
  done

  if ((restore_nullglob == 1)); then
    shopt -u nullglob
  fi
}

# 列出带 -DProcessName= 的 java 进程，输出 "pid<TAB>命令行"。
process_list_marked() {
  local pid="" cmdline=""

  if [[ -d /proc/$$ ]]; then
    process_list_from_proc
    return 0
  fi

  while read -r pid cmdline; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    [[ "$cmdline" == *"-DProcessName="* ]] || continue
    printf '%s\t%s\n' "$pid" "$cmdline"
  done < <(ps -eo pid=,args= 2>/dev/null || true)
}

# 结果写入 FOUND_PIDS。pid 文件里的进程优先，再用进程表补漏和去重。
process_find_pids() {
  local jar_path="$1"
  local pid_file="" pid="" cmdline=""
  local -A seen=()

  FOUND_PIDS=()
  pid_file=$(jar_pid_file "$jar_path")

  if pid=$(process_read_pid_file "$pid_file"); then
    if process_pid_alive "$pid"; then
      cmdline=$(process_cmdline "$pid")
      if process_matches "$cmdline" "$jar_path"; then
        FOUND_PIDS+=("$pid")
        seen[$pid]=1
      fi
    fi
  fi

  while IFS=$'\t' read -r pid cmdline; do
    [[ -n "$pid" ]] || continue
    [[ -n "${seen[$pid]+x}" ]] && continue
    if process_matches "$cmdline" "$jar_path"; then
      FOUND_PIDS+=("$pid")
      seen[$pid]=1
    fi
  done < <(process_list_marked)
}

# 从监听地址取出端口，兼容 0.0.0.0:8080、*:8080、[::]:8080。
port_from_listen_addr() {
  local addr="$1"
  addr=${addr//[\[\]]/}
  printf '%s\n' "${addr##*:}"
}

ports_collect_ss() {
  local pid="$1"
  command -v ss >/dev/null 2>&1 || return 0
  ss -lntnpH 2>/dev/null | awk -v pid="$pid" '
    index($0, "pid=" pid ",") || index($0, "pid=" pid ")") {
      addr = $4
      gsub(/[\[\]]/, "", addr)
      n = split(addr, parts, ":")
      if (parts[n] ~ /^[0-9]+$/) {
        print parts[n]
      }
    }
  '
}

ports_collect_netstat() {
  local pid="$1"
  command -v netstat >/dev/null 2>&1 || return 0
  netstat -lntnp 2>/dev/null | awk -v pid="$pid" '
    $NF ~ "^" pid "/" {
      addr = $4
      gsub(/[\[\]]/, "", addr)
      n = split(addr, parts, ":")
      if (parts[n] ~ /^[0-9]+$/) {
        print parts[n]
      }
    }
  '
}

ports_collect_lsof() {
  local pid="$1"
  command -v lsof >/dev/null 2>&1 || return 0
  lsof -nP -a -p "$pid" -iTCP -sTCP:LISTEN 2>/dev/null | awk '
    NR > 1 {
      for (i = 1; i <= NF; i++) {
        if ($i ~ /:[0-9]+$/) {
          addr = $i
          gsub(/[\[\]]/, "", addr)
          n = split(addr, parts, ":")
          if (parts[n] ~ /^[0-9]+$/) {
            print parts[n]
          }
        }
      }
    }
  '
}

# 合并 ss / netstat / lsof 的结果，去重后用逗号串起来。没有端口时返回空。
process_listening_ports() {
  local pid="$1"
  {
    ports_collect_ss "$pid" || true
    ports_collect_netstat "$pid" || true
    ports_collect_lsof "$pid" || true
  } | awk '
    $0 ~ /^[0-9]+$/ && !seen[$0]++ {
      ports[++count] = $0 + 0
    }
    END {
      for (i = 1; i <= count; i++) {
        for (j = i + 1; j <= count; j++) {
          if (ports[j] < ports[i]) {
            tmp = ports[i]
            ports[i] = ports[j]
            ports[j] = tmp
          }
        }
      }
      for (i = 1; i <= count; i++) {
        if (i > 1) {
          printf ","
        }
        printf "%s", ports[i]
      }
    }
  ' || true
}

# 先 TERM，超时再 KILL。调用方负责删除 pid 文件。
process_stop_pid() {
  local pid="$1"
  local base="$2"
  local waited=0

  log_info "停止 $base (pid $pid)"
  kill -TERM "$pid" 2>/dev/null || true

  while ((waited < STOP_WAIT_SECONDS)); do
    if ! process_pid_alive "$pid"; then
      return 0
    fi
    sleep 1
    waited=$((waited + 1))
  done

  log_warn "$base (pid $pid) 在 ${STOP_WAIT_SECONDS}s 内没有退出，发送 SIGKILL"
  kill -KILL "$pid" 2>/dev/null || true
  sleep 1

  if process_pid_alive "$pid"; then
    log_error "无法停止 $base (pid $pid)"
    return 1
  fi
}

# dry-run 只打印会执行的 kill 和删除 pid 文件，不真正停止。
process_print_stop_plan() {
  local jar_path="$1"
  local base pid_file pid
  base=$(basename "$jar_path")
  pid_file=$(jar_pid_file "$jar_path")

  printf '\n========== dry-run: shutdown %s ==========\n' "$base"
  printf '进程名: %s\n' "$RUNTIME_PNAME"
  printf 'pid 文件: %s\n' "$pid_file"
  printf '执行命令:\n'

  if ((${#FOUND_PIDS[@]} == 0)); then
    printf '  # %s 当前未运行\n' "$base"
  else
    for pid in "${FOUND_PIDS[@]}"; do
      printf '  kill -TERM %s\n' "$pid"
      printf '  # 若 %ss 内未退出: kill -KILL %s\n' "$STOP_WAIT_SECONDS" "$pid"
    done
  fi

  if [[ -f "$pid_file" ]] || ((${#FOUND_PIDS[@]} > 0)); then
    printf '  rm -f %s\n' "$pid_file"
  fi
}

# 停止一个 jar，并在成功后删除 pid 文件。未运行也算成功，顺手清掉过期 pid。
process_stop_jar() {
  local jar_path="$1"
  local base pid_file pid
  local failed=0

  base=$(basename "$jar_path")
  pid_file=$(jar_pid_file "$jar_path")
  process_find_pids "$jar_path"

  if ((OPT_DRY_RUN == 1)); then
    process_print_stop_plan "$jar_path"
    return 0
  fi

  if ((${#FOUND_PIDS[@]} == 0)); then
    log_info "$base 未运行"
    rm -f "$pid_file"
    return 0
  fi

  for pid in "${FOUND_PIDS[@]}"; do
    if ! process_stop_pid "$pid" "$base"; then
      failed=1
    fi
  done

  if ((failed != 0)); then
    return 1
  fi

  rm -f "$pid_file"
  log_info "已停止 $base"
}

status_print_header() {
  printf 'process_name=%s\n' "$RUNTIME_PNAME"
  printf '%-32s %-10s %-10s %s\n' "name" "pid" "status" "ports"
}

status_print_row() {
  local name="$1"
  local pid="$2"
  local status="$3"
  local ports="$4"
  printf '%-32s %-10s %-10s %s\n' "$name" "$pid" "$status" "$ports"
}

# 一个 jar 一行。同一个 jar 有多个匹配进程时，每个 pid 各占一行。
status_print_one() {
  local jar_path="$1"
  local base pid ports
  base=$(basename "$jar_path")
  process_find_pids "$jar_path"

  if ((${#FOUND_PIDS[@]} == 0)); then
    status_print_row "$base" "-" "stopped" "-"
    return 0
  fi

  for pid in "${FOUND_PIDS[@]}"; do
    ports=$(process_listening_ports "$pid")
    [[ -n "$ports" ]] || ports="-"
    status_print_row "$base" "$pid" "running" "$ports"
  done
}

status_print_report() {
  local jar_path=""
  status_print_header
  if ((${#TARGET_JARS[@]} == 0)); then
    return 0
  fi
  for jar_path in "${TARGET_JARS[@]}"; do
    status_print_one "$jar_path"
  done
}
