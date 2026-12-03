#!/bin/bash
# 在 ut24 虚拟机内构建「最小 system-as-root 探针镜像」
# 产物: /mnt/ut-port/firmware/out/nx627j-probe-system.img (稀疏, ~几 MB)
set -e

PORT=/mnt/ut-port
GH="${GUEST_HOME:-/home/user.guest}"   # sudo 下 $HOME=/root，必须显式指定
R="$GH/utwork/ota/rootfs/system"
OUT="$GH/utwork/probe"
TREE="$OUT/tree"

rm -rf "$OUT"; mkdir -p "$TREE"/{bin,lib,dev,proc,sys,tmp,etc}

echo "=== 1. 放 busybox 与它需要的动态库"
cp "$R/bin/busybox" "$TREE/bin/busybox"
chmod 755 "$TREE/bin/busybox"
for a in sh mount cat sleep basename tr wc ls; do
	ln -sf busybox "$TREE/bin/$a"
done

copy_lib() {
	# $1 = 库名或路径
	local src="$1" base
	base=$(basename "$src")
	if [ -e "$R/lib/aarch64-linux-gnu/$base" ]; then
		cp -L "$R/lib/aarch64-linux-gnu/$base" "$TREE/lib/$base"
	elif [ -e "$R/usr/lib/aarch64-linux-gnu/$base" ]; then
		cp -L "$R/usr/lib/aarch64-linux-gnu/$base" "$TREE/lib/$base"
	else
		echo "  !! 找不到 $base"; return 1
	fi
	echo "  lib/$base  $(stat -c%s "$TREE/lib/$base") B"
}
copy_lib ld-linux-aarch64.so.1
copy_lib libc.so.6
copy_lib libresolv.so.2
copy_lib libm.so.6 || true

echo "=== 2. 装 /init"
cp "$PORT/tools/probe-init-p1.sh" "$TREE/init"
chmod 755 "$TREE/init"

echo "=== 3. mke2fs (32 MiB, 4K block)"
IMG="$OUT/probe-system.raw.img"
rm -f "$IMG"
mke2fs -t ext4 -F -q -L system -b 4096 -d "$TREE" "$IMG" 32M
e2fsck -f -y "$IMG" >/dev/null 2>&1 || true
ls -lh "$IMG"

echo "=== 4. 校验镜像内 /init"
debugfs -R "stat /init" "$IMG" 2>/dev/null | head -6
echo "--- busybox:"
debugfs -R "stat /bin/busybox" "$IMG" 2>/dev/null | head -5

echo "=== 5. 稀疏化"
img2simg "$IMG" "$OUT/probe-system.sparse.img" 4096
ls -lh "$OUT/probe-system.sparse.img"
cp "$OUT/probe-system.sparse.img" "$PORT/firmware/out/nx627j-probe-system.img"

echo "=== 6. 快检：sparse 头"
xxd -l 32 "$PORT/firmware/out/nx627j-probe-system.img"
echo "=== 完成"
