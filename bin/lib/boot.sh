# ---------------------------------------------------------------------------
# boot.sh
# bin 下的入口脚本只 source 本文件。
# 这里确定目录、加载环境，并按职责把其余函数引进来。
# ---------------------------------------------------------------------------

if [[ -z "${BASH_VERSION:-}" ]]; then
  echo "[ERROR] 请用 bash 执行，例如: bash bin/start.sh" >&2
  exit 1
fi

# 关联数组和 declare -g 需要 bash 4.2。
if ((BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 2))); then
  echo "[ERROR] 需要 bash 4.2 及以上，当前是 ${BASH_VERSION}" >&2
  exit 1
fi

if [[ -z "${BOOT_LOADED:-}" ]]; then
  BOOT_LOADED=1
  BOOT_LIB=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)

  # shellcheck source=common.sh
  source "$BOOT_LIB/common.sh"
  boot_init_paths
  boot_load_env
  boot_prepare_dirs

  # shellcheck source=pname.sh
  source "$BOOT_LIB/pname.sh"
  # shellcheck source=config.sh
  source "$BOOT_LIB/config.sh"
  # shellcheck source=jar.sh
  source "$BOOT_LIB/jar.sh"
  # shellcheck source=process.sh
  source "$BOOT_LIB/process.sh"
  # shellcheck source=args.sh
  source "$BOOT_LIB/args.sh"
  # shellcheck source=command.sh
  source "$BOOT_LIB/command.sh"
fi
