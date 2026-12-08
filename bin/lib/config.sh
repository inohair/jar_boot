# ---------------------------------------------------------------------------
# config.sh
# 读取 boot.config，并按 jar 合并出最终的 JVM 参数和环境变量。
#
# 配置格式：
#   [boot-common]     所有 jar 的底。
#   [模块名]          精确匹配 jar 文件名，或去掉 .jar 后的名字。
#   [前缀*]           shell 通配。* 和 ? 按文件中的先后顺序生效。
#   <jvm>             下面每行一个 java 参数，直到下一个标记或下一个段。
#   <env>             下面每行一个 KEY=VALUE。
#   <boot-jar>        这套脚本自己的参数，不会传给 java。
#   # 开头            注释。
#
# <boot-jar> 目前支持 -log-file=:bin:路径
#   :bin:log.log       和 bin 同级，也就是 bin 上一级目录里的 log.log
#   :bin:/opt/log.log  以 / 开头，按绝对路径使用
#   :bin:../log.log    从 bin 目录向上，.. 表示 bin 的上级目录
#   目录和文件不存在时会逐级创建。后台输出追加写入该文件。不配置时仍丢到 /dev/null。
#
# 覆盖顺序（后者覆盖前者的同名项，不会把前面的其他参数清掉）：
#   boot-common -> 通配段 -> 精确段 -> 命令行附加参数 -> 强制 -DProcessName
#
# 同名规则：
#   -Dkey=value                         按 key
#   -Xmx / -Xms / -Xmn / -Xss           按参数名
#   -XX:+Name、-XX:-Name、-XX:Name=值   按 Name
#   --option=value 或 --option          按选项名
#   -javaagent / -agentlib / -agentpath 不互相覆盖
#   其他参数                            按整行原文
# ---------------------------------------------------------------------------

# 清空上一次解析结果。一个进程里会连续启动多个 jar，必须每次重来。
config_reset() {
  CFG_NAME=()
  CFG_JVM=()
  CFG_ENV=()
  CFG_BOOT=()
  CFG_BLOCK="none"
  CFG_INDEX=-1
  CONFIG_FILE=""
}

# 支持三种写法：
#   不传              bin/config/boot.config
#   -config=文件名    当前目录有同名文件就用它，否则到 bin/config/ 下找
#   -config=相对或绝对路径
config_resolve_path() {
  local input="${OPT_CONFIG:-}"
  local path=""

  if [[ -z "$input" ]]; then
    path="$BOOT_CONFIG_DIR/boot.config"
  elif [[ "$input" == /* || "$input" == [A-Za-z]:* || "$input" == */* || "$input" == *\\* ]]; then
    path=$input
  elif [[ -f "$input" ]]; then
    path=$input
  else
    path="$BOOT_CONFIG_DIR/$input"
  fi

  if [[ ! -f "$path" ]]; then
    die "配置文件不存在: $path"
  fi

  CONFIG_FILE=$(path_abs "$path")
}

config_begin_section() {
  local name="$1"
  if [[ -z "$name" ]]; then
    die "配置里有空的段名: $CONFIG_FILE"
  fi
  if [[ "$name" == *" "* ]]; then
    die "配置段名不能包含空格: [$name]"
  fi
  CFG_NAME+=("$name")
  CFG_JVM+=("")
  CFG_ENV+=("")
  CFG_BOOT+=("")
  CFG_BLOCK="none"
  CFG_INDEX=$((${#CFG_NAME[@]} - 1))
}

config_append_block() {
  local kind="$1"
  local line="$2"
  local current=""

  if [[ "$kind" == "jvm" ]]; then
    current=${CFG_JVM[$CFG_INDEX]}
    if [[ -n "$current" ]]; then
      CFG_JVM[$CFG_INDEX]+=$'\n'"$line"
    else
      CFG_JVM[$CFG_INDEX]=$line
    fi
    return 0
  fi

  if [[ "$kind" == "boot" ]]; then
    current=${CFG_BOOT[$CFG_INDEX]}
    if [[ -n "$current" ]]; then
      CFG_BOOT[$CFG_INDEX]+=$'\n'"$line"
    else
      CFG_BOOT[$CFG_INDEX]=$line
    fi
    return 0
  fi

  current=${CFG_ENV[$CFG_INDEX]}
  if [[ -n "$current" ]]; then
    CFG_ENV[$CFG_INDEX]+=$'\n'"$line"
  else
    CFG_ENV[$CFG_INDEX]=$line
  fi
}

# 状态机消费一行：段头、块标记，或块内容。
config_consume_line() {
  local line="$1"

  if [[ "$line" =~ ^\[(.+)\]$ ]]; then
    config_begin_section "$(trim "${BASH_REMATCH[1]}")"
    return 0
  fi

  if [[ "$line" == "<jvm>" ]]; then
    ((CFG_INDEX >= 0)) || die "配置 <jvm> 出现在任何 [段] 之前: $CONFIG_FILE"
    CFG_BLOCK="jvm"
    return 0
  fi

  if [[ "$line" == "<env>" ]]; then
    ((CFG_INDEX >= 0)) || die "配置 <env> 出现在任何 [段] 之前: $CONFIG_FILE"
    CFG_BLOCK="env"
    return 0
  fi

  if [[ "$line" == "<boot-jar>" ]]; then
    ((CFG_INDEX >= 0)) || die "配置 <boot-jar> 出现在任何 [段] 之前: $CONFIG_FILE"
    CFG_BLOCK="boot"
    return 0
  fi

  if [[ "$line" == "</jvm>" || "$line" == "</env>" || "$line" == "</boot-jar>" ]]; then
    CFG_BLOCK="none"
    return 0
  fi

  if ((CFG_INDEX < 0)) || [[ "$CFG_BLOCK" == "none" ]]; then
    log_warn "忽略段标记外的配置行: $line"
    return 0
  fi

  config_append_block "$CFG_BLOCK" "$line"
}

config_load() {
  local line=""
  config_reset
  config_resolve_path

  while IFS= read -r line || [[ -n "$line" ]]; do
    line=${line%$'\r'}
    line=$(trim "$line")
    [[ -z "$line" || "$line" == \#* ]] && continue
    config_consume_line "$line"
  done < "$CONFIG_FILE"
}

# 给一个 JVM 参数算出“同名”键。相同的键后来的值替换前面的值。
jvm_key_of() {
  local arg="$1"
  local name=""

  if [[ "$arg" == -D* ]]; then
    name=${arg:2}
    name=${name%%=*}
    printf 'prop:%s\n' "$name"
    return 0
  fi

  if [[ "$arg" == -XX:* ]]; then
    name=${arg:4}
    name=${name#[+-]}
    name=${name%%=*}
    printf 'xx:%s\n' "$name"
    return 0
  fi

  if [[ "$arg" =~ ^(-Xmx|-Xms|-Xmn|-Xss) ]]; then
    printf 'flag:%s\n' "${BASH_REMATCH[1]}"
    return 0
  fi

  if [[ "$arg" == --*=* ]]; then
    printf 'opt:%s\n' "${arg%%=*}"
    return 0
  fi

  if [[ "$arg" == --* ]]; then
    printf 'opt:%s\n' "$arg"
    return 0
  fi

  # agent 可以有多个，只用整行去重，不用一个把另一个盖掉。
  if [[ "$arg" == -javaagent:* || "$arg" == -agentlib:* || "$arg" == -agentpath:* ]]; then
    printf 'agent:%s\n' "$arg"
    return 0
  fi

  printf 'raw:%s\n' "$arg"
}

jvm_reset() {
  JVM_ARGS=()
  unset JVM_POS
  declare -g -A JVM_POS
}

jvm_merge_one() {
  local arg="$1"
  local key index
  key=$(jvm_key_of "$arg")
  key=${key%$'\n'}

  if [[ -n "${JVM_POS[$key]+x}" ]]; then
    index=${JVM_POS[$key]}
    JVM_ARGS[$index]=$arg
    return 0
  fi

  JVM_POS[$key]=${#JVM_ARGS[@]}
  JVM_ARGS+=("$arg")
}

jvm_merge_text() {
  local text="$1"
  local line=""
  [[ -n "$text" ]] || return 0

  while IFS= read -r line || [[ -n "$line" ]]; do
    line=$(trim "$line")
    [[ -z "$line" || "$line" == \#* ]] && continue
    jvm_merge_one "$line"
  done <<< "$text"
}

env_reset() {
  ENV_PAIRS=()
  unset ENV_POS
  declare -g -A ENV_POS
}

# 去掉成对的单引号或双引号。值本身需要引号时，不要在配置里再包一层。
env_strip_quotes() {
  local value="$1"
  local first="" last=""
  if ((${#value} >= 2)); then
    first=${value:0:1}
    last=${value:${#value}-1:1}
    if [[ "$first" == "$last" && ( "$first" == '"' || "$first" == "'" ) ]]; then
      value=${value:1:${#value}-2}
    fi
  fi
  printf '%s' "$value"
}

env_merge_line() {
  local line="$1"
  local key value index

  line=${line#export }
  line=$(trim "$line")
  [[ -z "$line" || "$line" == \#* ]] && return 0

  if [[ "$line" != *=* ]]; then
    log_warn "忽略无法解析的环境变量行: $line"
    return 0
  fi

  key=$(trim "${line%%=*}")
  value=$(env_strip_quotes "$(trim "${line#*=}")")
  if [[ -z "$key" ]]; then
    log_warn "忽略空的环境变量名: $line"
    return 0
  fi

  if [[ -n "${ENV_POS[$key]+x}" ]]; then
    index=${ENV_POS[$key]}
    ENV_PAIRS[$index]="$key=$value"
    return 0
  fi

  ENV_POS[$key]=${#ENV_PAIRS[@]}
  ENV_PAIRS+=("$key=$value")
}

env_merge_text() {
  local text="$1"
  local line=""
  [[ -n "$text" ]] || return 0

  while IFS= read -r line || [[ -n "$line" ]]; do
    env_merge_line "$line"
  done <<< "$text"
}

# 去掉路径里的 . 和 ..。目标可以还不存在。
boot_jar_normalize_path() {
  local input="$1"
  local part=""
  local -a raw=()
  local -a stack=()

  IFS=/ read -r -a raw <<< "$input"
  for part in "${raw[@]}"; do
    case "$part" in
      ""|".")
        ;;
      "..")
        if ((${#stack[@]} > 1)); then
          stack=("${stack[@]:0:${#stack[@]}-1}")
        elif ((${#stack[@]} == 1)); then
          stack=()
        fi
        ;;
      *)
        stack+=("$part")
        ;;
    esac
  done

  if ((${#stack[@]} == 0)); then
    printf '/\n'
    return 0
  fi

  local item="" out=""
  for item in "${stack[@]}"; do
    out+="/$item"
  done
  printf '%s\n' "$out"
}

# :bin: 后面的路径按三种写法展开，结果是一个绝对路径。
#   log.log、logs/a.log  挂在和 bin 同级的目录（bin 的上一级）
#   /opt/log.log         绝对路径
#   ../log.log           从 bin 目录往上，.. 就是 bin 的上级目录
boot_jar_resolve_log() {
  local raw="$1"
  local suffix="" path=""

  raw=$(trim "$raw")
  if [[ -z "$raw" ]]; then
    die "-log-file 缺少路径"
  fi
  if [[ "$raw" != :bin:* ]]; then
    die "-log-file 需要以 :bin: 开头，例如 -log-file=:bin:log.log"
  fi

  suffix=$(trim "${raw#:bin:}")
  if [[ -z "$suffix" || "$suffix" == "/" ]]; then
    die "-log-file 需要写到具体文件，例如 -log-file=:bin:log.log"
  fi

  if [[ "$suffix" == /* ]]; then
    path=$suffix
  elif [[ "$suffix" == ".." || "$suffix" == ../* ]]; then
    path="$BOOT_BIN/$suffix"
  else
    path="$BOOT_HOME/$suffix"
  fi

  if [[ "$suffix" == */ ]]; then
    die "日志路径必须是文件: $raw"
  fi
  boot_jar_normalize_path "$path"
}

boot_opt_reset() {
  BOOT_OPT_KEYS=()
  BOOT_OPT_VALUES=()
  unset BOOT_OPT_POS
  declare -g -A BOOT_OPT_POS
  BOOT_LOG_FILE=""
}

# 同一参数名后者覆盖前者。目前只认 -log-file，未知参数不传给 java。
boot_opt_merge_line() {
  local line="$1"
  local key="" value="" index=""

  line=$(trim "$line")
  [[ -z "$line" || "$line" == \#* ]] && return 0

  if [[ "$line" == -*=* ]]; then
    key=${line%%=*}
    value=$(trim "${line#*=}")
  elif [[ "$line" == -[[:alnum:]-]*[[:space:]]* ]]; then
    key=${line%%[[:space:]]*}
    value=$(trim "${line#"$key"}")
  else
    log_warn "忽略无法识别的脚本参数: $line"
    return 0
  fi

  key=${key#-}
  if [[ -z "$key" || -z "$value" ]]; then
    die "脚本参数缺少取值: $line"
  fi

  case "$key" in
    log-file) ;;
    *)
      log_warn "忽略未知的脚本参数: -$key"
      return 0
      ;;
  esac

  if [[ -n "${BOOT_OPT_POS[$key]+x}" ]]; then
    index=${BOOT_OPT_POS[$key]}
    BOOT_OPT_VALUES[$index]=$value
    return 0
  fi

  BOOT_OPT_POS[$key]=${#BOOT_OPT_KEYS[@]}
  BOOT_OPT_KEYS+=("$key")
  BOOT_OPT_VALUES+=("$value")
}

boot_opt_merge_text() {
  local text="$1"
  local line=""
  [[ -n "$text" ]] || return 0

  while IFS= read -r line || [[ -n "$line" ]]; do
    boot_opt_merge_line "$line"
  done <<< "$text"
}

boot_opt_finish() {
  local index="" key=""
  BOOT_LOG_FILE=""
  if ((${#BOOT_OPT_KEYS[@]} == 0)); then
    return 0
  fi
  for index in "${!BOOT_OPT_KEYS[@]}"; do
    key=${BOOT_OPT_KEYS[$index]}
    if [[ "$key" == "log-file" ]]; then
      BOOT_LOG_FILE=$(boot_jar_resolve_log "${BOOT_OPT_VALUES[$index]}")
    fi
  done
}

# common 永远先铺底；通配其次；精确段最后。段名 boot-common 不会再当作 jar 名匹配一次。
config_section_role() {
  local name="$1"
  if [[ "$name" == "boot-common" ]]; then
    printf 'common\n'
    return 0
  fi
  if [[ "$name" == *'*'* || "$name" == *'?'* ]]; then
    printf 'wildcard\n'
    return 0
  fi
  printf 'exact\n'
}

config_collect_role() {
  local jar_id="$1"
  local jar_file="$2"
  local role="$3"
  local index name current

  ((${#CFG_NAME[@]} > 0)) || return 0

  for index in "${!CFG_NAME[@]}"; do
    name=${CFG_NAME[$index]}
    current=$(config_section_role "$name")
    current=${current%$'\n'}
    [[ "$current" == "$role" ]] || continue

    case "$role" in
      common)
        MATCH_INDEXES+=("$index")
        ;;
      wildcard)
        # 右侧不加引号，让 [jar1*] 这类段按 shell 通配生效。
        if [[ "$jar_id" == $name || "$jar_file" == $name ]]; then
          MATCH_INDEXES+=("$index")
        fi
        ;;
      exact)
        if [[ "$name" == "$jar_id" || "$name" == "$jar_file" ]]; then
          MATCH_INDEXES+=("$index")
        fi
        ;;
    esac
  done
}

# 按 jar 生成 JVM_ARGS 和 ENV_PAIRS。命令行里的 -D/-X/-- 最后再盖一层。
config_apply_for_jar() {
  local jar_path="$1"
  local jar_file jar_id index extra

  jar_file=$(basename "$jar_path")
  jar_id=$jar_file
  [[ "$jar_id" == *.jar ]] && jar_id=${jar_id%.jar}

  jvm_reset
  env_reset
  boot_opt_reset
  MATCH_INDEXES=()

  config_collect_role "$jar_id" "$jar_file" common
  config_collect_role "$jar_id" "$jar_file" wildcard
  config_collect_role "$jar_id" "$jar_file" exact

  if ((${#MATCH_INDEXES[@]} > 0)); then
    for index in "${MATCH_INDEXES[@]}"; do
      jvm_merge_text "${CFG_JVM[$index]}"
      env_merge_text "${CFG_ENV[$index]}"
      boot_opt_merge_text "${CFG_BOOT[$index]}"
    done
  fi
  boot_opt_finish

  if ((${#OPT_JVM_EXTRA[@]} > 0)); then
    for extra in "${OPT_JVM_EXTRA[@]}"; do
      jvm_merge_one "$extra"
    done
  fi

  # 放在最后，避免配置或命令行把进程标识改掉，导致停不掉、也查不到。
  jvm_merge_one "-DProcessName=${RUNTIME_PNAME}"
}
