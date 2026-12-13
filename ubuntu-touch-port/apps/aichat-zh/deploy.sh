#!/bin/bash
# 把 aichat-zh（AIChat 简体中文版）打包成 click 应用并安装到 NX627J (Ubuntu Touch 24.04)
# 用法: ./deploy.sh [user@host]
# 说明: 仓库里只保存源码，bin/aichat（上游随包附带的 Rust CLI 二进制）在部署时从设备上已安装的
#       原版 aichat 包复制，不纳入版本库。
set -euo pipefail

DEVICE="${1:-root@192.0.2.10}"
KEY="${Z20_KEY:-$HOME/.ssh/id_z20}"
SSH_OPTS=(-i "$KEY" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG=$(python3 -c "import json;print(json.load(open('$HERE/manifest.json'))['name'])")
VER=$(python3 -c "import json;print(json.load(open('$HERE/manifest.json'))['version'])")
CLICK="${PKG}_${VER}_arm64.click"
ORIG_DIR="/opt/click.ubuntu.com/aichat"

echo "==> 同步源码到 $DEVICE"
ssh "${SSH_OPTS[@]}" "$DEVICE" 'rm -rf /root/aichat-zh-build && mkdir -p /root/aichat-zh-build'
rsync -a --exclude '.DS_Store' --exclude 'deploy.sh' --exclude '*.click' \
      -e "ssh -i $KEY -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null" \
      "$HERE"/ "$DEVICE":/root/aichat-zh-build/

echo "==> 补齐 bin/aichat 二进制并构建 click"
ssh "${SSH_OPTS[@]}" "$DEVICE" "
  set -e
  if [ ! -x /root/aichat-zh-build/bin/aichat ]; then
    mkdir -p /root/aichat-zh-build/bin
    src=\$(ls -1 $ORIG_DIR/*/bin/aichat 2>/dev/null | head -1 || true)
    if [ -n \"\$src\" ]; then
      cp \"\$src\" /root/aichat-zh-build/bin/aichat
    else
      # 已安装包被删除时，从之前构建好的 .click 里取回二进制
      python3 - <<'PY'
import glob, zipfile
pkg = sorted(glob.glob('/root/aichat_*.click'))[-1]
with zipfile.ZipFile(pkg) as z:
    with z.open('bin/aichat') as src, open('/root/aichat-zh-build/bin/aichat', 'wb') as dst:
        dst.write(src.read())
print('restored bin/aichat from', pkg)
PY
      chmod +x /root/aichat-zh-build/bin/aichat
    fi
  fi
  cd /root && rm -f $CLICK && click build aichat-zh-build && ls -l /root/$CLICK
"

echo "==> 安装并注册给 phablet"
# 本机 click 没有 uninstall 子命令；同包重装会让 dpkg 走 upgrade 分支报错，
# 所以先 unregister + 删目录，再全新安装。数据目录 ~/.local/share/aichat 不受影响。
ssh "${SSH_OPTS[@]}" "$DEVICE" "
  set -e
  pkill -f '[q]mlscene .*click.ubuntu.com/aichat' 2>/dev/null || true
  pkill -f '[a]ichat_backend' 2>/dev/null || true
  sleep 1
  for v in \$(click list --user=phablet 2>/dev/null | awk '\$1==\"$PKG\"{print \$2}'); do
    click unregister --user=phablet $PKG \$v >/dev/null 2>&1 || true
  done
  rm -rf /opt/click.ubuntu.com/$PKG
  rm -f /home/phablet/.local/share/applications/${PKG}_aichat_*.desktop
  rm -f /home/phablet/.local/share/click/hooks/desktop/${PKG}_aichat_*.desktop
  click install --allow-unauthenticated /root/$CLICK 2>&1 | tail -2
  click register --user=phablet $PKG $VER
  sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 \
       systemctl --user restart click-user-hooks
  sleep 2
  ls /home/phablet/.local/share/applications/ | grep -i aichat
"

echo "==> 完成。启动: sudo -u phablet env HOME=/home/phablet XDG_RUNTIME_DIR=/run/user/32011 lomiri-app-launch ${PKG}_aichat_${VER}"
