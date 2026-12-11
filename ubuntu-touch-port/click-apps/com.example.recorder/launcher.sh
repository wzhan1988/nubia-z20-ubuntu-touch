#!/bin/sh
# Z20 录音机 launcher：启动本地后端（标准库 http.server），再用 qmlscene 打开 WebEngine 窗口。

PORT="${RECORDER_PORT:-8810}"
APPROOT=$(cd "$(dirname "$0")" && pwd)
PY=/usr/bin/python3
CACHE="$HOME/.cache/z20-recorder"
LOG="$CACHE/server.log"
PID_FILE="$CACHE/server.pid"

mkdir -p "$CACHE" "$HOME/Music/Recordings"

[ -z "$XDG_RUNTIME_DIR" ] && export XDG_RUNTIME_DIR="/run/user/$(id -u)"

port_up() {
    "$PY" - "$PORT" <<'PYEOF'
import socket, sys
s = socket.socket(); s.settimeout(0.4)
sys.exit(0 if s.connect_ex(('127.0.0.1', int(sys.argv[1]))) == 0 else 1)
PYEOF
}

if ! port_up; then
    echo "=== $(date) starting recorder backend on $PORT" >>"$LOG"
    RECORDER_PORT="$PORT" nohup "$PY" -u "$APPROOT/server/app.py" >>"$LOG" 2>&1 &
    echo $! >"$PID_FILE"
    i=0
    while [ "$i" -lt 40 ]; do
        port_up && break
        i=$((i + 1)); sleep 0.25
    done
fi

export QTWEBENGINE_DISABLE_SANDBOX=1
export QTWEBENGINE_CHROMIUM_FLAGS="--no-sandbox --disable-dev-shm-usage --autoplay-policy=no-user-gesture-required"
export QTWEBENGINE_LOCALES_PATH=/usr/share/qt5/translations/qtwebengine_locales
export QML2_IMPORT_PATH="/usr/lib/aarch64-linux-gnu/qt5/qml:$QML2_IMPORT_PATH"

exec /usr/bin/qmlscene "$APPROOT/qml/Main.qml"
