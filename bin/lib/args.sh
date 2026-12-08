# ---------------------------------------------------------------------------
# args.sh
# 解析四个入口脚本的参数。
# 脚本自己的选项在这里消化；-D、-X、-XX、-- 这些留给 java 命令。
# ---------------------------------------------------------------------------

args_reset() {
  OPT_MODE=""
  OPT_ALL=0
  OPT_DRY_RUN=0
  OPT_CONSOLE=0
  OPT_CONFIG=""
  OPT_PNAME=""
  OPT_TARGET_KIND=()
  OPT_TARGET_VALUE=()
  OPT_JVM_EXTRA=()
}

args_usage() {
  local mode="$1"
  cat <<EOF
用法:
  bin/start.sh     all | <jar名> | ext <jar路径>  [选项] [java参数]
  bin/shutdown.sh  all | <jar名> | ext <jar路径>  [选项]
  bin/restart.sh   all | <jar名> | ext <jar路径>  [选项] [java参数]
  bin/status.sh    [all | <jar名> ...] [-pname=名称]

目标:
  all                 操作和 bin 同级的全部 *.jar
  <jar名>             操作和 bin 同级的该 jar。可写 demo 或 demo.jar，不存在则报错
  ext <jar路径>       操作其他目录中的 jar。shutdown / restart 同样支持

选项:
  --dry-run           不执行，打印环境变量和即将执行的命令
  --console           前台运行。默认后台: nohup ... >/dev/null 2>&1 &
                      后台会把 pid 写到 bin/run/<jar文件名>.pid
  -config=<文件>      启动配置，默认 bin/config/boot.config
  -pname=<进程名>     覆盖 bin/pname/pname.pname。对应 -DProcessName
  -h, --help          显示本说明

脚本参数写在配置的 <boot-jar> 中，不写在命令行：
  -log-file=:bin:log.log       和 bin 同级
  -log-file=:bin:/opt/log.log  绝对路径
  -log-file=:bin:../log.log    bin 的上级目录
  后台控制台追加写入该文件，目录和文件会逐级创建

java 参数（仅 start / restart）:
  -Dkey=value、-Xmx512m、-XX:+UseG1GC、--add-opens=... 等会追加到 java 命令。
  与配置文件里的同名参数，命令行优先。-DProcessName 始终以脚本解析出的进程名为准。

示例:
  bin/start.sh --dry-run demo -Dserver.port=8080
  bin/start.sh --console demo
  bin/start.sh ext /opt/apps/extra.jar
  bin/shutdown.sh all -pname=my-app
  bin/status.sh
EOF
  if [[ -n "$mode" ]]; then
    printf '\n当前命令: %s\n' "$mode"
  fi
}

args_add_target() {
  local kind="$1"
  local value="$2"
  OPT_TARGET_KIND+=("$kind")
  OPT_TARGET_VALUE+=("$value")
  if [[ "$kind" == "all" ]]; then
    OPT_ALL=1
  fi
}

args_require_mode() {
  local allowed="$1"
  local option="$2"
  case " $allowed " in
    *" $OPT_MODE "*) ;;
    *)
      die "$OPT_MODE 不支持 $option"
      ;;
  esac
}

args_add_jvm() {
  local token="$1"
  args_require_mode "start restart" "$token"
  OPT_JVM_EXTRA+=("$token")
}

# all 不能和具体 jar 混用。除 status 外，必须明确给出目标，避免无参数时误启动或误停。
args_validate() {
  local kind=""
  local all_count=0
  local target_count=0

  if ((${#OPT_TARGET_KIND[@]} > 0)); then
    for kind in "${OPT_TARGET_KIND[@]}"; do
      target_count=$((target_count + 1))
      if [[ "$kind" == "all" ]]; then
        all_count=$((all_count + 1))
      fi
    done
  fi

  if ((all_count > 1)); then
    die "all 只需指定一次"
  fi
  if ((all_count > 0 && target_count != all_count)); then
    die "all 不能和具体 jar 或 ext 一起使用"
  fi
  if [[ "$OPT_MODE" != "status" && "$target_count" -eq 0 ]]; then
    die "请指定 all、jar 文件名，或 ext <jar路径>。使用 --help 查看用法"
  fi
}

# --console 会占住当前终端，一次只能跑一个 jar。
args_require_single_console() {
  if ((OPT_CONSOLE != 1)); then
    return 0
  fi
  if ((${#TARGET_JARS[@]} != 1)); then
    die "--console 一次只能前台运行一个 jar"
  fi
}

# 第一个参数是命令名：start、shutdown、restart、status。其余是用户参数。
args_parse() {
  local mode="$1"
  shift
  local token=""

  args_reset
  OPT_MODE=$mode

  while (($# > 0)); do
    token="$1"
    shift

    case "$token" in
      -h|--help)
        args_usage "$OPT_MODE"
        exit 0
        ;;
      --dry-run)
        args_require_mode "start shutdown restart" "--dry-run"
        OPT_DRY_RUN=1
        ;;
      --console)
        args_require_mode "start restart" "--console"
        OPT_CONSOLE=1
        ;;
      -config=*|--config=*)
        args_require_mode "start restart" "$token"
        OPT_CONFIG=${token#*=}
        [[ -n "$OPT_CONFIG" ]] || die "-config 需要配置文件"
        ;;
      -config|--config)
        args_require_mode "start restart" "-config"
        (($# > 0)) || die "-config 需要配置文件"
        OPT_CONFIG="$1"
        shift
        [[ -n "$OPT_CONFIG" ]] || die "-config 需要配置文件"
        ;;
      -pname=*|--pname=*)
        OPT_PNAME=${token#*=}
        [[ -n "$OPT_PNAME" ]] || die "-pname 需要进程名"
        ;;
      -pname|--pname)
        (($# > 0)) || die "-pname 需要进程名"
        OPT_PNAME="$1"
        shift
        [[ -n "$OPT_PNAME" ]] || die "-pname 需要进程名"
        ;;
      all)
        args_add_target all ""
        ;;
      ext)
        args_require_mode "start shutdown restart" "ext"
        (($# > 0)) || die "ext 后面需要 jar 路径"
        args_add_target ext "$1"
        shift
        ;;
      -D*|-X*|-XX:*|-javaagent:*|-agentlib:*|-agentpath:*|--*)
        args_add_jvm "$token"
        ;;
      -*)
        die "无法识别的参数: $token"
        ;;
      *)
        args_add_target local "$token"
        ;;
    esac
  done

  args_validate
}
