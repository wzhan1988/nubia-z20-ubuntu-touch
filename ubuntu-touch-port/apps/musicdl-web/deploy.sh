#!/bin/bash
# 把 musicdl-web 打包成 click 应用并安装到 NX627J (Ubuntu Touch 24.04)
# 用法: ./deploy.sh [user@host]
set -euo pipefail

# 设备地址与私钥都可用环境变量覆盖（默认值是脱敏后的占位地址）：
#   DEVICE_HOST=root@192.0.2.10 SSH_KEY=~/.ssh/id_z20vm ./deploy.sh
KEY="${SSH_KEY:-$HOME/.ssh/id_z20}"
DEVICE="${1:-${DEVICE_HOST:-root@192.0.2.10}}"
SSH="ssh -i $KEY -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
HERE="$(cd "$(dirname "$0")" && pwd)"
VER=$(python3 -c "import json;print(json.load(open('$HERE/manifest.json'))['version'])")
PKG=$(python3 -c "import json;print(json.load(open('$HERE/manifest.json'))['name'])")
CLICK="${PKG}_${VER}_arm64.click"

echo "==> 同步源码到 $DEVICE"
$SSH "$DEVICE" 'rm -rf /root/musicdl-build && mkdir -p /root/musicdl-build'
rsync -a --exclude '__pycache__' --exclude 'README.upstream.md' --exclude 'deploy.sh' \
      -e "ssh -i $KEY -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null" \
      "$HERE"/ "$DEVICE":/root/musicdl-build/

echo "==> 构建 click"
$SSH "$DEVICE" "cd /root && rm -f $CLICK && click build musicdl-build && ls -l /root/$CLICK"

echo "==> 安装并注册给 phablet"
# 注意：本机 click 没有 uninstall 子命令；同版本重装会让 dpkg 走 upgrade 分支
# （报 "unable to make backup link"），所以先 unregister + 删目录，再全新安装。
$SSH "$DEVICE" "
  set -e
  click unregister --user=phablet $PKG $VER >/dev/null 2>&1 || true
  rm -rf /opt/click.ubuntu.com/$PKG
  rm -f /home/phablet/.local/share/applications/${PKG}_musicdl_${VER}.desktop
  rm -f /home/phablet/.local/share/click/hooks/desktop/${PKG}_musicdl_${VER}.desktop
  click install --allow-unauthenticated /root/$CLICK 2>&1 | tail -2
  click register --user=phablet $PKG $VER
  sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 \
       systemctl --user restart click-user-hooks
  sleep 2
  ls /home/phablet/.local/share/applications/ | grep -i ${PKG##*.}
"
echo "==> 桌面文件别名（MPRIS 指示器按 DesktopEntry + .desktop 找应用信息）"
# 别名仅供指示器按文件名读取信息，必须加 NoDisplay=true，
# 否则 Lomiri 应用列表会把它当成第二个「声轨」图标。
$SSH "$DEVICE" "
  cp -f /home/phablet/.local/share/applications/${PKG}_musicdl_${VER}.desktop \
        /home/phablet/.local/share/applications/${PKG}_musicdl.desktop
  grep -q '^NoDisplay=true' /home/phablet/.local/share/applications/${PKG}_musicdl.desktop \
    || echo 'NoDisplay=true' >> /home/phablet/.local/share/applications/${PKG}_musicdl.desktop
  chown phablet:phablet /home/phablet/.local/share/applications/${PKG}_musicdl.desktop
  ls /home/phablet/.local/share/applications/ | grep -i ${PKG##*.}
"

echo "==> 更新播放守护进程（含 MPRIS）并重启"
$SSH "$DEVICE" "
  install -m 755 /root/musicdl-build/player-daemon/musicdl-player.py /opt/musicdl/player/musicdl-player.py
  sudo -u phablet env XDG_RUNTIME_DIR=/run/user/32011 systemctl --user restart musicdl-player.service
  sleep 3
  sudo -u phablet env XDG_RUNTIME_DIR=/run/user/32011 systemctl --user is-active musicdl-player.service
"

echo "==> 完成。启动: $SSH $DEVICE 'sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 lomiri-app-launch ${PKG}_musicdl_${VER}'"
