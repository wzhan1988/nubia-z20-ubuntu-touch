#!/bin/sh
# musicdl web player launcher for Ubuntu Touch (NX627J)
# 启动本地 Flask 后端（复用已在跑的实例），再用 qmlscene 打开 WebEngine 窗口。

PORT="${MUSICDL_PORT:-8808}"
APPROOT=$(cd "$(dirname "$0")" && pwd)
VENVPY=/opt/musicdl/venv/bin/python3
CACHE="$HOME/.cache/musicdl-web"
DOWNLOADS="$HOME/Music/musicdl"
LOG="$CACHE/server.log"

mkdir -p "$CACHE" "$DOWNLOADS"

port_up() {
    "$VENVPY" - "$PORT" <<'PYEOF'
import socket, sys
s = socket.socket()
s.settimeout(0.4)
sys.exit(0 if s.connect_ex(('127.0.0.1', int(sys.argv[1]))) == 0 else 1)
PYEOF
}

# 后端起在独立进程里（关掉应用后仍在跑，重开秒进）。但升级/改代码后旧进程会继续
# 提供旧代码，所以用 "launcher.sh + app.py 的 mtime" 做指纹，变了就重启后端。
STAMP_FILE="$CACHE/server.stamp"
PID_FILE="$CACHE/server.pid"
STAMP=$(ls -l --time-style=+%s "$APPROOT/launcher.sh" "$APPROOT/server/app.py" \
        "$APPROOT/server/library.py" 2>/dev/null \
        | awk '{print $6}' | tr '\n' '-')
OLD_STAMP=$(cat "$STAMP_FILE" 2>/dev/null || echo "")

if [ "$STAMP" != "$OLD_STAMP" ] && [ -f "$PID_FILE" ]; then
    OLD_PID=$(cat "$PID_FILE" 2>/dev/null)
    if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
        echo "=== $(date) restart backend (code changed)" >>"$LOG"
        kill "$OLD_PID" 2>/dev/null
        i=0
        while [ "$i" -lt 20 ] && kill -0 "$OLD_PID" 2>/dev/null; do
            i=$((i + 1)); sleep 0.25
        done
    fi
    rm -f "$PID_FILE"
fi

if ! port_up; then
    echo "=== $(date) starting musicdl backend on port $PORT" >>"$LOG"
    PORT="$PORT" \
    MUSICDL_DOWNLOAD_DIR="$DOWNLOADS" \
    nohup "$VENVPY" -u "$APPROOT/server/app.py" >>"$LOG" 2>&1 &
    echo $! >"$PID_FILE"
    i=0
    while [ "$i" -lt 60 ]; do
        port_up && break
        i=$((i + 1))
        sleep 0.5
    done
fi

echo "$STAMP" >"$STAMP_FILE"

# 播放守护进程（systemd user service，不在应用 cgroup 里）：
# 应用退后台会被 SIGSTOP，只有它还能继续出声。没跑就顺手拉一下；
# click 应用里调 systemctl 可能被 AppArmor 拒，失败也不影响启动。
systemctl --user start musicdl-player.service >/dev/null 2>&1 || true

# QtWebEngine 在 rootless/hybris 环境下的必要开关
export QTWEBENGINE_DISABLE_SANDBOX=1
export QTWEBENGINE_CHROMIUM_FLAGS="--no-sandbox --disable-dev-shm-usage --autoplay-policy=no-user-gesture-required"
export QTWEBENGINE_LOCALES_PATH=/usr/share/qt5/translations/qtwebengine_locales
export QML2_IMPORT_PATH="/usr/lib/aarch64-linux-gnu/qt5/qml:$QML2_IMPORT_PATH"

# 调试用：MUSICDL_DEBUG=1，或存在 ~/.cache/musicdl-web/debug 标记文件时，
# 开放 DevTools 端口（仅 127.0.0.1）。lomiri-app-launch 传不进环境变量，
# 所以留一个标记文件当开关：touch ~/.cache/musicdl-web/debug 后重开应用即可。
if [ "$MUSICDL_DEBUG" = "1" ] || [ -f "$CACHE/debug" ]; then
    export QTWEBENGINE_REMOTE_DEBUGGING=127.0.0.1:9222
fi

exec /usr/bin/qmlscene "$APPROOT/qml/Main.qml"
