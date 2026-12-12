#!/bin/bash
# 在设备上安装/更新「播放守护进程」。
#   ./install-player-daemon.sh [user@host]
#
# 守护进程必须独立于 click 应用存在，否则它和应用同属一个 systemd scope，
# 退后台时会被一起 SIGSTOP（见 musicdl-player.py 顶部说明）。
set -euo pipefail

# 设备地址与私钥都可用环境变量覆盖（默认值是脱敏后的占位地址）：
#   DEVICE_HOST=root@192.168.5.77 SSH_KEY=~/.ssh/id_z20vm ./install-player-daemon.sh
KEY="${SSH_KEY:-$HOME/.ssh/id_z20}"
DEVICE="${1:-${DEVICE_HOST:-root@192.0.2.10}}"
SSH="ssh -i $KEY -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
HERE="$(cd "$(dirname "$0")" && pwd)"

echo "==> 同步守护进程到 $DEVICE:/opt/musicdl/player"
$SSH "$DEVICE" 'mkdir -p /opt/musicdl/player /opt/musicdl/girepository'
rsync -a -e "ssh -i $KEY -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null" \
      "$HERE/musicdl-player.py" "$DEVICE":/opt/musicdl/player/
$SSH "$DEVICE" 'chmod 755 /opt/musicdl/player/musicdl-player.py; chown -R root:root /opt/musicdl/player'

echo "==> 安装 user service"
$SSH "$DEVICE" 'install -d -o phablet -g phablet /home/phablet/.config/systemd/user'
$SSH "$DEVICE" "cat > /home/phablet/.config/systemd/user/musicdl-player.service" <<'UNIT'
[Unit]
Description=musicdl 播放守护进程（脱离应用 cgroup，应用被挂起后继续播）

[Service]
Type=simple
ExecStart=/usr/bin/python3 /opt/musicdl/player/musicdl-player.py
Restart=always
RestartSec=3
Environment=GI_TYPELIB_PATH=/opt/musicdl/girepository
Environment=GLIBC_TUNABLES=glibc.rtld.optional_static_tls=4096
Environment=MUSICDL_PLAYER_PORT=8810

[Install]
WantedBy=default.target
UNIT
$SSH "$DEVICE" 'chown phablet:phablet /home/phablet/.config/systemd/user/musicdl-player.service'

echo "==> 启动"
$SSH "$DEVICE" 'sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 \
    systemctl --user daemon-reload && \
    sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 \
    systemctl --user enable musicdl-player.service && \
    sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 \
    systemctl --user restart musicdl-player.service && sleep 2 && \
    sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 \
    systemctl --user --no-pager status musicdl-player.service | head -6'
echo "==> 自检"
$SSH "$DEVICE" 'python3 - <<PY
import json,urllib.request
try:
    print(json.loads(urllib.request.urlopen("http://127.0.0.1:8810/status",timeout=4).read().decode()))
except Exception as e:
    print("FAILED", e)
PY'
