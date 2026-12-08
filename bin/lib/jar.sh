# ---------------------------------------------------------------------------
# jar.sh
# 定位要操作的 jar。
# 本地 jar 只在安装根目录（和 bin 同级）按文件名查找。
# 其他位置的 jar 必须用 ext 显式给出路径。
# ---------------------------------------------------------------------------

# bin/run/<jar文件名>.pid 。ext 启动的包也按文件名存放，因此不要让两个同名 jar 同时跑。
jar_pid_file() {
  local jar_path="$1"
  printf '%s\n' "$BOOT_RUN_DIR/$(basename "$jar_path").pid"
}

# 后缀按小写比较，Demo.JAR 也算 jar。
is_jar_filename() {
  local name="$1"
  local lower=""
  lower=$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')
  [[ "$lower" == *.jar ]]
}

jar_require_file() {
  local jar_path="$1"
  local label="$2"
  if [[ ! -f "$jar_path" ]]; then
    die "jar 不存在: $label"
  fi
  if ! is_jar_filename "$jar_path"; then
    die "不是 jar 文件: $label"
  fi
  path_reject_space "$jar_path"
}

# 只接受文件名，不接受路径。这样 "直接 + jarName" 不会误启动别的目录。
jar_resolve_local() {
  local name="$1"
  local candidate=""

  case "$name" in
    */*|*'\'*)
      die "本地 jar 只能写文件名。其他路径请使用 ext，例如: ext $name"
      ;;
  esac

  if is_jar_filename "$name"; then
    candidate="$BOOT_HOME/$name"
  else
    candidate="$BOOT_HOME/$name.jar"
  fi

  jar_require_file "$candidate" "$name"
  path_abs "$candidate"
}

jar_resolve_ext() {
  local given="$1"
  jar_require_file "$given" "$given"
  path_abs "$given"
}

# 收集和 bin 同级的 *.jar，按文件名排序后追加到 TARGET_JARS。
jar_append_local_all() {
  local -a files=()
  local sorted=""
  local jar_path=""
  local restore_nullglob=0

  # 只在本函数内打开 nullglob，避免把调用方的 shell 选项改掉。
  if ! shopt -q nullglob; then
    restore_nullglob=1
    shopt -s nullglob
  fi
  files=("$BOOT_HOME"/*.jar "$BOOT_HOME"/*.JAR)
  if ((restore_nullglob == 1)); then
    shopt -u nullglob
  fi

  if ((${#files[@]} == 0)); then
    if [[ "$OPT_MODE" == "status" ]]; then
      log_warn "bin 同级目录没有 jar 包: $BOOT_HOME"
      return 0
    fi
    die "bin 同级目录没有 jar 包: $BOOT_HOME"
  fi

  sorted=$(printf '%s\n' "${files[@]}" | LC_ALL=C sort)
  while IFS= read -r jar_path; do
    [[ -n "$jar_path" ]] || continue
    jar_require_file "$jar_path" "$jar_path"
    TARGET_JARS+=("$(path_abs "$jar_path")")
  done <<< "$sorted"
}

# 按命令行顺序展开 all / 本地 jar / ext，并去掉重复路径。
targets_resolve() {
  local index kind value path
  local -A seen=()
  local -a unique=()

  TARGET_JARS=()

  if [[ "$OPT_MODE" == "status" && ${#OPT_TARGET_KIND[@]} -eq 0 ]]; then
    jar_append_local_all
  else
    for index in "${!OPT_TARGET_KIND[@]}"; do
      kind=${OPT_TARGET_KIND[$index]}
      value=${OPT_TARGET_VALUE[$index]}
      case "$kind" in
        all)
          jar_append_local_all
          ;;
        local)
          # 解析函数在子 shell 里执行，失败时这里要显式退出，不能只靠子 shell 的 exit。
          path=$(jar_resolve_local "$value") || exit 1
          TARGET_JARS+=("$path")
          ;;
        ext)
          path=$(jar_resolve_ext "$value") || exit 1
          TARGET_JARS+=("$path")
          ;;
        *)
          die "内部错误: 未知目标类型 $kind"
          ;;
      esac
    done
  fi

  if ((${#TARGET_JARS[@]} == 0)); then
    return 0
  fi

  for path in "${TARGET_JARS[@]}"; do
    if [[ -n "${seen[$path]+x}" ]]; then
      continue
    fi
    seen[$path]=1
    unique+=("$path")
  done
  TARGET_JARS=("${unique[@]}")
}
