# jar_boot

[English](README.en.md)

用一套 bash 脚本启动、停止、重启和查看服务器上的 jar。jar 放在和 `bin` 同级的目录。

需要 bash 4.2 及以上，在 Linux 上运行。脚本保持 LF 换行。

```bash
chmod +x bin/*.sh
```

JDK 写在 `bin/lib/env.sh` 的 `JAVA_HOME`。不设置时使用 `PATH` 里的 `java`。

## 目录

| 路径 | 作用 |
| --- | --- |
| `bin/start.sh` | 启动 |
| `bin/shutdown.sh` | 停止，并删除 pid 文件 |
| `bin/restart.sh` | 先停止再启动 |
| `bin/status.sh` | 查看 pid、状态和监听端口 |
| `bin/lib/env.sh` | 公共环境，例如 `JAVA_HOME` |
| `bin/lib/*.sh` | 读配置、读进程名、查进程等函数 |
| `bin/config/boot.config` | 启动参数，示例见 `boot.example.config` |
| `bin/pname/pname.pname` | 进程标识，对应 `-DProcessName` |
| `bin/run/` | 后台 pid 文件 |

## 常用命令

```bash
bash bin/start.sh --dry-run demo -Dserver.port=8080
bash bin/start.sh demo
bash bin/start.sh all
bash bin/start.sh --console demo
bash bin/start.sh ext /opt/apps/extra.jar
bash bin/shutdown.sh demo
bash bin/restart.sh demo
bash bin/status.sh
```

`demo` 和 `demo.jar` 都可以，对应安装根目录下的 jar。文件不存在会报错。`all` 操作和 `bin` 同级的全部 `*.jar`。`ext` 指定其他目录中的 jar，`shutdown` 和 `restart` 同样支持。

## 选项

| 选项 | 作用 |
| --- | --- |
| `--dry-run` | 不执行，打印环境变量和即将执行的命令 |
| `--console` | 前台运行。一次只能启动一个 jar |
| `-config=<文件>` | 启动配置，默认 `bin/config/boot.config`。只对 start / restart 有效 |
| `-pname=<进程名>` | 覆盖 `bin/pname/pname.pname` |
| `-D`、`-X`、`-XX`、`--` | 追加到 java 命令，仅 start / restart。同名参数覆盖配置文件 |

后台启动把 pid 写到 `bin/run/<jar文件名>.pid`。前台启动不写 pid 文件。`status` 和 `shutdown` 还会按 `-DProcessName` 和 jar 文件名扫描进程，因此前台进程一样能查看和停止。

## 日志

`<boot-jar>` 里的 `-log-file` 是这套脚本自己的参数，不会传给 java。后台启动时，标准输出和标准错误追加写入该文件；目录和文件不存在时会逐级创建。未配置时，后台输出写入 `/dev/null`。前台输出留在当前终端。

| 写法 | 位置 |
| --- | --- |
| `-log-file=:bin:log.log` | 和 `bin` 同级，即 `bin` 上一级目录中的 `log.log` |
| `-log-file=:bin:/opt/log.log` | 绝对路径 `/opt/log.log` |
| `-log-file=:bin:../log.log` | 从 `bin` 目录向上一级 |

`:bin:log.log` 和 `:bin:../log.log` 都会落到 `bin` 上一级目录里的 `log.log`。

## 配置覆盖

`[boot-common]` 里的参数始终保留。模块段只覆盖同名项，不会把其他公共参数清掉。空的 `<jvm>`、`<env>`、`<boot-jar>` 不会清空公共配置。

覆盖顺序：`boot-common`，然后通配段（如 `[jar1*]`），然后精确段（`demo.jar` 对应 `[demo]` 或 `[demo.jar]`），最后是命令行上的 `-D`、`-X`、`--`。

`<jvm>` 每行一个 java 参数。`<env>` 每行一个 `KEY=VALUE`。`-DProcessName` 始终使用 `bin/pname/pname.pname` 或 `-pname=` 传入的名字。停止和状态都靠它加上 jar 文件名确认进程。
