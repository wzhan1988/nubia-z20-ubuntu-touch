#!/bin/bash
# 重建带「cache 日志包装 init」的 UT system.img
# 用法: build-system-logging.sh
set -e

PORT=/mnt/ut-port
S="$HOME/utwork/ota/rootfs/system"
OUT="$HOME/utwork/imgout2"

echo "=== 0. 前置检查"
[ -d "$S" ] || { echo "rootfs 目录不存在: $S"; exit 1; }
sudo test -d "$S/mnt" && echo "  /mnt 目录存在" || echo "  /mnt 缺失（将在镜像里创建）"
sudo ls -l "$S/init" | sed 's/^/  原 init: /'

echo "=== 1. 保留原始 first-stage init"
if sudo test -e "$S/init.jumpercable"; then
	echo "  init.jumpercable 已存在，跳过备份"
else
	sudo cp -a "$S/init" "$S/init.jumpercable"
	echo "  已备份 -> /init.jumpercable"
fi

echo "=== 2. 注入 watchdog（幂等）"
if sudo grep -q "watchdog 15s" "$S/init.jumpercable"; then
	echo "  watchdog 已存在，跳过"
else
	sudo python3 "$PORT/tools/patch-jumpercable-init.py" "$S/init.jumpercable"
fi

echo "=== 3. 安装包装 init"
sudo cp "$PORT/tools/nx627j-init-wrapper.sh" "$S/init"
sudo chmod 755 "$S/init"
sudo chown 0:0 "$S/init" "$S/init.jumpercable"
sudo chmod 755 "$S/init.jumpercable"
echo "  已安装"

echo "=== 4. 关键文件校验"
for f in init init.jumpercable sbin/init bin/sh usr/lib/lxc-android-config/common.sh \
         usr/sbin/mke2fs usr/bin/mount usr/bin/sed etc/system-image/writable-paths; do
	if sudo test -e "$S/$f"; then echo "  OK   /$f"; else echo "  MISS /$f"; fi
done

echo "=== 5. 生成 ext4 system 镜像 (5000M)"
mkdir -p "$OUT"
IMG="$OUT/system-raw.img"
sudo rm -f "$IMG"
time sudo mke2fs -t ext4 -F -q -L system -b 4096 -d "$S" "$IMG" 5000M
sudo e2fsck -f -y "$IMG" >/dev/null 2>&1 || true
sudo tune2fs -c 0 -i 0 "$IMG" >/dev/null 2>&1 || true
ls -lh "$IMG"
echo "  --- 镜像内 /init 校验:"
sudo debugfs -R "stat /init" "$IMG" 2>/dev/null | head -8

echo "=== 6. 转稀疏镜像"
cp "$IMG" "$OUT/system.img"
img2simg "$OUT/system.img" "$OUT/system.sparse.img" 4096
ls -lh "$OUT/system.sparse.img"
cp "$OUT/system.sparse.img" "$PORT/firmware/out/nx627j-system-logging.img"
echo "=== 完成: firmware/out/nx627j-system-logging.img"
