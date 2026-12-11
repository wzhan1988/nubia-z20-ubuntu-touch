#!/bin/bash
# 把 novel-reader 打包成 click 应用并安装到 NX627J (Ubuntu Touch 24.04)
# 用法: ./deploy.sh [user@host]
set -euo pipefail

DEVICE="${1:-root@192.0.2.10}"
SSH_OPTS=(-i "$HOME/.ssh/id_z20" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
HERE="$(cd "$(dirname "$0")" && pwd)"
VER=$(python3 -c "import json;print(json.load(open('$HERE/manifest.json'))['version'])")
PKG=$(python3 -c "import json;print(json.load(open('$HERE/manifest.json'))['name'])")
CLICK="${PKG}_${VER}_arm64.click"

echo "==> 同步源码到 $DEVICE"
ssh "${SSH_OPTS[@]}" "$DEVICE" 'rm -rf /root/novel-build && mkdir -p /root/novel-build'
rsync -a --exclude '.DS_Store' --exclude 'deploy.sh' --exclude '*.click' \
      -e "ssh -i $HOME/.ssh/id_z20 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null" \
      "$HERE"/ "$DEVICE":/root/novel-build/

echo "==> 构建 click"
ssh "${SSH_OPTS[@]}" "$DEVICE" "cd /root && rm -f $CLICK && click build novel-build && ls -l /root/$CLICK"

echo "==> 安装并注册给 phablet"
# 注意：本机 click 没有 uninstall 子命令；同版本重装会让 dpkg 走 upgrade 分支
# （报 "unable to make backup link"），所以先 unregister + 删目录，再全新安装。
# 同时先杀掉正在运行的应用，避免删除被读取的文件导致画面冻结。
ssh "${SSH_OPTS[@]}" "$DEVICE" "
  set -e
  pkill -f '[q]mlscene .*click.ubuntu.com/$PKG' 2>/dev/null || true
  pkill -f '[a]pp.py.*click.ubuntu.com/$PKG' 2>/dev/null || true
  sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 \
       systemctl --user stop z20-novel-backend >/dev/null 2>&1 || true
  sleep 1
  click unregister --user=phablet $PKG $VER >/dev/null 2>&1 || true
  rm -rf /opt/click.ubuntu.com/$PKG
  rm -f /home/phablet/.local/share/applications/${PKG}_novel_${VER}.desktop
  rm -f /home/phablet/.local/share/click/hooks/desktop/${PKG}_novel_${VER}.desktop
  click install --allow-unauthenticated /root/$CLICK 2>&1 | tail -2
  click register --user=phablet $PKG $VER
  sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 \
       systemctl --user restart click-user-hooks
  sleep 2
  ls /home/phablet/.local/share/applications/ | grep -i novel
"
echo "==> 完成。启动: $SSH_OPTS $DEVICE 'sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 lomiri-app-launch ${PKG}_novel_${VER}'"
