#!/bin/sh
# Z20 互传 launcher：启动局域网服务（标准库 http.server + UDP 发现），再用 qmlscene 打开界面。

PORT="${LS_PORT:-8899}"
APPROOT=$(cd "$(dirname "$0")" && pwd)
PY=/usr/bin/python3
CACHE="$HOME/.cache/z20-lanshare"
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
    echo "=== $(date) starting lanshare backend on $PORT" >>"$LOG"
    # 必须脱离 click 应用 cgroup：否则退后台时 lomiri-app-launch 会把后端一起 SIGSTOP，
    # 端口还在但所有请求超时（与小说阅读器同一个坑）。
    if command -v systemd-run >/dev/null 2>&1; then
        systemctl --user stop z20-lanshare-backend >/dev/null 2>&1 || true
        systemd-run --user --collect --unit=z20-lanshare-backend \
            --setenv=HOME="$HOME" --setenv=LS_PORT="$PORT" \
            "$PY" -u "$APPROOT/server/app.py" >>"$LOG" 2>&1 || {
            LS_PORT="$PORT" nohup "$PY" -u "$APPROOT/server/app.py" >>"$LOG" 2>&1 &
            echo $! >"$PID_FILE"
        }
    else
        LS_PORT="$PORT" nohup "$PY" -u "$APPROOT/server/app.py" >>"$LOG" 2>&1 &
        echo $! >"$PID_FILE"
    fi
    i=0
    while [ "$i" -lt 40 ]; do
        port_up && break
        i=$((i + 1)); sleep 0.25
    done
fi

export QML2_IMPORT_PATH="/usr/lib/aarch64-linux-gnu/qt5/qml:$QML2_IMPORT_PATH"

exec /usr/bin/qmlscene "$APPROOT/qml/Main.qml" >>"$QML_LOG" 2>&1
