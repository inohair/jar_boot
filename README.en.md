# jar_boot

[中文](README.md)

Bash scripts that start, stop, restart, and inspect jars on a server. Place jars in the directory next to `bin`.

Requires bash 4.2 or newer on Linux. Keep the scripts in LF line endings.

```bash
chmod +x bin/*.sh
```

Set `JAVA_HOME` in `bin/lib/env.sh`. When it is unset, the scripts use `java` from `PATH`.

## Layout

| Path | Purpose |
| --- | --- |
| `bin/start.sh` | Start |
| `bin/shutdown.sh` | Stop and remove the pid file |
| `bin/restart.sh` | Stop, then start |
| `bin/status.sh` | Show pid, status, and listening ports |
| `bin/lib/env.sh` | Shared environment, such as `JAVA_HOME` |
| `bin/lib/*.sh` | Functions that read config, read the process name, and inspect processes |
| `bin/config/boot.config` | Startup settings. See `boot.example.config` |
| `bin/pname/pname.pname` | Process id written as `-DProcessName` |
| `bin/run/` | Pid files for background processes |

## Commands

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

`demo` and `demo.jar` both refer to a jar next to `bin`. A missing file is an error. `all` acts on every `*.jar` in that directory. `ext` selects a jar in another directory, and `shutdown` and `restart` accept it too.

## Options

| Option | Effect |
| --- | --- |
| `--dry-run` | Print the environment and the command without running it |
| `--console` | Run in the foreground. Only one jar at a time |
| `-config=<file>` | Startup config. Default is `bin/config/boot.config`. Used by start / restart |
| `-pname=<name>` | Override `bin/pname/pname.pname` |
| `-D`, `-X`, `-XX`, `--` | Appended to the java command for start / restart. A repeated option overrides the config file |

A background start writes the pid to `bin/run/<jar-file-name>.pid`. A foreground start does not write a pid file. `status` and `shutdown` also scan processes by `-DProcessName` and the jar file name, so a foreground process can still be listed and stopped.

## Logs

`-log-file` inside `<boot-jar>` is a setting for these scripts and is not passed to java. A background start appends stdout and stderr to that file, creating missing directories and the file itself. With no `-log-file`, background output goes to `/dev/null`. Foreground output stays on the terminal.

| Value | Location |
| --- | --- |
| `-log-file=:bin:log.log` | Beside `bin`, in the parent directory of `bin` |
| `-log-file=:bin:/opt/log.log` | Absolute path `/opt/log.log` |
| `-log-file=:bin:../log.log` | One level above the `bin` directory |

`:bin:log.log` and `:bin:../log.log` both resolve to `log.log` in the parent directory of `bin`.

## Config override

Values in `[boot-common]` stay in effect. A module section overrides only the same option and leaves the other common values in place. An empty `<jvm>`, `<env>`, or `<boot-jar>` block does not clear the common config.

Override order: `boot-common`, then wildcard sections such as `[jar1*]`, then an exact section (`demo.jar` matches `[demo]` or `[demo.jar]`), then `-D`, `-X`, and `--` from the command line.

Put one java option per line in `<jvm>`, and one `KEY=VALUE` per line in `<env>`. `-DProcessName` always comes from `bin/pname/pname.pname` or from `-pname=`. Stop and status use that name together with the jar file name to recognize the process.
