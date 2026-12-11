#!/bin/sh
# Z20 小说阅读器 launcher：启动本地后端（标准库 http.server），再用 qmlscene 打开窗口。

PORT="${NOVEL_PORT:-8812}"
APPROOT=$(cd "$(dirname "$0")" && pwd)
PY=/usr/bin/python3
CACHE="$HOME/.cache/z20-novel"
LOG="$CACHE/server.log"
QML_LOG="$CACHE/qml.log"
PID_FILE="$CACHE/server.pid"

mkdir -p "$CACHE"

[ -z "$XDG_RUNTIME_DIR" ] && export XDG_RUNTIME_DIR="/run/user/$(id -u)"

port_up() {
    "$PY" - "$PORT" <<'PYEOF'
import socket, sys
s = socket.socket(); s.settimeout(0.4)
sys.exit(0 if s.connect_ex(('127.0.0.1', int(sys.argv[1]))) == 0 else 1)
PYEOF
}

if ! port_up; then
    echo "=== $(date) starting novel backend on $PORT" >>"$LOG"
    # 关键：后端必须脱离 click 应用的 cgroup。
    # 直连 nohup 的后端会随应用一起被 lomiri-app-launch 整体 SIGSTOP（退后台/重启前端时），
    # 表现为端口在监听但所有请求超时。用 systemd --user transient service 托管。
    if command -v systemd-run >/dev/null 2>&1; then
        systemctl --user stop z20-novel-backend >/dev/null 2>&1 || true
        systemd-run --user --collect --unit=z20-novel-backend \
            --setenv=HOME="$HOME" --setenv=NOVEL_PORT="$PORT" \
            "$PY" -u "$APPROOT/server/app.py" >>"$LOG" 2>&1 || {
            NOVEL_PORT="$PORT" nohup "$PY" -u "$APPROOT/server/app.py" >>"$LOG" 2>&1 &
            echo $! >"$PID_FILE"
        }
    else
        NOVEL_PORT="$PORT" nohup "$PY" -u "$APPROOT/server/app.py" >>"$LOG" 2>&1 &
        echo $! >"$PID_FILE"
    fi
    i=0
    while [ "$i" -lt 40 ]; do
        port_up && break
        i=$((i + 1)); sleep 0.25
    done
fi

export QML2_IMPORT_PATH="/usr/lib/aarch64-linux-gnu/qt5/qml:$QML2_IMPORT_PATH"

# qmlscene 的 QML 报错写入日志，便于排查（不占启动输出）
exec /usr/bin/qmlscene "$APPROOT/qml/Main.qml" >>"$QML_LOG" 2>&1
