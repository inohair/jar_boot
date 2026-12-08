# ---------------------------------------------------------------------------
# pname.sh
# 解析进程标识。启动时写入 -DProcessName=<进程名>，
# status 和 shutdown 用它确认“是这套脚本拉起的 java”，避免误杀其他 java。
# ---------------------------------------------------------------------------

# 进程名会出现在命令行里，限制字符可以避免通配符把匹配规则打乱。
pname_validate() {
  local name="$1"
  if [[ -z "$name" ]]; then
    die "进程名为空。请编辑 bin/pname/pname.pname，或使用 -pname=<名称>"
  fi
  if [[ ! "$name" =~ ^[A-Za-z0-9._:-]+$ ]]; then
    die "进程名只允许字母、数字以及 . _ : - ，当前是: $name"
  fi
}

# 取文件中第一条非空、非注释行。允许在 pname 文件里写 # 说明。
pname_read_file() {
  local file="$1"
  local line=""
  local content=""

  [[ -f "$file" ]] || return 1

  while IFS= read -r line || [[ -n "$line" ]]; do
    line=${line%$'\r'}
    line=$(trim "$line")
    [[ -z "$line" || "$line" == \#* ]] && continue
    content=$line
    break
  done < "$file"

  [[ -n "$content" ]] || return 1
  printf '%s\n' "$content"
}

# -pname 优先。否则读 bin/pname/pname.pname。结果写入 RUNTIME_PNAME。
pname_resolve() {
  local file="$BOOT_PNAME_DIR/pname.pname"

  if [[ -n "${OPT_PNAME:-}" ]]; then
    RUNTIME_PNAME=$OPT_PNAME
  else
    if [[ ! -f "$file" ]]; then
      die "找不到进程名文件: $file 。请创建该文件，或使用 -pname=<名称>"
    fi
    RUNTIME_PNAME=$(pname_read_file "$file" || true)
    if [[ -z "$RUNTIME_PNAME" ]]; then
      die "进程名文件没有有效内容: $file"
    fi
  fi

  pname_validate "$RUNTIME_PNAME"
}
